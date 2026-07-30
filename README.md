# Spark

DI-контейнер для Swift, верный Spring по именам и ролям типов: `BeanFactory`,
`BeanDefinition`, `ApplicationContext`, `@Component`, `@Configuration`, `@Bean`,
`@Primary`, `@Lazy`, `@Autowired`. Не «Spring-подобный по духу» — по названиям
и обязанностям, чтобы знание Spring переносилось один-в-один, а расхождения
были видны и объяснены прямо в комментарии рядом с типом.

Родом из foundry-desktop, где вырос как внутренний пакет `SwiftContext`; вынесен
отдельной либой, потому что к приложению отношения не имеет.

## Чем отличается от Swinject и прочих

Регистрации бинов не пишутся руками — их **находит скан исходников на этапе
сборки**. Безопасной рантайм-рефлексии по типам в Swift нет (структуры не видны
ObjC-рантайму, скан секций метаданных ломает dead-code stripping), поэтому
«classpath scan» Spring у нас — build-плагин: он парсит исходники, строит граф
наследования и генерит `BeanScan.definitions()`. Новый `@Component`-адаптер
попадает в контейнер **без правки реестра** — истинный OCP, а не «не забудь
дописать `container.register`».

Из этого же следуют главные свойства:

- **Ошибки проводки — на сборке, а не в рантайме.** Дубль имени бина, одноимённые
  типы из двух модулей, `@Component` на `enum`, несколько `init` без
  `@Autowired` — всё это роняет компиляцию с внятным текстом. Скан **не молчит**.
- **Fail-fast на старте.** Синглтоны строятся жадно (дефолт Spring): кривой граф
  падает на `run`, а не при первом обращении к экрану.
- **`targetTypes` = транзитивное замыкание супертипов.** Бин резолвится по любому
  протоколу своей цепочки, потому что цепочку посчитал сканер по исходнику.
- **`@MainActor` учтён системно.** Изолированный конструктор нельзя позвать с
  произвольного актора, поэтому такие бины помечаются `isMainActorConfined`,
  строятся через `MainActor.assumeIsolated` и исключаются из жадной сборки. Метка
  расползается по графу зависимостей: не-`@MainActor` бин с `@MainActor`-зависимостью
  тоже уходит из преинстанциации — иначе процесс падал бы трапом, а не ошибкой.

## Установка

Требования: Swift 6.1+, macOS 14 / iOS 17 / tvOS 17 / watchOS 10 / visionOS 1.

**Шаг 1.** Подключить пакет и продукт `SparkIoC` — это всё, что импортирует
прикладной код (`SparkCore` он реэкспортит, второго импорта не нужно):

```swift
// Package.swift
dependencies: [
    .package(url: "https://github.com/reactivestudio/spark", from: "0.1.0"),
],
targets: [
    .target(name: "App", dependencies: [.product(name: "SparkIoC", package: "spark")]),
]
```

**Шаг 2.** Применить `ComponentScanPlugin` к таргету, где живёт корень
композиции. Плагин сканит **весь пакет** и кладёт туда `BeanScan` — поэтому
применяется он ровно к одному таргету, а не ко всем:

```swift
.target(
    name: "App",
    dependencies: [.product(name: "SparkIoC", package: "spark")],
    plugins: [.plugin(name: "ComponentScanPlugin", package: "spark")]
),
```

**Шаг 3.** Пометить реализации стереотипом:

```swift
import SparkIoC

@Repository
final class InMemoryUserStore: UserStore {
    init() {}
}

@UseCase
struct SignIn {
    init(users: UserStore) { /* … */ }
}
```

**Шаг 4.** Поднять контекст. `BeanScan` в исходниках не лежит — его пишет плагин
в каталог сборки, но виден он как обычный тип:

```swift
import SparkIoC

let context = try SparkApplication.run(definitions: BeanScan.definitions())
let signIn = try context.getBean(ofType: SignIn.self)
```

Всё. Новый `@Component` попадает в контейнер сам — реестр править не нужно.

<details>
<summary>Многотаргетный проект</summary>

Плагин применяется к корню композиции, а он обязан видеть все таргеты, где есть
бины, — иначе сгенерированный `BeanScan` не скомпилируется:

```swift
targets: [
    .target(name: "Setting", dependencies: [.product(name: "SparkIoC", package: "spark")]),
    .target(name: "Run", dependencies: ["Setting", .product(name: "SparkIoC", package: "spark")]),

    // Корень композиции: он один применяет плагин и получает BeanScan.
    .target(
        name: "Bootstrap",
        dependencies: ["Setting", "Run", .product(name: "SparkIoC", package: "spark")],
        plugins: [.plugin(name: "ComponentScanPlugin", package: "spark")]
    ),
]
```

</details>

<details>
<summary>Настройки из окружения</summary>

```swift
let environment = Environment(sources: [
    DictionaryPropertySource(values: ["app.audience": "World"]),
    EnvironmentVariablesPropertySource(),
])
let context = try SparkApplication.run(environment: environment, definitions: BeanScan.definitions())
```

Источники опрашиваются по порядку, первый не-`nil` побеждает. Само окружение
регистрируется бином `environment` — его можно внедрять в конструктор.

</details>

## Из чего состоит

Дерево каталогов держит замысел, имена модулей — то, что умеет Swift:

```
Sources/Spark/
  Core/             → SparkCore        — окружение и свойства; про бины не знает
  IoC/
    Runtime/        → SparkIoC         — контейнер и стереотипы
    Aot/                                — всё, что работает на СБОРКЕ
      Macros/       → SparkIoCMacros   — реализация макросов
      Engine/       → SparkIoCAot      — скан исходников и кодоген BeanScan
      Tool/         → SparkIoCAotTool  — запускалка для плагина, один файл
Plugins/
  ComponentScanPlugin/                  — наш @ComponentScan на этапе сборки
```

Разрез внутри `IoC/` — по времени жизни кода: `Runtime/` уезжает в бинарь
приложения, `Aot/` живёт только на сборке и наружу не выходит. Макросы лежат в
`Aot/` именно поэтому: они делают то же, что и скан, — считают код заранее,
чтобы в рантайме не понадобилась рефлексия, которой в Swift и нет.

Прикладной код импортирует **один модуль** — `SparkIoC`. `SparkCore` он
реэкспортит: контейнер регистрирует окружение бином и внедряет его в
конструкторы, так что типы ядра нужны с первого шага. Обратное неверно
намеренно — ядро отдельным продуктом, чтобы библиотеке, которой хватает чтения
настроек, не тащить контейнер (та же причина, по которой в Spring отдельный
артефакт `spring-core`).

Внутри `SparkIoC` папки повторяют разрез Spring — но это границы ролей, а не
модулей:

| Папка | Spring | Что внутри |
|---|---|---|
| `Beans/` | `spring-beans` | `BeanFactory`, `ListableBeanFactory`, `BeanDefinition`, `Scope`, `DefaultListableBeanFactory`, `BeansException`, `DisposableBean`. |
| `Context/` | `spring-context` | `ApplicationContext`, `AnnotationConfigApplicationContext`. |
| `Boot/` | `spring-boot` | `SparkApplication.run` — вход сборки; дом будущей автоконфигурации. |
| `Stereotype/` | — | `@Component` и специализации по слоям, `@Configuration`/`@Bean`, `@Primary`/`@Lazy`/`@Autowired`. |

Три таргета под `Aot/` прикладной код не импортирует, и каждый лежит в своей
папке не для симметрии: макросам нужен `.macro`-таргет, движку — библиотека
(иначе его не видят юнит-тесты), запускалке — исполняемый. `SparkIoCAot`
отдельным модулем ещё и по второй причине: он тянет SwiftSyntax, и слитый с
контейнером утащил бы парсер в бинарь каждого приложения.

**Почему не `Spark/Core` в именах.** Сабмодулей в Swift нет: `import Spark.Core`
не существует ни в каком виде, имя модуля — один плоский идентификатор, и он
**глобален в графе зависимостей**. Модуль `Core` означал бы, что у потребителя
`import Core` конфликтует с любым другим `Core` в дереве, и развести их нечем.
Поэтому вложенность живёт в путях, а в именах остаётся префикс.

**Следующий модуль** фреймворка встаёт тем же приёмом: каталог
`Sources/Spark/Data/`, модуль `SparkData`, зависимость на `SparkCore`.

## Как это выглядит

Помечаем реализации — заявлять контракты не нужно, цепочку наследования сканер
строит сам:

```swift
import SparkIoC

public protocol GreetingPolicy {
    func salutation(for name: String) -> String
}

@Primary
@DomainService
public struct FormalGreetingPolicy: GreetingPolicy {
    public init() {}
    public func salutation(for name: String) -> String { "Hello, \(name)" }
}

@Repository
public final class InMemoryGreetingLog: GreetingLog, DisposableBean {
    public init() {}
    public func destroy() throws { /* контейнер зовёт на close() */ }
}

// Конструктор внедрения: одиночный тип, ВСЕ реализации типа коллекцией,
// и бин, рождённый @Bean-методом. Ни одного getBean в прикладном коде.
@UseCase
public struct Greet {
    public init(
        policy: GreetingPolicy,
        decorations: [GreetingDecoration],
        settings: GreetingSettings,
        log: GreetingLog
    ) { /* … */ }
}
```

Что стереотипом не пометить (чужие типы, значения из окружения, нетривиальная
сборка) — заводится `@Bean`-методом; скан подмешает конфиг в тот же `BeanScan`:

```swift
@Configuration
public struct GreetingConfiguration {
    public init() {}

    @Bean
    public func greetingSettings(environment: Environment) -> GreetingSettings {
        GreetingSettings(audience: environment.getProperty(name: "app.audience", default: "World"))
    }
}
```

Корень композиции — единственное место, которое трогает контейнер:

```swift
import SparkIoC

@MainActor
public enum MyApplication {
    private static let context: ConfigurableApplicationContext = build()

    public static func rootView() -> some View {
        RootView(store: bean(ofType: GreetingStore.self))
    }

    private static func build() -> ConfigurableApplicationContext {
        do {
            return try SparkApplication.run(definitions: BeanScan.definitions())
        } catch {
            fatalError("DI: контейнер не собрался: \(error)")
        }
    }
}
```

`BeanScan` объявлен не в исходниках — его пишет плагин в каталог сборки.

Живой пример целиком — `Examples/Greeting` (он же фикстура сквозного теста):
интерфейс с двумя реализациями и `@Primary`, коллекционное внедрение,
`@Configuration` с `@Bean` от окружения, `@Repository`-адаптер с `DisposableBean`
и `@MainActor`-стор.

## Стереотипы

`@Component` и его специализации. Для контейнера они РАВНЫ — различие для
читателя: по метке видно слой и роль.

| Метка | Слой | Когда |
|---|---|---|
| `@Component` | любой | Нет более точной метки. |
| `@DomainService` | Domain | Бизнес-правило поверх нескольких агрегатов. Инфраструктуры не знает. |
| `@ApplicationService` | Application | Оркестрация сценариев поверх интерфейсов инфраструктуры. Несколько сценариев в типе. |
| `@UseCase` | Application | Частный случай предыдущего: РОВНО один сценарий. |
| `@Repository` | Infrastructure | Адаптер-хранилище (реализация интерфейса-репозитория). |
| `@Store` | Presentation | Наблюдаемый держатель состояния экрана (наш `@Controller` для MV-паттерна SwiftUI). |

Модификаторы: `@Primary` (кто победит при неоднозначности по типу), `@Lazy` (вон
из жадной сборки — ценой fail-fast), `@Autowired` (какой из нескольких `init` —
точка внедрения), `@Component(name:)` и `@Component(scope: .prototype)`.

## Что скан ломает СБОРКОЙ

Молча пропущенная аннотация даёт `noSuchBeanDefinition` в другом конце графа, где
причины уже не видно. Поэтому ошибка сборки, а не тишина:

- `@Component`/`@Configuration` на `enum` — конструктора нет, бином не станет;
- несколько `init` и ни одного `@Autowired` — догадка сканера тут хуже ошибки;
- `@Autowired` на нескольких `init`;
- **цикл во внедрении через конструктор** (`A` ждёт `B`, `B` ждёт `A`) — такой
  граф контейнер не соберёт никогда; в сообщении печатается всё кольцо целиком;
- два бина под одним именем (имя — ключ реестра);
- одноимённые типы из двух модулей, помянутые в генерате: ни `Тип.self`, ни
  `Модуль.Тип.self` без догадки не написать.

## Известные границы

- **`@Bean` не считает замыкание супертипов**: `targetTypes` = ровно объявленный
  тип возврата. Макрос видит только своё объявление; Spring тут шире (добирает
  рефлексией). Правило: **объявляй в возврате тот тип, по которому резолвишь**.
- **Плагин сканит пакет, к которому применён** — не его зависимости. Бины из
  чужого пакета в `BeanScan` не попадут.
- **Таргет с плагином обязан зависеть от продукта `SparkIoC`**: генерат пишет
  `import Spark`.
- **Скан берёт только библиотечные таргеты** (`kind == .generic`): тестовые
  `@Component` в реестр не утекают.
- **Изоляция контейнера — от использования на одном акторе**, внутреннего замка
  нет. Корень композиции держит и резолвит контекст на главном акторе.
- **Кастомных скоупов нет** (в Spring они делаются стратегией): только
  `singleton` и `prototype`.
- **Порядок в коллекционном внедрении не определён**: `[T]` собирается из карты
  `getBeans(ofType:)`. Нужен порядок — внедряй реализации поимённо.

## Разработка

```sh
swift test
```

```sh
swift format lint --strict --recursive Sources Tests Plugins Examples Package.swift && swiftlint lint --strict
```

Сквозной `ComponentScanPluginTests` — единственный тест, где плагин реально
отрабатывает: макросы → скан на сборке → генерат `BeanScan` → его компиляция →
подъём контекста → резолв. Юнит-тесты `SparkIoCAot` проверяют начинку скана, но не
то, что сгенерированный код собирается.

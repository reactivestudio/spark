// swift-tools-version: 6.1
import CompilerPluginSupport
import PackageDescription

// Spark — DI-контейнер для Swift, верный Spring по именам и ролям типов.
//
// Дерево каталогов держит замысел, а имена модулей — то, что вообще умеет Swift:
//
//   Sources/Spark/Core/            → SparkCore   : окружение и свойства, реестр псевдонимов
//   Sources/Spark/IoC/Runtime/     → SparkIoC    : контейнер и стереотипы
//   Sources/Spark/IoC/Aot/Macros/  → SparkIoCMacros
//   Sources/Spark/IoC/Aot/Engine/  → SparkIoCAot
//   Sources/Spark/IoC/Aot/Tool/    → SparkIoCAotTool
//
// Разрез внутри IoC — по времени жизни кода: `Runtime/` уезжает в бинарь приложения, `Aot/` живёт
// только на сборке. Макросы лежат в `Aot/` именно поэтому: они делают то же, что и скан — считают
// код заранее, чтобы в рантайме не понадобилась рефлексия, которой в Swift и нет. Каждый каталог
// под `Aot/` — ровно один таргет, и это не вкусовщина: макросы обязаны быть `.macro`, движок —
// библиотекой (его видят тесты), запускалка — исполняемым таргетом.
//
// Имена плоские не по лени: сабмодулей в Swift нет, `import Spark.Core` не существует ни в каком
// виде — имя модуля это один идентификатор, и он ГЛОБАЛЕН в графе зависимостей. Поэтому вложенность
// живёт в путях (`path:`), а в именах остаётся префикс: модуль `Core` у потребителя конфликтовал бы
// с любым другим `Core` в дереве, и развести их было бы нечем.
//
// Следующий модуль фреймворка (Data, Web, …) встаёт рядом тем же приёмом: каталог
// `Sources/Spark/Data/`, модуль `SparkData`, зависимость на `SparkCore`.
let package = Package(
    name: "Spark",
    // Кода, завязанного на платформу, в пакете нет (Foundation + os.Logger); потолок задан
    // требованиями `MainActor.assumeIsolated`, который зовёт генерат для @MainActor-бинов.
    // CI проверяет macOS — остальные платформы объявлены по исходникам, не по прогону.
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        // Контейнер. Прикладному коду хватает его одного: он реэкспортит SparkCore.
        .library(name: "SparkIoC", targets: ["SparkIoC"]),
        // Ядро отдельным продуктом — библиотеке, которой нужны только настройки, незачем тащить
        // контейнер. Ровно та же причина, по которой в Spring отдельный артефакт `spring-core`.
        .library(name: "SparkCore", targets: ["SparkCore"]),
        // Плагин — тоже продукт: иначе внешний пакет не сможет его применить.
        .plugin(name: "ComponentScanPlugin", targets: ["ComponentScanPlugin"]),
    ],
    dependencies: [
        // SwiftSyntax — на нём стоят макросы-маркеры (@Component/@Bean/@Configuration) и скан-движок.
        // В приложение потребителя не попадает: от него зависят только SparkIoCMacros и SparkIoCAot,
        // а те работают на СБОРКЕ и ни в один продукт не входят.
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"602.0.0")
    ],
    targets: [
        // Ядро (spring-core): окружение конфигурации, источники свойств, реестр псевдонимов.
        // Ниже всех: про бины и контейнер не знает вовсе — и потому годится в фундамент будущим
        // модулям фреймворка, которые к контейнеру отношения не имеют.
        .target(name: "SparkCore", path: "Sources/Spark/Core"),

        // Контейнер целиком (spring-beans + spring-context + spring-boot). Папки внутри — границы
        // ролей, а не модулей:
        //   Beans/      рецепты бинов, фабрика, кэш синглтонов, исключения;
        //   Context/    прикладной контекст поверх фабрики;
        //   Boot/       SparkApplication.run — вход сборки, дом автоконфигурации;
        //   Stereotype/ объявления макросов (@Component и специализации, @Configuration/@Bean, …).
        .target(
            name: "SparkIoC",
            dependencies: ["SparkCore", "SparkIoCMacros"],
            path: "Sources/Spark/IoC/Runtime"
        ),

        // Реализация макросов. Компилятор гоняет её как плагин на этапе сборки; разворачивает только
        // @Configuration, остальные стереотипы — чистые маркеры для скана. Объявления макросов при
        // этом живут в Runtime/Stereotype: это публичный API, его видит прикладной код.
        .macro(
            name: "SparkIoCMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ],
            path: "Sources/Spark/IoC/Aot/Macros"
        ),

        // Движок AOT: скан «класспаса» и кодоген BeanScan, разложенные внутри по папкам
        // (`Scan`/`Generate`/`Model`). Модулем отдельно от контейнера: он тянет SwiftSyntax, и
        // слитый с ним утащил бы парсер в бинарь каждого приложения.
        .target(
            name: "SparkIoCAot",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ],
            path: "Sources/Spark/IoC/Aot/Engine"
        ),

        // Запускалка для плагина, ровно один файл: прочитать аргументы → SparkIoCAot → записать.
        // Отдельно от движка не по вкусу, а по ограничению SwiftPM: исполняемый таргет, который
        // одновременно инструмент плагина и цель юнит-тестов, собирается дважды (`X` и `X-tool`) и
        // не линкуется — дубли символов. Логика поэтому в библиотеке, где её видят тесты.
        .executableTarget(
            name: "SparkIoCAotTool",
            dependencies: ["SparkIoCAot"],
            path: "Sources/Spark/IoC/Aot/Tool"
        ),

        // Build-плагин: скармливает генератору исходники всех библиотечных таргетов пакета, тот ищет
        // @Component и генерит BeanScan для корня композиции. Аналог @ComponentScan Spring, но на
        // компиляции — безопасной рантайм-рефлексии по типам в Swift нет. Имя без префикса намеренно:
        // его пишет в свой Package.swift потребитель, и там оно читается как роль, а не как модуль.
        .plugin(
            name: "ComponentScanPlugin",
            capability: .buildTool(),
            dependencies: ["SparkIoCAotTool"]
        ),

        // MARK: - Тесты

        .testTarget(name: "SparkCoreTests", dependencies: ["SparkCore"]),
        .testTarget(name: "SparkIoCTests", dependencies: ["SparkIoC"]),
        .testTarget(name: "SparkIoCAotTests", dependencies: ["SparkIoCAot"]),

        // Показательный контекст на стереотипах — живой пример И фикстура сквозного теста. Лежит вне
        // `Sources`: это не часть продукта. Но и не в `Tests`: плагин по построению сканит только
        // нетестовые библиотечные таргеты (чтобы тестовые `@Component` не утекали в реестр), поэтому
        // фикстура обязана быть обычным таргетом. Продуктом не выставлена — наружу не уедет.
        .target(name: "GreetingExample", dependencies: ["SparkIoC"], path: "Examples/Greeting"),

        // Сквозной тест ВСЕЙ петли: макросы → скан плагином на сборке → генерат BeanScan →
        // компиляция генерата → подъём контекста → резолв. Единственное место, где плагин реально
        // работает; юнит-тесты SparkIoCAot проверяют его начинку, но не то, что оно собирается.
        .testTarget(
            name: "ComponentScanPluginTests",
            dependencies: ["GreetingExample", "SparkIoC"],
            plugins: ["ComponentScanPlugin"]
        ),
    ]
)

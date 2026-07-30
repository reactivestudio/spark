// swift-tools-version: 6.1
import CompilerPluginSupport
import PackageDescription

// Spark — DI-контейнер для Swift, верный Spring по именам и ролям типов.
//
// Разрез на таргеты повторяет разрез Spring на артефакты: не «слои приложения», а МОДУЛИ
// фреймворка, каждый со своей причиной меняться. Границу между ними сторожит компилятор —
// поэтому SparkCore физически не может узнать про бины, а SparkBeans про прикладной контекст.
//
//   SparkCore    ← spring-core     : окружение и свойства, реестр псевдонимов. Про бины не знает.
//   SparkBeans   ← spring-beans    : BeanFactory, BeanDefinition, DefaultListableBeanFactory.
//   SparkContext ← spring-context  : ApplicationContext + стереотипы (@Component/@Bean/…).
//   SparkBoot    ← spring-boot     : SparkApplication.run — вход сборки, дом автоконфигурации.
//   Spark        ← «зонтик»        : один import для прикладного кода, реэкспорт четвёрки выше.
//   SparkMacros                    : реализация макросов (компилятор-плагин, SwiftSyntax).
//   SparkAot     ← spring-*-aot    : скан исходников на @Component и кодоген BeanScan.
//   ComponentScanPlugin            : build-плагин, наш @ComponentScan на этапе сборки.
//
// Новый модуль (spark-data, spark-web, …) заводится своим таргетом рядом и своим продуктом;
// зонтик Spark его НЕ включает — зонтик это ядро, а не «всё сразу».
let package = Package(
    name: "Spark",
    // Кода, завязанного на платформу, в пакете нет (Foundation + os.Logger); потолок задан
    // требованиями `MainActor.assumeIsolated`, который зовёт генерат для @MainActor-бинов.
    // CI проверяет macOS — остальные платформы объявлены по исходникам, не по прогону.
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        // Прикладной код импортирует ОДИН зонтик: `import Spark` даёт и контейнер, и стереотипы.
        // Его же обязан видеть таргет, к которому применён ComponentScanPlugin, — генерат
        // `BeanScan` пишет `import Spark`.
        .library(name: "Spark", targets: ["Spark"]),
        // Модули поштучно — тому, кому нужна часть: библиотеке, которой хватает стереотипов
        // (SparkContext), или коду, читающему только настройки (SparkCore).
        .library(name: "SparkCore", targets: ["SparkCore"]),
        .library(name: "SparkBeans", targets: ["SparkBeans"]),
        .library(name: "SparkContext", targets: ["SparkContext"]),
        .library(name: "SparkBoot", targets: ["SparkBoot"]),
        // Плагин — тоже продукт: иначе внешний пакет не сможет его применить.
        .plugin(name: "ComponentScanPlugin", targets: ["ComponentScanPlugin"]),
    ],
    dependencies: [
        // SwiftSyntax — на нём стоят макросы-маркеры (@Component/@Bean/@Configuration) и скан-движок.
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"602.0.0")
    ],
    targets: [
        // MARK: - Ядро фреймворка

        // SparkCore (spring-core): окружение конфигурации, источники свойств, реестр псевдонимов.
        // Ниже всех: про бины и контейнер не знает вовсе.
        .target(name: "SparkCore"),

        // SparkBeans (spring-beans): контейнер как таковой — рецепты бинов, фабрика, кэш синглтонов,
        // исключения. Про прикладной контекст и про аннотации не знает.
        .target(name: "SparkBeans", dependencies: ["SparkCore"]),

        // SparkMacros: реализация макросов. Компилятор гоняет её как плагин на этапе сборки;
        // тут живёт кодоген через SwiftSyntax (разворачивает только @Configuration, остальные — маркеры).
        .macro(
            name: "SparkMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),

        // SparkContext (spring-context): прикладной контейнер поверх фабрики бинов плюс стереотипы
        // (@Component и его специализации по слоям, @Configuration/@Bean, @Lazy/@Primary/@Autowired).
        .target(name: "SparkContext", dependencies: ["SparkBeans", "SparkMacros"]),

        // SparkBoot (spring-boot): вход сборки `SparkApplication.run`. Сегодня это тонкая надстройка
        // над контекстом; сюда же поедет автоконфигурация, когда появится.
        .target(name: "SparkBoot", dependencies: ["SparkContext"]),

        // Spark: зонтик. Своего кода нет — только реэкспорт четвёрки выше, чтобы прикладному
        // коду хватало одного импорта (и чтобы генерат BeanScan имел один надёжный модуль).
        .target(name: "Spark", dependencies: ["SparkCore", "SparkBeans", "SparkContext", "SparkBoot"]),

        // MARK: - Скан класспаса на компиляции (@ComponentScan)

        // SparkAot: движок «classpath-scan» — парсит исходники на атрибут @Component (SwiftSyntax),
        // строит граф наследования и генерит BeanScan (определения бинов как данные), считая
        // targetTypes = транзитивное замыкание супертипов. Чистые типы (scan/generate) — отсюда и
        // юнит-тесты; плагин лишь скормит ему файлы.
        .target(
            name: "SparkAot",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),

        // Кодоген-исполняемый: гоняет SparkAot по скормленным плагином исходникам и пишет BeanScan.
        // Дискаверинг файлов — за плагином (у него доступ к графу пакета).
        .executableTarget(name: "SparkAotProcessor", dependencies: ["SparkAot"]),

        // Build-плагин: скармливает генератору исходники всех библиотечных таргетов пакета, тот ищет
        // @Component и генерит BeanScan для корня композиции. Аналог @ComponentScan Spring, но на
        // компиляции — безопасной рантайм-рефлексии по типам в Swift нет.
        .plugin(
            name: "ComponentScanPlugin",
            capability: .buildTool(),
            dependencies: ["SparkAotProcessor"]
        ),

        // MARK: - Показательный контекст (он же фикстура сквозного теста)

        // SparkSample: маленький прикладной контекст на стереотипах — живой пример И фикстура для
        // сквозного теста плагина. Продуктом НЕ выставлен: внешние пакеты его не собирают, а скан
        // чужого пакета его не видит (плагин сканит пакет, к которому применён).
        .target(name: "SparkSample", dependencies: ["Spark"]),

        // MARK: - Тесты (по модулю)

        .testTarget(name: "SparkCoreTests", dependencies: ["SparkCore"]),
        .testTarget(name: "SparkBeansTests", dependencies: ["SparkBeans"]),
        .testTarget(name: "SparkContextTests", dependencies: ["SparkContext", "SparkBeans", "SparkCore"]),
        .testTarget(name: "SparkBootTests", dependencies: ["SparkBoot", "SparkBeans"]),
        .testTarget(name: "SparkAotTests", dependencies: ["SparkAot"]),

        // Сквозной тест ВСЕЙ петли: макросы → скан плагином на сборке → генерат BeanScan →
        // компиляция генерата → подъём контекста → резолв. Единственное место, где плагин реально
        // работает; юнит-тесты SparkAot проверяют его начинку, но не то, что оно собирается.
        // Зависимости перечислены поштучно (не одним зонтиком): генерат импортирует ровно те модули,
        // где объявлены помянутые типы, — включая SparkCore ради Environment.
        .testTarget(
            name: "ComponentScanPluginTests",
            dependencies: ["SparkSample", "Spark", "SparkCore", "SparkBeans", "SparkContext", "SparkBoot"],
            plugins: ["ComponentScanPlugin"]
        ),
    ]
)

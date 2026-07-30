// swift-tools-version: 6.1
import CompilerPluginSupport
import PackageDescription

// Spark — DI-контейнер для Swift, верный Spring по именам и ролям типов.
//
// Модуль для прикладного кода РОВНО ОДИН — `Spark`: и контейнер, и стереотипы, и вход сборки.
// Внутри он разбит по папкам (`Core`/`Beans`/`Context`/`Boot`/`Stereotype`), повторяющим разрез
// Spring на артефакты, — но это разбиение для читателя, а не четыре модуля с четырьмя импортами.
//
// Остальные три таргета — не выбор, а требования SwiftPM: макросы обязаны жить в `.macro`-таргете,
// build-плагину нужен исполняемый инструмент, сам плагин обязан быть `.plugin`-таргетом. Ни один из
// них прикладной код не импортирует.
//
//   Spark               : контейнер целиком — единственное, что импортирует прикладной код.
//   SparkMacros         : реализация макросов (компилятор-плагин на SwiftSyntax).
//   SparkAot            : скан исходников на @Component и кодоген BeanScan + сам инструмент.
//   ComponentScanPlugin : build-плагин, наш @ComponentScan на этапе сборки.
//
// Имена с префиксом здесь не украшение: имена модулей в Swift ГЛОБАЛЬНЫ в графе зависимостей,
// своего неймспейса у пакета нет. Модуль `Core` в библиотеке означал бы, что у потребителя
// `import Core` конфликтует с любым другим `Core` в дереве — и разрулить это нечем.
let package = Package(
    name: "Spark",
    // Кода, завязанного на платформу, в пакете нет (Foundation + os.Logger); потолок задан
    // требованиями `MainActor.assumeIsolated`, который зовёт генерат для @MainActor-бинов.
    // CI проверяет macOS — остальные платформы объявлены по исходникам, не по прогону.
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        // Один импорт для прикладного кода. Он же обязан быть у таргета, к которому применён
        // ComponentScanPlugin: генерат `BeanScan` пишет `import Spark`.
        .library(name: "Spark", targets: ["Spark"]),
        // Плагин — тоже продукт: иначе внешний пакет не сможет его применить.
        .plugin(name: "ComponentScanPlugin", targets: ["ComponentScanPlugin"]),
    ],
    dependencies: [
        // SwiftSyntax — на нём стоят макросы-маркеры (@Component/@Bean/@Configuration) и скан-движок.
        // В приложение потребителя не попадает: от него зависят только SparkMacros и SparkAot, а те
        // работают на СБОРКЕ.
        .package(url: "https://github.com/swiftlang/swift-syntax", "600.0.0"..<"602.0.0")
    ],
    targets: [
        // Контейнер целиком. Папки внутри — границы ролей, а не модулей:
        //   Core/       окружение конфигурации, источники свойств, реестр псевдонимов;
        //   Beans/      рецепты бинов, фабрика, кэш синглтонов, исключения;
        //   Context/    прикладной контекст поверх фабрики;
        //   Boot/       SparkApplication.run — вход сборки, дом автоконфигурации;
        //   Stereotype/ объявления макросов (@Component и специализации, @Configuration/@Bean, …).
        .target(name: "Spark", dependencies: ["SparkMacros"]),

        // Реализация макросов. Компилятор гоняет её как плагин на этапе сборки; разворачивает только
        // @Configuration, остальные стереотипы — чистые маркеры для скана.
        .macro(
            name: "SparkMacros",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
            ]
        ),

        // Скан «класспаса» и кодоген BeanScan — вся логика AOT в одном таргете, разложенная внутри
        // по папкам (`Scan`/`Generate`/`Model`).
        .target(
            name: "SparkAot",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
            ]
        ),

        // Запускалка для плагина, ровно один файл: прочитать аргументы → SparkAot → записать.
        // Отдельно от движка не по вкусу, а по ограничению SwiftPM: исполняемый таргет, который
        // одновременно инструмент плагина и цель юнит-тестов, собирается дважды (`X` и `X-tool`) и
        // не линкуется — дубли символов. Логика поэтому в библиотеке, где её видят тесты.
        .executableTarget(name: "SparkAotTool", dependencies: ["SparkAot"]),

        // Build-плагин: скармливает генератору исходники всех библиотечных таргетов пакета, тот ищет
        // @Component и генерит BeanScan для корня композиции. Аналог @ComponentScan Spring, но на
        // компиляции — безопасной рантайм-рефлексии по типам в Swift нет.
        .plugin(name: "ComponentScanPlugin", capability: .buildTool(), dependencies: ["SparkAotTool"]),

        // MARK: - Тесты

        .testTarget(name: "SparkTests", dependencies: ["Spark"]),
        .testTarget(name: "SparkAotTests", dependencies: ["SparkAot"]),

        // Показательный контекст на стереотипах — живой пример И фикстура сквозного теста. Лежит вне
        // `Sources`: это не часть продукта. Но и не в `Tests`: плагин по построению сканит только
        // нетестовые библиотечные таргеты (чтобы тестовые `@Component` не утекали в реестр), поэтому
        // фикстура обязана быть обычным таргетом. Продуктом не выставлена — наружу не уедет.
        .target(name: "GreetingExample", dependencies: ["Spark"], path: "Examples/Greeting"),

        // Сквозной тест ВСЕЙ петли: макросы → скан плагином на сборке → генерат BeanScan →
        // компиляция генерата → подъём контекста → резолв. Единственное место, где плагин реально
        // работает; юнит-тесты SparkAot проверяют его начинку, но не то, что оно собирается.
        .testTarget(
            name: "ComponentScanPluginTests",
            dependencies: ["GreetingExample", "Spark"],
            plugins: ["ComponentScanPlugin"]
        ),
    ]
)

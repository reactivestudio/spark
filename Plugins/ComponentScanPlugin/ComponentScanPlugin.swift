import Foundation
import PackagePlugin

/// Build-плагин: на стадии сборки скармливает исходники всех библиотечных таргетов ПАКЕТА-ПОТРЕБИТЕЛЯ
/// генератору `SparkIoCAotTool` (тот через `SparkIoCAot` ищет `@Component` и генерит `BeanScan`).
/// Наш аналог `@ComponentScan`: безопасной рантайм-рефлексии по типам в Swift нет (структуры невидимы
/// ObjC-рантайму, скан секций метаданных ломает dead-code stripping), поэтому дискаверинг на
/// компиляции. Истинный OCP: новый `@Component`-адаптер попадает в контейнер без правок реестра в
/// bootstrap.
///
/// Сканится `context.package` — пакет, К КОТОРОМУ плагин применён, не пакет самого Spark: чужие
/// зависимости (включая сам фреймворк) в скан не попадают.
///
/// Берём только библиотечные таргеты (`.generic`): тесты и исполняемые исключены, чтобы
/// тестовые `@Component`-типы (приватные, из bootstrap не видны) не утекли в реестр.
///
/// Таргет, к которому применён плагин, ОБЯЗАН зависеть от продукта `SparkIoC`: генерат пишет
/// `import SparkIoC` ради `BeanDefinitionHolder`/`BeanDefinition`.
@main
struct ComponentScanPlugin: BuildToolPlugin {
    func createBuildCommands(context: PluginContext, target: Target) async throws -> [Command] {
        var inputs: [URL] = []
        var arguments: [String] = []

        let libraries = context.package.targets
            .compactMap { $0 as? SwiftSourceModuleTarget }
            .filter { $0.kind == .generic }
        for module in libraries {
            for file in module.sourceFiles where file.url.pathExtension == "swift" {
                inputs.append(file.url)
                arguments.append(module.name)
                arguments.append(file.url.path)
            }
        }

        let output = context.pluginWorkDirectoryURL.appending(path: "BeanScan.generated.swift")
        let generator = try context.tool(named: "SparkIoCAotTool")

        return [
            .buildCommand(
                displayName: "BeanScan classpath-scan (@Component → BeanScan)",
                executable: generator.url,
                arguments: [output.path] + arguments,
                inputFiles: inputs,
                outputFiles: [output]
            )
        ]
    }
}

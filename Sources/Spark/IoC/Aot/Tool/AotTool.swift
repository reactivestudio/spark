import Foundation
import SparkIoCAot

/// Запускалка кодогена `BeanScan` для плагина сборки. Аргументы: `<путь-вывода> [<Модуль>
/// <путь-к-файлу> ...]`.
///
/// Дискаверинг (какие файлы каких модулей сканить) сделал плагин — у него доступ к графу пакета;
/// здесь только «прочитать → scan → generate → записать». Вся логика (замыкание супертипов,
/// дженерики, импорты) — в `SparkIoCAot`, оттуда же юнит-тесты: инструмент обязан оставаться
/// тонким, потому что сам он не тестируется — его гоняет только сборка.
///
/// Результат кладётся в plugin-work-каталог (`.build`), в `Sources` не попадает — линтер и
/// форматтер его не трогают.
@main
struct AotTool {
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())

        guard let outputPath = arguments.first else {
            fail(reason: "не задан путь вывода")
        }

        let scanner = ClassPathBeanDefinitionScanner()
        let beans = scanner.scan(sources: sources(from: Array(arguments.dropFirst())))

        // Диагностика скана — ошибки СБОРКИ: аннотация, которая не станет бином, обязана быть видна
        // здесь, а не всплыть на старте приложения отсутствующим бином.
        if !scanner.problems.isEmpty {
            for problem in scanner.problems {
                report(message: problem.message)
            }
            fail(reason: "проблем скана: \(scanner.problems.count) — BeanScan не сгенерирован")
        }

        let generated =
            BeanRegistrationsAotContribution().generateCode(
                for: beans,
                configurations: scanner.configurations,
                typeModules: scanner.moduleForType
            ) + "\n"

        do {
            try generated.write(toFile: outputPath, atomically: true, encoding: .utf8)
        } catch {
            fail(reason: "не записал \(outputPath): \(error)")
        }
    }

    /// Аргументы после пути вывода — пары «Модуль» «путь-к-.swift», идём по две. Транзитивное
    /// замыкание супертипов требует ГЛОБАЛЬНОГО прохода: сперва читаем ВСЕ исходники, потом
    /// сканируем разом.
    private static func sources(from pairs: [String]) -> [(module: String, text: String)] {
        var sources: [(module: String, text: String)] = []
        var index = 0
        while index + 1 < pairs.count {
            let module = pairs[index]
            let path = pairs[index + 1]
            index += 2
            guard let contents = try? String(contentsOfFile: path, encoding: .utf8) else {
                fail(
                    reason:
                        "не прочитал исходник \(path) — скан был бы неполным, бины из этого файла пропали бы молча"
                )
            }
            sources.append((module: module, text: contents))
        }

        return sources
    }

    private static func report(message: String) {
        FileHandle.standardError.write(Data("SparkIoCAotTool: \(message)\n".utf8))
    }

    /// Сказать в stderr и уронить сборку. Тихо продолжать нельзя: пропущенный исходник или
    /// незамеченная проблема скана превращаются в отсутствующий бин и `noSuchBeanDefinition` в
    /// другом конце графа — далеко от причины.
    private static func fail(reason: String) -> Never {
        report(message: reason)
        exit(1)
    }
}

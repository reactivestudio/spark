import SparkIoC

/// `@UseCase` — ровно один сценарий. Конструктор внедрения показывает все три вида точек:
/// одиночный тип с `@Primary`-кандидатом, коллекция всех реализаций типа и бин, рождённый
/// `@Bean`-методом `@Configuration`. Ни одного `getBean` в теле — это IoC, а не service locator.
@UseCase
public struct Greet {
    private let policy: GreetingPolicy
    private let decorations: [GreetingDecoration]
    private let settings: GreetingSettings
    private let log: GreetingLog

    public init(
        policy: GreetingPolicy,
        decorations: [GreetingDecoration],
        settings: GreetingSettings,
        log: GreetingLog
    ) {
        self.policy = policy
        self.decorations = decorations
        self.settings = settings
        self.log = log
    }

    public func callAsFunction() -> String {
        let greeting = decorations.reduce(policy.salutation(for: settings.audience)) { text, decoration in
            decoration.decorate(greeting: text)
        }
        log.record(greeting: greeting)

        return greeting
    }
}

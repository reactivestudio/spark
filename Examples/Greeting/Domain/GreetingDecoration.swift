import SparkIoC

/// Контракт, у которого реализаций СКОЛЬКО УГОДНО: такие внедряются коллекцией (`[GreetingDecoration]`
/// в конструкторе), и контейнер подставит все зарегистрированные — аналог `List<Interface>` Spring.
/// Порядок не гарантирован, поэтому украшения обязаны быть коммутативны.
public protocol GreetingDecoration {
    func decorate(greeting: String) -> String
}

@Component
public struct ExclamationDecoration: GreetingDecoration {
    public init() {}

    public func decorate(greeting: String) -> String {
        "\(greeting)!"
    }
}

@Component
public struct QuotesDecoration: GreetingDecoration {
    public init() {}

    public func decorate(greeting: String) -> String {
        "«\(greeting)»"
    }
}

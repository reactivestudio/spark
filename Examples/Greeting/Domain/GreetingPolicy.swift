import SparkIoC

/// Доменный контракт: как обращаться к человеку. Две реализации — чтобы в примере был живой `@Primary`
/// (иначе резолв по типу упёрся бы в `noUniqueBeanDefinition`).
public protocol GreetingPolicy {
    func salutation(for name: String) -> String
}

/// `@DomainService` — правило предметной области, не оркестрация. `@Primary`: при резолве по
/// `GreetingPolicy` побеждает этот, хотя кандидатов двое.
@Primary
@DomainService
public struct FormalGreetingPolicy: GreetingPolicy {
    public init() {}

    public func salutation(for name: String) -> String {
        "Hello, \(name)"
    }
}

/// Второй кандидат на тот же тип — и заодно показ `@Lazy`: бин уходит из жадной преинстанциации
/// и строится при первом резолве по имени.
@Lazy
@DomainService
public struct CasualGreetingPolicy: GreetingPolicy {
    public init() {}

    public func salutation(for name: String) -> String {
        "Hey \(name)"
    }
}

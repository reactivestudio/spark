import SparkIoC

/// Контракт инфраструктуры: куда складывать сказанное.
public protocol GreetingLog {
    func record(greeting: String)
    func recorded() -> [String]
}

/// `@Repository` — адаптер-хранилище. Он же `DisposableBean`: показывает, что контейнер зовёт
/// `destroy()` на `close()` в порядке, обратном созданию.
@Repository
public final class InMemoryGreetingLog: GreetingLog, DisposableBean {
    private var entries: [String] = []

    public init() {}

    public func record(greeting: String) {
        entries.append(greeting)
    }

    public func recorded() -> [String] {
        entries
    }

    public func destroy() throws {
        entries.removeAll()
    }
}

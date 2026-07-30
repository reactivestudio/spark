import SparkIoC

/// `@Store` — стереотип слоя представления. `@MainActor` тут не украшение: его конструктор
/// изолирован, поэтому скан помечает бин `isMainActorConfined`, генерат строит его через
/// `MainActor.assumeIsolated`, а жадная преинстанциация такой бин пропускает (её актор не
/// гарантирован). Резолвить его обязан главный актор — как это делает корень композиции.
@MainActor
@Store
public final class GreetingStore {
    private let greet: Greet
    public private(set) var greeting = ""

    public init(greet: Greet) {
        self.greet = greet
    }

    public func refresh() {
        greeting = greet()
    }
}

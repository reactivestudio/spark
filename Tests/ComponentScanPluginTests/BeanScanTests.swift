import GreetingExample
import SparkIoC
import Testing

/// Сквозной тест ВСЕЙ петли фреймворка — единственное место, где `ComponentScanPlugin` реально
/// работает: макросы-маркеры в `GreetingExample` → скан плагином на сборке → генерат `BeanScan` →
/// компиляция генерата в этот таргет → подъём контекста → резолв. Юнит-тесты `SparkIoCAot` проверяют
/// начинку скана, но не то, что сгенерированный код вообще СОБИРАЕТСЯ.
///
/// `BeanScan` объявлен не в исходниках, а в файле, который плагин кладёт в `.build`.
@Suite("ComponentScanPlugin: BeanScan → контекст")
struct BeanScanTests {
    private static let audience = "Spark"

    private func run() throws -> ConfigurableApplicationContext {
        try SparkApplication.run(
            environment: Environment(sources: [
                DictionaryPropertySource(values: ["greeting.audience": Self.audience])
            ]),
            definitions: BeanScan.definitions()
        )
    }

    @Test("Граф примера собирается целиком, и в нём есть бины из скана")
    func assemblesScannedGraph() throws {
        let context = try run()

        // Скан подхватил и `@Component`, и специализации по слоям (`@DomainService`/`@UseCase`/…).
        #expect(context.containsBeanDefinition(name: "greet"))
        #expect(context.containsBeanDefinition(name: "inMemoryGreetingLog"))
        #expect(context.containsBeanDefinition(name: "greetingStore"))
    }

    @Test("@Primary решает, кто из двух реализаций интерфейса победит по типу")
    func primaryWinsAmongPolicies() throws {
        let context = try run()

        #expect(try context.getBean(ofType: GreetingPolicy.self) is FormalGreetingPolicy)
        // Второй кандидат никуда не делся — он доступен по имени.
        #expect(try context.getBean(name: "casualGreetingPolicy") is CasualGreetingPolicy)
    }

    @Test("Коллекционная точка внедрения получает ВСЕ реализации интерфейса")
    func collectionInjectionSeesEveryImplementation() throws {
        let context = try run()

        #expect(try context.getBeans(ofType: GreetingDecoration.self).count == 2)
    }

    @Test("@Bean из @Configuration подмешан в тот же BeanScan и читает Environment")
    func configurationBeanReadsEnvironment() throws {
        let context = try run()

        #expect(try context.getBean(ofType: GreetingSettings.self).audience == Self.audience)
    }

    @Test("Сценарий отрабатывает на собранном графе: политика, украшения, настройки, журнал")
    func useCaseRunsOnAssembledGraph() throws {
        let context = try run()
        let greet = try context.getBean(ofType: Greet.self)

        let greeting = greet()

        // Порядок украшений не гарантирован (коллекция резолвится картой) — потому проверяем
        // вклад каждого по отдельности, а не итоговую строку целиком.
        #expect(greeting.contains("Hello, \(Self.audience)"))
        #expect(greeting.contains("!"))
        #expect(greeting.contains("«"))
        #expect(try context.getBean(ofType: GreetingLog.self).recorded() == [greeting])
    }

    /// Тест НЕ `@MainActor` — и это главное в нём: `run()` жадно строит синглтоны на негарантированном
    /// акторе. Если бы скан не пометил `@MainActor`-стор `isMainActorConfined`, преинстанциация полезла
    /// бы в его изолированный конструктор и уронила бы процесс трапом `assumeIsolated`.
    @Test("@MainActor-бин не попадает в жадную сборку — контекст поднимается вне главного актора")
    func mainActorBeanStaysOutOfEagerInstantiation() throws {
        #expect(throws: Never.self) {
            _ = try run()
        }
    }

    @Test("@MainActor-бин резолвится на главном акторе и остаётся синглтоном")
    @MainActor
    func mainActorBeanResolvesOnMainActor() throws {
        let context = try run()

        let store = try context.getBean(ofType: GreetingStore.self)
        store.refresh()

        #expect(store.greeting.contains("Hello, \(Self.audience)"))
        #expect(try store === context.getBean(ofType: GreetingStore.self))
    }

    @Test("close() зовёт destroy() у DisposableBean-адаптера")
    func closeDestroysDisposableBeans() throws {
        let context = try run()
        let log = try context.getBean(ofType: InMemoryGreetingLog.self)
        log.record(greeting: "before close")

        context.close()

        #expect(log.recorded().isEmpty)
    }
}

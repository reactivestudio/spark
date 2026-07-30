import SparkBeans
import SparkBoot
import SparkCore
import Testing

private final class Kettle {}

@Suite("SparkApplication.run")
struct SparkApplicationTests {
    private func kettleHolder() -> BeanDefinitionHolder {
        BeanDefinitionHolder(
            name: "kettle",
            definition: BeanDefinition(
                beanType: Kettle.self,
                targetTypes: [Kettle.self],
                instanceSupplier: { _ in Kettle() }
            )
        )
    }

    @Test("run отдаёт УЖЕ собранный контекст: бины резолвятся без ручного refresh")
    func runReturnsRefreshedContext() throws {
        let context = try SparkApplication.run(definitions: [kettleHolder()])

        #expect(try context.getBean(ofType: Kettle.self) === context.getBean(ofType: Kettle.self))
    }

    @Test("Окружение из аргумента доезжает до контекста и до бинов")
    func runPassesEnvironmentThrough() throws {
        let environment = Environment(sources: [DictionaryPropertySource(values: ["app.mode": "test"])])

        let context = try SparkApplication.run(environment: environment, definitions: [])

        #expect(context.environment.getProperty(name: "app.mode") == "test")
        #expect(try context.getBean(ofType: Environment.self).getProperty(name: "app.mode") == "test")
    }

    @Test("Кривая проводка роняет старт (fail-fast), а не всплывает при первом резолве")
    func runFailsFastOnBrokenWiring() {
        let broken = BeanDefinitionHolder(
            name: "broken",
            definition: BeanDefinition(
                beanType: Kettle.self,
                targetTypes: [Kettle.self],
                instanceSupplier: { factory in try factory.getBean(name: "missing") }
            )
        )

        #expect(throws: BeansException.self) {
            _ = try SparkApplication.run(definitions: [broken])
        }
    }

    @Test("Тот, кто контекст поднял, вправе его свернуть — run отдаёт ConfigurableApplicationContext")
    func runReturnsOwnableContext() throws {
        let context = try SparkApplication.run(definitions: [kettleHolder()])

        context.close()

        #expect(throws: BeansException.self) {
            _ = try context.getBean(ofType: Kettle.self)
        }
    }
}

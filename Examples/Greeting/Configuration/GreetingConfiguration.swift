import SparkIoC

/// Настройки, собранные из окружения. Обычный value-тип, бином его делает `@Bean`-метод ниже —
/// ровно тот случай, ради которого `@Configuration` и нужен: тип не наш, или сборка нетривиальна,
/// или значение приходит из `Environment` — стереотипом такое не пометить.
public struct GreetingSettings {
    public let audience: String

    public init(audience: String) {
        self.audience = audience
    }
}

/// `@Configuration` — держатель фабрик бинов. Макрос дописывает ему `definitions()`, а скан
/// подмешивает результат в общий `BeanScan`: перечислять конфиги в bootstrap руками не нужно.
/// Параметры `@Bean`-метода резолвятся из контейнера — здесь это авто-зарегистрированное окружение.
@Configuration
public struct GreetingConfiguration {
    public init() {}

    @Bean
    public func greetingSettings(environment: Environment) -> GreetingSettings {
        GreetingSettings(audience: environment.getProperty(name: "greeting.audience", default: "World"))
    }
}

import Foundation
import SparkCore
import Testing

@Suite("Environment / property-source")
struct EnvironmentTests {
    @Test("Приоритет источников: первый не-nil выигрывает")
    func firstSourceWins() {
        let environment = Environment(sources: [
            DictionaryPropertySource(values: ["app.mode": "fast"]),
            DictionaryPropertySource(values: ["app.mode": "slow"]),
        ])

        #expect(environment.getProperty(name: "app.mode") == "fast")
    }

    @Test("Нет ключа — дефолт")
    func fallsBackToDefault() {
        let environment = Environment(sources: [DictionaryPropertySource(values: [:])])

        #expect(environment.getProperty(name: "missing.key", default: "def") == "def")
    }

    @Test("env relaxed binding: app.storage.dir ← APP_STORAGE_DIR")
    func relaxedEnvBinding() {
        let source = EnvironmentVariablesPropertySource(values: ["APP_STORAGE_DIR": "/tmp/app"])
        let environment = Environment(sources: [source])

        #expect(environment.getProperty(name: "app.storage.dir") == "/tmp/app")
    }

    @Test("url-геттер раскрывает значение, иначе дефолт")
    func urlGetter() {
        let fallback = URL(fileURLWithPath: "/var/default")
        let overridden = Environment(sources: [DictionaryPropertySource(values: ["dir": "/tmp/x"])])
        let empty = Environment(sources: [DictionaryPropertySource(values: [:])])

        #expect(overridden.getProperty(name: "dir", default: fallback).path == "/tmp/x")
        #expect(empty.getProperty(name: "dir", default: fallback) == fallback)
    }

    @Test("bool-геттер понимает истинные литералы")
    func boolGetter() {
        let environment = Environment(sources: [DictionaryPropertySource(values: ["on": "yes", "off": "0"])])

        #expect(environment.getProperty(name: "on", default: false))
        #expect(environment.getProperty(name: "off", default: true) == false)
        #expect(environment.getProperty(name: "absent", default: true))
    }
}

@Suite("PropertyResolver")
struct PropertyResolverTests {
    private let environment = Environment(sources: [
        DictionaryPropertySource(values: ["present": "yes"])
    ])

    @Test("containsProperty различает «есть ключ» и «нет ключа»")
    func containsProperty() {
        #expect(environment.containsProperty(name: "present"))
        #expect(environment.containsProperty(name: "absent") == false)
    }

    @Test("getRequiredProperty: обязательная настройка падает, а не подставляет тихий дефолт")
    func requiredPropertyFailsWhenMissing() throws {
        #expect(try environment.getRequiredProperty(name: "present") == "yes")

        // Ошибка окружения — из SparkCore, а НЕ BeansException: ядро настроек про бины не знает
        // (в Spring так же — `spring-core` ↔ `spring-beans`).
        #expect(throws: EnvironmentException.requiredPropertyMissing(name: "absent")) {
            _ = try environment.getRequiredProperty(name: "absent")
        }
    }

    @Test("Environment годится там, где нужен только PropertyResolver")
    func environmentIsPropertyResolver() {
        // Кому нужна одна настройка — зависит от чтения, а не от устройства приоритетов источников.
        let resolver: any PropertyResolver = environment

        #expect(resolver.getProperty(name: "present", default: "no") == "yes")
    }
}

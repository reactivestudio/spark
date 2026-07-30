/// Ошибка чтения конфигурации. Spring бросает тут `IllegalStateException` из `getRequiredProperty`,
/// то есть НЕ `BeansException`: `spring-core` про бины не знает, и наше ядро настроек — тоже.
/// Отдельный тип здесь не косметика, а следствие разреза модулей: если бы окружение бросало
/// `BeansException`, ядро настроек пришлось бы посадить на контейнер, которого оно не касается.
public enum EnvironmentException: Error, Equatable {
    /// Нет обязательного свойства конфигурации: обязательная настройка обязана падать на старте,
    /// а не подставлять тихий дефолт. Spring: `getRequiredProperty` → `IllegalStateException`.
    case requiredPropertyMissing(name: String)
}

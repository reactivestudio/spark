/// Spring `BeansException` (в Java unchecked). У нас — бросаемый enum с кейсами-аналогами
/// подклассов: `getBean` КИДАЕТ, а не возвращает `nil` (как в Spring); fail-fast на старте ловит
/// корень композиции (bootstrap приложения).
///
/// Ошибки чтения конфигурации сюда не входят — они в `SparkCore.EnvironmentException`: окружение
/// живёт ниже контейнера и про бины не знает (в Spring так же, `spring-core` ↔ `spring-beans`).
public enum BeansException: Error {
    /// Нет бина, подходящего по типу. Spring: `NoSuchBeanDefinitionException(Class)`.
    case noSuchBeanDefinition(Any.Type)
    /// Нет бина с таким именем. Spring: `NoSuchBeanDefinitionException(String)`.
    case noSuchBeanDefinitionNamed(String)
    /// По типу подходит ≥2 кандидата и ни один не `@Primary`. Spring: `NoUniqueBeanDefinitionException`.
    case noUniqueBeanDefinition(Any.Type, candidates: [String])
    /// Бин есть, но не приводится к требуемому типу. Spring: `BeanNotOfRequiredTypeException`.
    case beanNotOfRequiredType(name: String, required: Any.Type, actual: Any.Type)
    /// Ошибка при сборке бина (пробрасывает причину из supplier'а). Spring: `BeanCreationException`.
    case beanCreation(name: String, cause: Error)
    /// Проблема регистрации определения (напр. дубликат имени). Spring: `BeanDefinitionStoreException`.
    case beanDefinitionStore(name: String, reason: String)
    /// Цикл во внедрении через конструктор: бин уже в процессе сборки. Spring:
    /// `BeanCurrentlyInCreationException`. `path` — замкнувшийся участок стека сборки целиком
    /// (`a → b → a`): одно имя, на котором споткнулись, оставляет искать вторую половину кольца
    /// руками. Сюда доезжают только циклы, которых не увидел скан (`@Configuration`/ручные
    /// определения) — граф `@Component`-бинов ломается ещё на сборке, диагностикой `SparkAot`.
    case beanCurrentlyInCreation(name: String, path: [String])
    /// Повторный `refresh()`: контекст уже собран. Spring кидает тут `IllegalStateException`
    /// («does not support multiple refresh attempts») — у нас типизированный кейс, чтобы ошибка не
    /// притворялась дублем имени бина.
    case contextAlreadyRefreshed
    /// Резолв из закрытого контекста: синглтоны уже уничтожены. Spring кидает тут
    /// `IllegalStateException` из `assertBeanFactoryActive` — отдать полуразрушенный бин хуже ошибки.
    case contextClosed
}

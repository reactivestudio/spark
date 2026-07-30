import SwiftSyntax

/// Префикс доступа для witness'а, который макрос дописывает в extension типа.
///
/// Правило одно: witness обязан быть НЕ МЕНЕЕ доступен, чем требование протокола, иначе тип
/// протоколу не соответствует и сборка встаёт. Два частных случая ломают наивное «повторить
/// модификатор типа»: `open` у static-члена не бывает, а `private` witness в extension требование
/// не удовлетворяет — минимум `fileprivate`.
enum AccessPrefix {
    /// Префикс с завершающим пробелом — чтобы вклеиваться в генерируемую строку без ветвлений на
    /// стороне вызова. Дефолтный доступ даёт пустую строку.
    static func forExtensionMember(of declaration: some DeclGroupSyntax) -> String {
        let levels: Set<String> = ["open", "public", "package", "internal", "fileprivate", "private"]
        let level = declaration.modifiers.first { levels.contains($0.name.text) }?.name.text

        return level.map { name in
            switch name {
            case "open": "public "
            case "private": "fileprivate "
            default: "\(name) "
            }
        } ?? ""
    }
}

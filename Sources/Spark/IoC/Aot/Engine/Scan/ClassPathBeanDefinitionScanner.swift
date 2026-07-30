import SwiftParser

/// Скан «класспаса» на `@Component` (точное имя из Spring — `ClassPathBeanDefinitionScanner`, что
/// метод `doScan` отдаёт набором определений бинов). За один проход по ВСЕМ файлам строит граф
/// наследования (`TypeHierarchy`: кто от кого наследуется, какие протоколы — PAT) и собирает
/// кандидатов, затем на каждого считает `targetTypes` = транзитивное замыкание супертипов. Это
/// компиляционная замена рантайм-рефлексии Spring: в Swift нельзя спросить метатип о конформансе
/// без экземпляра, поэтому «наш classloader» — сам исходник.
///
/// После `scan` в `moduleForType` лежит карта «тип → модуль объявления» — генерат по ней
/// импортирует и квалифицирует ровно те типы, что поминает; а в `problems` — всё, что выглядит
/// рабочей аннотацией, но бином не станет (скан НЕ МОЛЧИТ, см. [`ScanProblem`]).
public final class ClassPathBeanDefinitionScanner {
    private let hierarchy = TypeHierarchy()

    /// Найденные `@Configuration`-типы (заполняется `scan`). Генерат подмешивает их `definitions()`
    /// в общий `BeanScan`, чтобы источник определений был один. См. [`ScannedConfiguration`].
    public private(set) var configurations: [ScannedConfiguration] = []

    /// Диагностика скана (заполняется `scan`). Не пуста — процессор роняет сборку.
    public private(set) var problems: [ScanProblem] = []

    public init() {}

    public var moduleForType: [String: String] {
        hierarchy.moduleForType
    }

    public func scan(sources: [(module: String, text: String)]) -> [ScannedGenericBeanDefinition] {
        var candidates: [ComponentCandidate] = []
        for source in sources {
            let visitor = ComponentScanVisitor(module: source.module, hierarchy: hierarchy)
            visitor.walk(Parser.parse(source: source.text))
            candidates.append(contentsOf: visitor.candidates)
            configurations.append(contentsOf: visitor.configurations)
            problems.append(contentsOf: visitor.problems)
        }

        let beans = candidates.map { candidate in
            ScannedGenericBeanDefinition(
                module: candidate.module,
                concreteType: candidate.concreteType,
                name: candidate.name ?? decapitalize(name: candidate.concreteType),
                scope: candidate.scope,
                isMainActor: candidate.isMainActor,
                isLazyInit: candidate.isLazyInit,
                isPrimary: candidate.isPrimary,
                targetTypes: hierarchy.closure(of: candidate.concreteType),
                dependencies: candidate.dependencies
            )
        }
        reportDuplicateNames(among: beans)
        reportAmbiguousTypes(among: beans)
        reportDependencyCycles(among: beans)

        return confineToMainActor(beans: beans)
    }

    /// Индекс «тип → кто его поставляет» по `targetTypes`. Тот же, по которому резолвит рантайм
    /// (`byType` в `DefaultListableBeanFactory`), — потому по нему честно ходить графом на компиляции.
    private func providers(among beans: [ScannedGenericBeanDefinition]) -> [String: [Int]] {
        var providersByType: [String: [Int]] = [:]
        for (index, bean) in beans.enumerated() {
            for targetType in bean.targetTypes {
                providersByType[targetType, default: []].append(index)
            }
        }

        return providersByType
    }

    /// Кого РЕАЛЬНО построит контейнер ради этой точки внедрения — повторяя выбор рантайма
    /// (`uniqueName(among:forType:)`), а не «всех, кто подходит»:
    /// - коллекция (`[T]`) — строятся все реализации, значит рёбра ко всем;
    /// - одиночная зависимость с одним кандидатом — ребро к нему;
    /// - несколько кандидатов и ровно один `@Primary` — ребро только к нему: остальные при сборке
    ///   этого бина не трогаются, и считать их за цикл значило бы соврать;
    /// - несколько кандидатов без `@Primary` — рёбер нет вовсе. Это неоднозначность
    ///   (`noUniqueBeanDefinition` при резолве), отдельная беда; выдумывать поверх неё ещё и цикл —
    ///   значит уронить сборку по ложному поводу.
    private func injected(
        for dependency: DependencyDescriptor,
        beans: [ScannedGenericBeanDefinition],
        providersByType: [String: [Int]]
    ) -> [Int] {
        let candidates = providersByType[dependency.type] ?? []
        if dependency.isCollection || candidates.count <= 1 {
            return candidates
        }
        let primary = candidates.filter { beans[$0].isPrimary }

        return primary.count == 1 ? primary : []
    }

    /// Цикл во внедрении через конструктор: `A` ждёт `B`, `B` ждёт `A` — контейнеру такой граф не
    /// собрать никогда. В рантайме это `beanCurrentlyInCreation` на старте приложения; здесь тот же
    /// граф виден на компиляции целиком, поэтому ловим раньше и печатаем ВЕСЬ замкнувшийся путь, а не
    /// одно имя, на котором споткнулись.
    ///
    /// Обход — обычный DFS с пометкой «в текущем стеке»: каждый цикл направленного графа содержит
    /// хотя бы одно обратное ребро, поэтому молча не проскочит ни один. Печатается по одному пути на
    /// обратное ребро (для взаимно перепутанных бинов это не обязательно кратчайший цикл, но всегда
    /// настоящий); дубли одного и того же пути отсеиваются.
    private func reportDependencyCycles(among beans: [ScannedGenericBeanDefinition]) {
        let providersByType = providers(among: beans)
        var visited = [Bool](repeating: false, count: beans.count)
        var onStack = [Bool](repeating: false, count: beans.count)
        var stack: [Int] = []
        var reported: Set<String> = []

        func successors(of index: Int) -> [Int] {
            var next: [Int] = []
            var seen: Set<Int> = []
            for dependency in beans[index].dependencies {
                let injected = injected(for: dependency, beans: beans, providersByType: providersByType)
                next.append(contentsOf: injected.filter { seen.insert($0).inserted })
            }

            return next
        }

        func walk(from index: Int) {
            visited[index] = true
            onStack[index] = true
            stack.append(index)
            for next in successors(of: index) {
                if onStack[next], let start = stack.firstIndex(of: next) {
                    report(cycle: Array(stack[start...]), among: beans, reported: &reported)
                } else if !visited[next] {
                    walk(from: next)
                }
            }
            stack.removeLast()
            onStack[index] = false
        }

        for index in beans.indices where !visited[index] {
            walk(from: index)
        }
    }

    private func report(
        cycle: [Int],
        among beans: [ScannedGenericBeanDefinition],
        reported: inout Set<String>
    ) {
        let culprit = beans[cycle[0]]
        // Путь замыкаем на исходный бин — иначе «A → B» не читается как цикл.
        let path = (cycle + [cycle[0]]).map { "\(beans[$0].module).\(beans[$0].concreteType)" }
            .joined(separator: " → ")
        guard reported.insert(path).inserted else { return }

        problems.append(
            ScanProblem(
                module: culprit.module,
                subject: culprit.concreteType,
                reason: "цикл во внедрении через конструктор: \(path) — каждый ждёт следующего, "
                    + "контейнер такой граф не соберёт; разорви кольцо (вынеси общее в третий бин "
                    + "или отдай зависимость параметром метода, а не конструктора)"
            ))
    }

    /// Разнести конфайнмент главного актора по графу зависимостей до неподвижной точки: бин confined,
    /// если сам `@MainActor` ИЛИ хоть одна его зависимость закрыта confined-бином. Иначе такой бин
    /// остался бы жадным, и `preInstantiateSingletons` полез бы строить `@MainActor`-зависимость на
    /// негарантированном акторе — а это трап `assumeIsolated`, рушащий процесс, вместо ошибки.
    private func confineToMainActor(beans: [ScannedGenericBeanDefinition]) -> [ScannedGenericBeanDefinition] {
        let providersByType = providers(among: beans)
        var confined = beans.map(\.isMainActor)
        var changed = true
        while changed {
            changed = false
            for (index, bean) in beans.enumerated() where !confined[index] {
                let dependsOnConfined = bean.dependencies.contains { dependency in
                    (providersByType[dependency.type] ?? []).contains { confined[$0] }
                }
                guard dependsOnConfined else { continue }
                confined[index] = true
                changed = true
            }
        }

        return beans.enumerated().map { index, bean in
            confined[index] ? bean.confinedToMainActor() : bean
        }
    }

    /// Имя бина — КЛЮЧ реестра: два бина под одним именем не уживутся. Иначе это всплывало бы на
    /// старте приложения (`beanDefinitionStore`); ловим на сборке, с указанием обоих виновников.
    private func reportDuplicateNames(among beans: [ScannedGenericBeanDefinition]) {
        var beansByName: [String: [ScannedGenericBeanDefinition]] = [:]
        for bean in beans {
            beansByName[bean.name, default: []].append(bean)
        }
        for (name, clashing) in beansByName.sorted(by: { $0.key < $1.key }) where clashing.count > 1 {
            let owners = clashing.map { "\($0.module).\($0.concreteType)" }.sorted().joined(separator: ", ")
            problems.append(
                ScanProblem(
                    module: clashing[0].module,
                    subject: name,
                    reason: "имя бина занято \(clashing.count) типами (\(owners)) — имя это ключ реестра, "
                        + "дай одному явное `name:`"
                ))
        }
    }

    /// Простое имя типа, объявленное в ДВУХ модулях, генерат написать не может: ни `Тип.self` (в
    /// импортах оба модуля — неоднозначность), ни `Модуль.Тип.self` (какой из?). Ругаемся только на
    /// те имена, что реально попадают в генерат, — одноимённые внутренние типы никому не мешают.
    private func reportAmbiguousTypes(among beans: [ScannedGenericBeanDefinition]) {
        for bean in beans {
            let mentioned = [bean.concreteType] + bean.targetTypes + bean.dependencies.map(\.type)
            var seen: Set<String> = []
            for identifier in mentioned.flatMap(TypeHierarchy.identifiers)
            where seen.insert(identifier).inserted {
                let modules = hierarchy.modules(declaring: identifier)
                guard modules.count > 1 else { continue }
                problems.append(
                    ScanProblem(
                        module: bean.module,
                        subject: bean.concreteType,
                        reason:
                            "тип `\(identifier)` объявлен в модулях \(modules.sorted().joined(separator: ", "))"
                            + " — генерату не решить, который имелся в виду; переименуй один"
                    ))
            }
        }
    }

    private func decapitalize(name: String) -> String {
        guard let first = name.first else { return name }

        return first.lowercased() + name.dropFirst()
    }
}

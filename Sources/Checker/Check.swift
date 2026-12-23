import Foundation

public struct Finding: Hashable {
    public enum Kind: String {
        /// The package is downloaded, and no target uses it
        case package
        /// The target asks for it and never imports it
        case unused
        /// The target imports it and does not ask for it
        case missing
    }

    public var kind: Kind
    public var target: String
    public var name: String
    public var package: String?
    public var file: String
    public var line: Int
    public var text: String
    /// Other packages that go away with this one
    public var drags: [String] = []
}

public struct Report {
    public var findings: [Finding]
    public var packages: Int
    public var targets: Int
    /// Packages that are left when everything unused is gone
    public var needed: Int
}

public func check(_ all: Workspace) throws -> Report {
    let root = all.root
    let manifestLines = ((try? String(contentsOf: root.folder.appendingPathComponent("Package.swift"), encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

    // Which module belongs to which target
    var owner: [String: (package: String?, target: String)] = [:]
    for (id, package) in all.packages {
        for target in package.targets.values where target.type != "test" && target.type != "plugin" {
            for module in target.modules { owner[module] = (id, target.name) }
        }
    }
    for target in root.targets.values { for module in target.modules { owner[module] = (nil, target.name) } }

    var cache: [URL: [Import]] = [:]
    func read(_ file: URL) -> [Import] {
        if let known = cache[file] { return known }
        let text = (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let found = imports(in: text, swift: file.pathExtension == "swift")
        cache[file] = found
        return found
    }

    func target(_ package: String?, _ name: String) -> Target? {
        package.map { all.packages[$0]?.targets[name] } ?? root.targets[name]
    }

    /// Everything that `import module` brings along with @_exported
    var exports: [String: Set<String>] = [:]
    func exported(by module: String) -> Set<String> {
        if let known = exports[module] { return known }
        exports[module] = []
        guard let home = owner[module], let t = target(home.package, home.target) else { return [] }
        var out = Set<String>()
        for file in t.files where file.pathExtension == "swift" {
            for one in read(file) where one.exported {
                out.insert(one.module)
                out.formUnion(exported(by: one.module))
            }
        }
        exports[module] = out
        return out
    }

    /// Where a product comes from
    func find(_ need: Need) -> (package: String, product: Product)? {
        if case let .product(name, package?) = need, let p = all.packages[package.lowercased()] ?? all.packages.values.first(where: { $0.name == package }), let product = p.products[name] {
            return (p.identity, product)
        }
        for id in root.asksFor { if let product = all.packages[id]?.products[need.name] { return (id, product) } }
        return nil
    }

    func line(of name: String, in target: String?) -> Int {
        var start = 0
        // ".target(" stands in front of the name, on the same line or on the one before
        if let target, let i = manifestLines.indices.first(where: { i in
            guard let name = manifestLines[i].range(of: "name: \"\(target)\"") else { return false }
            let before = manifestLines[i][..<name.lowerBound]
            return before.contains("arget(") || (before.allSatisfy(\.isWhitespace) && i > 0 && manifestLines[i - 1].contains("arget("))
        }) { start = i }
        for i in start ..< max(start, manifestLines.count) where manifestLines[i].contains("\"\(name)\"") && !(target != nil && i == start && name == target) { return i + 1 }
        return target == nil ? 1 : start + 1
    }

    var findings: [Finding] = []
    var used = Set<String>() // packages

    for target in root.targets.values.sorted(by: { $0.name < $1.name }) where target.type != "binary" && target.type != "system" {
        var seen: [String: (file: URL, line: Int)] = [:]
        for file in target.files { for one in read(file) where seen[one.module] == nil { seen[one.module] = (file, one.line) } }
        let imported = Set(seen.keys)
        var asked = Set<String>() // modules that the target may import

        for need in target.needs {
            // A target of the same package
            let isOwn: Bool
            if case .product = need { isOwn = false } else { isOwn = root.targets[need.name] != nil }
            if isOwn, let own = root.targets[need.name] {
                asked.formUnion(own.modules)
                // Programs are built for tests, macros and plugins do their work without an import
                if own.type == "regular", !target.files.isEmpty, own.modules.isDisjoint(with: imported) {
                    findings.append(Finding(kind: .unused, target: target.name, name: need.name, package: nil, file: "Package.swift", line: line(of: need.name, in: target.name), text: "\(target.name) asks for \(need.name), but never imports it"))
                }
                continue
            }
            guard let (package, product) = find(need) else { continue }
            let modules = product.targets.reduce(into: Set<String>()) { $0.formUnion(all.packages[package]?.targets[$1]?.modules ?? []) }
            asked.formUnion(modules)
            // A module can be an empty shell that only passes on another one
            let brings = modules.reduce(into: modules) { $0.formUnion(exported(by: $1)) }
            let isUsed = !product.isLibrary || !brings.isDisjoint(with: imported) || target.files.isEmpty
            if isUsed {
                used.insert(package)
            } else {
                let names = modules.sorted().prefix(3).joined(separator: ", ")
                let binary = product.targets.contains { all.packages[package]?.targets[$0]?.type == "binary" }
                findings.append(Finding(kind: .unused, target: target.name, name: product.name, package: package, file: "Package.swift", line: line(of: product.name, in: target.name),
                                        text: "\(target.name) asks for \(product.name)\(product.name == package ? "" : " of \(package)"), but never imports \(names)\(binary ? ". It is a finished library, so look whether it has to be linked anyway" : "")"))
            }
        }

        // What is imported and not asked for
        var reachable = asked
        for module in imported where asked.contains(module) { reachable.formUnion(exported(by: module)) }
        for module in imported.sorted() where !reachable.contains(module) && !target.modules.contains(module) {
            guard let home = owner[module], let spot = seen[module] else { continue }
            if home.package == nil, root.targets[home.target]?.type == "test" { continue }
            let file = spot.file.path.hasPrefix(root.folder.path + "/") ? String(spot.file.path.dropFirst(root.folder.path.count + 1)) : spot.file.path
            let source: String
            if let package = home.package {
                used.insert(package)
                let products = all.packages[package]?.products.values.filter { $0.isLibrary && $0.targets.contains(home.target) }.map(\.name).sorted() ?? []
                if products.isEmpty { source = "It is an inner part of \(package), which offers no product for it" }
                else { source = "Add .product(name: \"\(products.contains(module) ? module : products[0])\", package: \"\(package)\")" + (root.asksFor.contains(package) ? "" : " and \(all.requests[package] ?? "the package \(package)")") }
            } else {
                source = "Add \"\(home.target)\""
            }
            findings.append(Finding(kind: .missing, target: target.name, name: module, package: home.package, file: file, line: spot.line, text: "\(target.name) imports \(module) without asking for it. \(source)"))
        }
    }

    // What the downloads need themselves
    func reach(_ start: [String]) -> Set<String> {
        var out = Set<String>(), next = start
        while let id = next.popLast() {
            guard out.insert(id).inserted else { continue }
            for more in all.packages[id]?.asksFor ?? [] where all.packages[more] != nil && !out.contains(more) { next.append(more) }
        }
        return out
    }
    let direct = root.asksFor.filter { all.packages[$0] != nil }
    let needed = reach(direct.filter { used.contains($0) || all.packages[$0]?.isTool == true })
    for id in direct.sorted() where !used.contains(id) && all.packages[id]?.isTool != true {
        let others = reach(direct.filter { $0 != id })
        let drags = needed.contains(id) ? [] : reach([id]).subtracting(others).subtracting([id]).sorted()
        var text = "No target uses anything of \(id)"
        if needed.contains(id) { text += ". Another package needs it, so it is downloaded anyway" }
        findings.append(Finding(kind: .package, target: "", name: id, package: id, file: "Package.swift", line: packageLine(id, manifestLines), text: text, drags: drags))
    }
    // "overpacked:ignore" in a comment on the same line
    var texts: [String: [Substring]] = [:]
    findings.removeAll { one in
        if texts[one.file] == nil { texts[one.file] = ((try? String(contentsOf: root.folder.appendingPathComponent(one.file), encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false) }
        let lines = texts[one.file]!
        return one.line <= lines.count && lines[one.line - 1].contains("overpacked:ignore")
    }
    let order: [Finding.Kind] = [.package, .unused, .missing]
    findings.sort { (order.firstIndex(of: $0.kind)!, $0.target, $0.name) < (order.firstIndex(of: $1.kind)!, $1.target, $1.name) }
    return Report(findings: findings, packages: all.packages.count, targets: root.targets.count, needed: needed.count)
}

private func packageLine(_ id: String, _ lines: [String]) -> Int {
    (lines.firstIndex { $0.contains(".package(") && $0.lowercased().contains(id) } ?? lines.firstIndex { $0.lowercased().contains(id) } ?? 0) + 1
}

public func words(_ report: Report, colour: Bool) -> String {
    func paint(_ code: String, _ text: String) -> String { colour ? "\u{1b}[\(code)m\(text)\u{1b}[0m" : text }
    var out = "\n"
    let titles: [(Finding.Kind, String, String)] = [
        (.package, "Downloaded for nothing", "31"), (.unused, "Asked for and not used", "33"), (.missing, "Works only because something else brings it", "36"),
    ]
    for (kind, title, code) in titles {
        let list = report.findings.filter { $0.kind == kind }
        if list.isEmpty { continue }
        out += paint("1", title) + "\n"
        for one in list {
            out += "  " + paint("2", "\(one.file):\(one.line)") + "\n"
            out += "    " + one.text.replacingOccurrences(of: one.name, with: paint(code, one.name), options: [], range: one.text.range(of: one.name)) + "\n"
            if !one.drags.isEmpty { out += "    " + paint("2", "\(one.drags.count) more would go with it: \(one.drags.joined(separator: ", "))") + "\n" }
        }
        out += "\n"
    }
    if report.findings.isEmpty { out += paint("32", "Nothing too much.") + " \(report.targets) targets use everything they ask for.\n" }
    if report.packages > 0 { out += "\(report.packages) package\(report.packages == 1 ? "" : "s") downloaded, \(report.needed) needed\n" }
    return out + "\n"
}

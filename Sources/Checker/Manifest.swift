import Foundation

public struct Failure: Error, CustomStringConvertible {
    public var description: String
    init(_ text: String) { description = text }
}

/// How a target names something it needs.
enum Need: Hashable {
    case target(String)
    case product(String, package: String?)
    case byName(String)

    var name: String {
        switch self {
        case let .target(n), let .byName(n), let .product(n, _): return n
        }
    }
}

struct Target {
    var name: String
    var type: String
    var needs: [Need]
    var folder: URL
    var files: [URL]
    var hasPlugins: Bool

    /// The names that can stand after `import`
    var modules: Set<String> = []
}

struct Product {
    var name: String
    var isLibrary: Bool
    var targets: [String]
}

/// One Package.swift, read by Swift itself.
struct Manifest {
    var name: String
    var identity: String
    var folder: URL
    var targets: [String: Target] = [:]
    var products: [String: Product] = [:]
    /// Only for the command line, like swift-docc-plugin
    var isTool: Bool { !products.isEmpty && !products.values.contains { $0.isLibrary } }

    /// Identities of the packages it asks for
    var asksFor: [String] = []

    init(folder: URL, identity: String, dump: Data) throws {
        guard let json = try JSONSerialization.jsonObject(with: dump) as? [String: Any] else { throw Failure("swift package dump-package said something strange") }
        self.folder = folder
        self.identity = identity
        name = json["name"] as? String ?? identity
        for t in json["targets"] as? [[String: Any]] ?? [] {
            guard let name = t["name"] as? String else { continue }
            let type = t["type"] as? String ?? "regular"
            var needs: [Need] = []
            for d in t["dependencies"] as? [[String: Any]] ?? [] {
                if let a = d["byName"] as? [Any], let n = a.first as? String { needs.append(.byName(n)) }
                if let a = d["target"] as? [Any], let n = a.first as? String { needs.append(.target(n)) }
                if let a = d["product"] as? [Any], let n = a.first as? String { needs.append(.product(n, package: a.count > 1 ? a[1] as? String : nil)) }
            }
            let at = Manifest.place(of: name, type: type, path: t["path"] as? String, in: folder)
            // Resources are copied, not compiled, even if they end with .swift
            let resources = (t["resources"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
            let excluded = ((t["exclude"] as? [String] ?? []) + resources).map { at.appendingPathComponent($0).standardizedFileURL.path }
            let only = (t["sources"] as? [String])?.map { at.appendingPathComponent($0).standardizedFileURL.path }
            var target = Target(name: name, type: type, needs: needs, folder: at, files: type == "binary" ? [] : Manifest.sources(in: at, excluded: excluded, only: only), hasPlugins: !((t["pluginUsages"] as? [Any])?.isEmpty ?? true))
            target.modules = Manifest.modules(of: target, headers: t["publicHeadersPath"] as? String)
            targets[name] = target
        }
        for p in json["products"] as? [[String: Any]] ?? [] {
            guard let name = p["name"] as? String else { continue }
            let type = p["type"] as? [String: Any] ?? [:]
            products[name] = Product(name: name, isLibrary: type["library"] != nil, targets: p["targets"] as? [String] ?? [])
        }
        for d in json["dependencies"] as? [[String: Any]] ?? [] {
            for (_, value) in d {
                if let one = (value as? [[String: Any]])?.first, let id = one["identity"] as? String { asksFor.append(id.lowercased()) }
            }
        }
    }

    static func place(of name: String, type: String, path: String?, in folder: URL) -> URL {
        if let path { return folder.appendingPathComponent(path).standardizedFileURL }
        let parents = type == "test" ? ["Tests", "Sources", "Source", "src", "srcs"] : type == "plugin" ? ["Plugins"] : ["Sources", "Source", "src", "srcs"]
        for parent in parents {
            let try1 = folder.appendingPathComponent(parent).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: try1.path) { return try1.standardizedFileURL }
        }
        // Since Swift 5.9 a single target may lie directly in Sources
        return folder.appendingPathComponent(parents[0]).standardizedFileURL
    }

    static let endings: Set<String> = ["swift", "m", "mm", "c", "cc", "cpp", "cxx", "h", "hpp"]

    static func sources(in folder: URL, excluded: [String], only: [String]?) -> [URL] {
        guard let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var out: [URL] = []
        func inside(_ path: String, _ list: [String]) -> Bool { list.contains { path == $0 || path.hasPrefix($0 + "/") } }
        for case let file as URL in all {
            if file.lastPathComponent == ".build" || ["docc", "bundle", "xcassets"].contains(file.pathExtension) { all.skipDescendants(); continue }
            guard endings.contains(file.pathExtension.lowercased()) else { continue }
            let path = file.standardizedFileURL.path
            if inside(path, excluded) || (only.map { !inside(path, $0) } ?? false) { continue }
            out.append(file)
        }
        return out.sorted { $0.path < $1.path }
    }

    static func modules(of target: Target, headers: String?) -> Set<String> {
        var names: Set = [String(target.name.map { $0.isLetter || $0.isNumber || $0 == "_" ? $0 : "_" })]
        for place in ["", "include", headers ?? ""] {
            for file in ["module.modulemap", "module.map"] {
                guard let map = try? String(contentsOf: target.folder.appendingPathComponent(place).appendingPathComponent(file), encoding: .utf8) else { continue }
                for line in map.split(separator: "\n") {
                    let words = line.split(whereSeparator: { " \t{\"".contains($0) }).map(String.init)
                    // "framework module X {", not "explicit module" and not indented ones
                    if let i = words.firstIndex(of: "module"), i + 1 < words.count, line.first?.isWhitespace == false { names.insert(words[i + 1]) }
                }
            }
        }
        return names
    }
}

/// Runs a program and gives back what it prints.
func run(_ words: [String]) throws -> Data {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = words
    // Into files, because a full pipe would stop both sides
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("overpacked-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let out = folder.appendingPathComponent("out"), err = folder.appendingPathComponent("err")
    FileManager.default.createFile(atPath: out.path, contents: nil)
    FileManager.default.createFile(atPath: err.path, contents: nil)
    process.standardOutput = try FileHandle(forWritingTo: out)
    process.standardError = try FileHandle(forWritingTo: err)
    process.standardInput = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        let said = (try? String(contentsOf: err, encoding: .utf8)) ?? ""
        throw Failure("\(words.joined(separator: " ")) failed:\n\(said.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
    return try Data(contentsOf: out)
}

/// The package and everything it downloads.
public struct Workspace {
    var root: Manifest
    var packages: [String: Manifest] = [:]
    /// How Package.swift would ask for a package
    var requests: [String: String] = [:]

    public init(folder: URL) throws {
        let folder = folder.standardizedFileURL
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent("Package.swift").path) else { throw Failure("there is no Package.swift in \(folder.path)") }
        let path = folder.path
        root = try Manifest(folder: folder, identity: folder.lastPathComponent.lowercased(), dump: run(["swift", "package", "--package-path", path, "dump-package"]))
        guard !root.asksFor.isEmpty else { return }
        let tree = try run(["swift", "package", "--package-path", path, "show-dependencies", "--format", "json"])
        // Before the JSON there may be lines about downloading
        guard let start = tree.firstIndex(of: UInt8(ascii: "{")), let json = try JSONSerialization.jsonObject(with: tree[start...]) as? [String: Any] else { throw Failure("swift package show-dependencies said something strange") }
        var places: [String: String] = [:], asks: [String: String] = [:]
        func walk(_ node: [String: Any]) {
            for next in node["dependencies"] as? [[String: Any]] ?? [] {
                guard let id = (next["identity"] as? String)?.lowercased(), let path = next["path"] as? String else { continue }
                if places[id] == nil {
                    places[id] = path
                    if let url = next["url"] as? String, let version = next["version"] as? String, version.first?.isNumber == true { asks[id] = ".package(url: \"\(url)\", from: \"\(version)\")" }
                }
                walk(next)
            }
        }
        walk(json)

        // Each takes a second or so, so several at the same time
        let list = places.sorted { $0.key < $1.key }
        let lock = NSLock()
        var problem: Error?
        var found: [String: Manifest] = [:]
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 4
        for (id, path) in list {
            queue.addOperation {
                do {
                    let one = try Manifest(folder: URL(fileURLWithPath: path), identity: id, dump: run(["swift", "package", "--package-path", path, "dump-package"]))
                    lock.lock(); found[id] = one; lock.unlock()
                } catch {
                    lock.lock(); problem = error; lock.unlock()
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        if let problem { throw problem }
        packages = found
        requests = asks
    }

    init(root: Manifest, packages: [Manifest]) {
        self.root = root
        for p in packages { self.packages[p.identity] = p }
    }
}

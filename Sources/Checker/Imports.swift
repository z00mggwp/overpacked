import Foundation

/// What one file brings in.
public struct Import: Hashable {
    public var module: String
    public var line: Int
    /// `@_exported import`: whoever imports this module gets the other one too
    public var exported: Bool
}

/// Takes out comments and texts, and keeps the lines.
func withoutCommentsAndTexts(_ source: String) -> String {
    var out: [UInt8] = []
    let s = Array(source.utf8)
    out.reserveCapacity(s.count)
    let slash = UInt8(ascii: "/"), star = UInt8(ascii: "*"), quote = UInt8(ascii: "\""), newline = UInt8(ascii: "\n")
    let hash = UInt8(ascii: "#"), back = UInt8(ascii: "\\")
    var i = 0
    func at(_ n: Int) -> UInt8 { n < s.count ? s[n] : 0 }
    while i < s.count {
        let c = s[i]
        if c == slash, at(i + 1) == slash {
            while i < s.count, s[i] != newline { i += 1 }
        } else if c == slash, at(i + 1) == star {
            // Comments can be inside comments
            var depth = 1
            i += 2
            while i < s.count, depth > 0 {
                if s[i] == slash, at(i + 1) == star { depth += 1; i += 2; continue }
                if s[i] == star, at(i + 1) == slash { depth -= 1; i += 2; continue }
                if s[i] == newline { out.append(newline) }
                i += 1
            }
        } else if c == quote || (c == hash && (at(i + 1) == quote || at(i + 1) == hash)) {
            var hashes = 0
            while at(i + hashes) == hash { hashes += 1 }
            guard at(i + hashes) == quote else {
                out.append(contentsOf: s[i ..< i + hashes])
                i += hashes
                continue
            }
            i += hashes
            let long = at(i + 1) == quote && at(i + 2) == quote
            let marks = long ? 3 : 1
            i += marks
            while i < s.count {
                if s[i] == newline {
                    out.append(newline)
                    if !long { break }
                }
                if s[i] == back, hashes == 0 { i += 2; continue }
                if (0 ..< marks).allSatisfy({ at(i + $0) == quote }), (0 ..< hashes).allSatisfy({ at(i + marks + $0) == hash }) {
                    i += marks + hashes
                    break
                }
                i += 1
            }
            out.append(contentsOf: [quote, quote])
        } else {
            out.append(c)
            i += 1
        }
    }
    return String(decoding: out, as: UTF8.self)
}

private let swiftImport = try! NSRegularExpression(
    pattern: #"^\s*((?:@\w+(?:\([^)]*\))?\s+)*)(?:(?:public|package|internal|fileprivate|private)\s+)?import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func|actor)\s+)?([A-Za-z_]\w*)"#)
private let clangImport = try! NSRegularExpression(
    pattern: #"^\s*(?:@import\s+(\w+)|#\s*(?:import|include)\s*<(\w+)/)"#)

public func imports(in source: String, swift: Bool = true) -> [Import] {
    // Headers in <> are neither texts nor comments, so the same cleaning works for C
    let clean = withoutCommentsAndTexts(source)
    var found: [Import] = []
    for (number, line) in clean.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where line.contains("import") || line.contains("include") {
        for part in line.split(separator: ";") {
            let text = String(part)
            let whole = NSRange(text.startIndex..., in: text)
            if swift {
                guard let m = swiftImport.firstMatch(in: text, range: whole), let name = Range(m.range(at: 2), in: text) else { continue }
                let marks = Range(m.range(at: 1), in: text).map { String(text[$0]) } ?? ""
                found.append(Import(module: String(text[name]), line: number + 1, exported: marks.contains("@_exported")))
            } else {
                guard let m = clangImport.firstMatch(in: text, range: whole) else { continue }
                if let name = Range(m.range(at: 1), in: text) ?? Range(m.range(at: 2), in: text) {
                    found.append(Import(module: String(text[name]), line: number + 1, exported: false))
                }
            }
        }
    }
    return found
}

import Foundation
import XCTest
@testable import Checker

final class CheckerTests: XCTestCase {
    func testImports() {
        let source = #"""
        import Foundation
        @testable import App; import Logging
        /* import No1 /* import No2 */
        import No3 */
        // import No4
        let text = """
        import No5
        """
        let other = "import No6", raw = #"a " import No7"#
        @_exported import NIOCore
        public import struct Crypto.SHA256
        @preconcurrency import class  Foo.Bar
        #if canImport(UIKit)
          import UIKit
        #endif
        func importNo8() {}
        @_spi(Testing) import Spi
        """#
        let found = imports(in: source)
        XCTAssertEqual(found.map(\.module), ["Foundation", "App", "Logging", "NIOCore", "Crypto", "Foo", "UIKit", "Spi"])
        XCTAssertEqual(found.first { $0.module == "NIOCore" }, Import(module: "NIOCore", line: 10, exported: true))
        XCTAssertEqual(found.last?.line, 17)
    }

    func testClang() {
        XCTAssertEqual(imports(in: "@import Lottie;\n#import <SDWebImage/SDWebImage.h>\n#include \"x.h\"\n#include <stdio.h>\n", swift: false).map(\.module), ["Lottie", "SDWebImage"])
    }

    /// The whole way, with packages in folders next to each other and the real Swift.
    func testWhole() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("overpacked-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: base) }
        func write(_ path: String, _ text: String) throws {
            let file = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        func package(_ name: String, dependencies: String = "", products: String, targets: String) throws {
            try write("\(name)/Package.swift", "// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: \"\(name)\", products: [\(products)], dependencies: [\(dependencies)], targets: [\(targets)])\n")
        }
        try package("deep", products: ".library(name: \"Deep\", targets: [\"Deep\"])", targets: ".target(name: \"Deep\")")
        try write("deep/Sources/Deep/a.swift", "public let deep = 1\n")
        try package("heavy", dependencies: ".package(path: \"../deep\")", products: ".library(name: \"Heavy\", targets: [\"Heavy\"])", targets: ".target(name: \"Heavy\", dependencies: [.product(name: \"Deep\", package: \"deep\")])")
        try write("heavy/Sources/Heavy/a.swift", "import Deep\npublic let heavy = deep\n")
        try package("kit", products: ".library(name: \"Kit\", targets: [\"Kit\"]), .library(name: \"KitCore\", targets: [\"KitCore\"]), .library(name: \"KitExtra\", targets: [\"KitExtra\"]), .library(name: \"Shell\", targets: [\"Shell\"]), .library(name: \"Linked\", targets: [\"Linked\"])",
                    targets: ".target(name: \"Linked\"), .target(name: \"Shell\", dependencies: [\"KitCore\"]), .target(name: \"KitCore\"), .target(name: \"KitExtra\"), .target(name: \"KitInner\"), .target(name: \"Kit\", dependencies: [\"KitCore\", \"KitInner\"])")
        try write("kit/Sources/KitCore/a.swift", "public let core = 1\n")
        try write("kit/Sources/KitInner/a.swift", "public let inner = 1\n")
        try write("kit/Sources/KitExtra/a.swift", "public let extra = 1\n")
        try write("kit/Sources/Kit/a.swift", "@_exported import KitCore\nimport KitInner\npublic let kit = core\n")
        try write("kit/Sources/Linked/a.swift", "public let linked = 1\n")
        // Nobody imports Shell. It passes on KitCore, so it counts as used
        try write("kit/Sources/Shell/a.swift", "@_exported import KitCore\n")
        try write("app/Sources/App/Examples/example.swift", "import KitExtra\nimport Heavy\n")
        try write("app/Package.swift", """
        // swift-tools-version:5.9
        import PackageDescription
        let package = Package(
            name: "app",
            dependencies: [
                .package(path: "../heavy"),
                .package(path: "../kit"),
            ],
            targets: [
                .target(name: "Model"),
                .executableTarget(
                    name: "App",
                    dependencies: [
                        "Model",
                        .product(name: "Heavy", package: "heavy"),
                        .product(name: "Kit", package: "kit"),
                        .product(name: "KitExtra", package: "kit"),
                        .product(name: "Shell", package: "kit"),
                        .product(name: "Linked", package: "kit"), // overpacked:ignore
                    ],
                    resources: [.copy("Examples")]
                ),
                .testTarget(name: "AppTests", dependencies: ["App"]),
            ]
        )
        """)
        try write("app/Sources/Model/a.swift", "public let model = 1\n")
        // KitCore comes with Kit, because Kit exports it. KitInner does not
        try write("app/Sources/App/main.swift", "import Kit\nimport KitCore\nimport KitInner\n// import Heavy\nprint(kit, core, inner)\n")
        try write("app/Tests/AppTests/a.swift", "import XCTest\n@testable import App\nimport Model\n")

        let report = try check(Workspace(folder: base.appendingPathComponent("app")))
        XCTAssertEqual(report.packages, 3)
        XCTAssertEqual(report.needed, 1)
        let short = report.findings.map { "\($0.kind.rawValue) \($0.target) \($0.name) \($0.file):\($0.line)" }
        XCTAssertEqual(short, [
            "package  heavy Package.swift:6",
            "unused App Heavy Package.swift:15",
            "unused App KitExtra Package.swift:17",
            "unused App Model Package.swift:14",
            "missing App KitInner Sources/App/main.swift:3",
            "missing AppTests Model Tests/AppTests/a.swift:3",
        ])
        XCTAssertEqual(report.findings[0].drags, ["deep"])
        XCTAssertTrue(words(report, colour: false).contains("1 more would go with it: deep"))
    }
}

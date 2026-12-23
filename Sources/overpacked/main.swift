import Checker
import Foundation

let version = "0.1.0"
let usage = """
overpacked: which dependencies does your Swift package not need?

  overpacked            the package in this folder
  overpacked FOLDER     another one
  --version

Ends with 1 if it finds something, so it can guard a pull request. It changes nothing.

"""

var folder = "."
var given = false
for word in CommandLine.arguments.dropFirst() {
    switch word {
    case "--version": print("overpacked \(version)"); exit(0)
    case "-h", "--help": print(usage, terminator: ""); exit(0)
    default:
        if word.hasPrefix("-") || given {
            FileHandle.standardError.write(Data(usage.utf8))
            exit(2)
        }
        folder = word
        given = true
    }
}
do {
    let report = try check(Workspace(folder: URL(fileURLWithPath: folder)))
    let environment = ProcessInfo.processInfo.environment
    let colour = environment["NO_COLOR"] == nil && (isatty(1) == 1 || environment["CLICOLOR_FORCE"] != nil)
    print(words(report, colour: colour), terminator: "")
    exit(report.findings.isEmpty ? 0 : 1)
} catch {
    FileHandle.standardError.write(Data("overpacked: \(error)\n".utf8))
    exit(2)
}

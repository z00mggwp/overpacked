# Contributing

- `Sources/Checker/Imports.swift` reads the imports of a file
- `Sources/Checker/Manifest.swift` asks Swift about the package and its dependencies
- `Sources/Checker/Check.swift` compares the two and writes the report

`swift test` builds small packages in a temporary folder and checks them the whole way. The workflow Proof does what overpacked says in real packages, and builds them.

A wrong finding in a public package is the best report. Please name the package and the commit.

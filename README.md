> **Note:** This project is no longer actively developed. The code and releases stay available.

# overpacked

Which dependencies does your Swift package not need?

```text
$ overpacked

Downloaded for nothing
  Package.swift:6
    No target uses anything of heavy
    1 more would go with it: deep

Asked for and not used
  Package.swift:17
    App asks for KitExtra of kit, but never imports KitExtra

Works only because something else brings it
  Sources/App/main.swift:3
    App imports Yams without asking for it. Add .product(name: "Yams", package: "yams")

12 packages downloaded, 9 needed
```

Swift says nothing about a dependency that no one imports. It is downloaded and built all the same, on every computer and in every CI run. And an import can work for years although nobody asked for it, until another package drops it and your build breaks.

## Install

Linux and macOS, with Swift 5.9 or newer:

```sh
git clone https://github.com/z00mggwp/overpacked
cd overpacked
swift build -c release
sudo cp .build/release/overpacked /usr/local/bin/
```

For Linux there is also a finished program in the [releases](https://github.com/z00mggwp/overpacked/releases).

Then run `overpacked` in the folder with your Package.swift. It changes nothing.

## In GitHub Actions

It ends with 1 if it finds something:

```yaml
- run: |
    curl -sSfL https://github.com/z00mggwp/overpacked/releases/latest/download/overpacked-linux-x86_64 -o overpacked
    chmod +x overpacked
    ./overpacked
```

## Does it tell the truth?

The workflow [Proof](.github/workflows/proof.yml) takes real packages, does everything that overpacked says, and builds them with all their tests. This is what it could delete, and all of them still build on Linux:

| Package | Dependencies of targets that nothing uses |
|---|---|
| SwiftLint | 11 |
| Vapor | 6 |
| Hummingbird | 3 |
| AsyncHTTPClient | 1 |
| Fluent, Swift OpenAPI Generator | 0 |

One of the 11 in SwiftLint is only for macOS, which this proof does not cover.

It understands modules that pass on others with `@_exported import`, `#if canImport`, modules of C and Objective-C, plugins, macros and resources.

Some libraries do their work only by being linked, without any import. If one of them is reported, put `// overpacked:ignore` on its line.

Add what is missing before you delete what is not used. Often the one brings the other.

Projects of Xcode without a Package.swift are not supported.

## License

MIT

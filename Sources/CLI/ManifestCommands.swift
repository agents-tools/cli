import ArgumentParser
import Foundation
import KagomeCore
import KagomeManifest

struct Manifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "manifest", abstract: "Inspect the local manifest.",
    discussion: "Run 'facet manifest [--scope project|user] [--json]' to inspect declarations.",
    subcommands: [InspectManifest.self],
    defaultSubcommand: InspectManifest.self)
}

struct InspectManifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "inspect", abstract: "Inspect the local manifest and its declarations.")

  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the manifest JSON contract.") var json = false

  func run() throws {
    let store = StateStore(scope: location.scope)
    guard let document = try store.loadManifest() else {
      throw CoreError.notFound("declaration at \(store.declarationURL.path)")
    }
    if json {
      let bytes = try ManifestDump(document: document).encodedJSON()
      FileHandle.standardOutput.write(Data(bytes))
      return
    }

    let declaration = document.declaration
    Terminal.write("Manifest  \(Terminal.line(store.declarationURL.path))\n")
    Terminal.write("Sources (\(declaration.sources.count))\n")
    for source in declaration.sources {
      let fields = [
        source["name"]?.string, source.kind,
        source["url"]?.string ?? source["path"]?.string ?? source["index"]?.string,
      ]
      Terminal.write(
        "  " + fields.compactMap { $0 }.map(Terminal.line).joined(separator: "  ") + "\n")
    }
    Terminal.write("Components (\(declaration.components.count))\n")
    for (kind, components) in Dictionary(grouping: declaration.components, by: \.kind).sorted(by: {
      $0.key < $1.key
    }) {
      Terminal.write("  \(Terminal.line(kind))  \(components.count)\n")
    }
    Terminal.write("Groups  \(declaration.groups.count)\n")
    Terminal.write("Packages  \(declaration.packages.count)\n")
  }
}

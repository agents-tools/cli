import AgentsCore
import AgentsManifest
import ArgumentParser
import Foundation

struct Manifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "manifest", abstract: "Inspect or migrate the local manifest.",
    discussion: "Run 'agents manifest [--scope project|user] [--json]' to inspect declarations.",
    subcommands: [InspectManifest.self, MigrateManifest.self],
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

struct MigrateManifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "migrate", abstract: "Migrate plugin declarations in agents.yaml.")

  @OptionGroup var location: ScopeOptions
  @Flag(help: "Preview the migration without writing files.") var dryRun = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let migration = try ManifestMigration.migrate(scope: location.scope, dryRun: dryRun)
    let path = StateStore(scope: location.scope).declarationURL.path
    let report = ManifestMigrationReport(
      scope: location.scope.rawValue, dryRun: dryRun, changed: migration.changes > 0,
      changes: migration.changes, path: path)
    if json {
      try Terminal.json(report)
      return
    }
    if report.changed {
      let action = dryRun ? "Would migrate" : "Migrated"
      let noun = report.changes == 1 ? "declaration" : "declarations"
      Terminal.write(
        "\(action) \(report.changes) plugin \(noun) in \(Terminal.line(path)).\n")
    } else {
      Terminal.write("No plugin declarations need migration in \(Terminal.line(path)).\n")
    }
    if dryRun { Terminal.write("Preview only. Remove --dry-run to apply.\n") }
  }
}

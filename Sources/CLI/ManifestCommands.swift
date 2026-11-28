import AgentsCore
import AgentsManifest
import AgentsUpdates
import ArgumentParser
import Foundation

struct Manifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "manifest", abstract: "Inspect and migrate local declarations.",
    subcommands: [DumpManifest.self, MigrateManifest.self])
}

struct MigrateManifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "migrate", abstract: "Migrate a user configuration from agents 0.2.0.")

  @Flag(help: "Write the YAML declaration, version 2 ledger, and original ledger backup.")
  var apply = false

  func run() throws {
    let environment = RuntimeEnvironment()
    let paths = HumanPaths(scope: .user, environment: environment)
    let preview = try ExistingGlobalConfiguration.preview(environment: environment)
    Terminal.write(
      """
      User configuration
        Source aliases: \(preview.sourceCount)
        Locked skills: \(preview.skillCount)
        Recorded skill installations: \(preview.installationCount)
        Locked instruction sections: \(preview.instructionCount)
        Create \(paths.path(preview.declarationURL.path))
        Replace \(paths.path(preview.ledgerURL.path))
        Save the original ledger as \(paths.path(preview.originalLedgerURL.path))

      """)
    if apply {
      try ExistingGlobalConfiguration.apply(preview)
      Terminal.write("Migrated the user configuration.\n")
    } else {
      Terminal.write("Preview only. Run again with --apply to migrate.\n")
    }
  }
}

struct DumpManifest: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "dump", abstract: "Print the local manifest's JSON and source locations."
  )

  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the manifest JSON contract.") var json = false

  func validate() throws {
    if !json { throw ValidationError("manifest dump requires --json") }
  }

  func run() throws {
    let store = StateStore(scope: location.scope)
    guard let document = try store.loadManifest() else {
      throw CoreError.notFound("declaration at \(store.declarationURL.path)")
    }
    let bytes = try ManifestDump(document: document).encodedJSON()
    FileHandle.standardOutput.write(Data(bytes))
  }
}

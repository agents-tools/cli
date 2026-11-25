import AgentsUpdates
import ArgumentParser
import Foundation

struct ExportPatchCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "export-patch", abstract: "Export local edits as patches for their producers.")

  @OptionGroup var location: ScopeOptions
  @Flag(help: "Preview patches and skipped files.") var dryRun = false
  @Option(
    name: [.customShort("o"), .long], help: "Output directory. Defaults to patches in the project.")
  var out: String?
  @Flag(help: "Print the review and export result as JSON.") var json = false

  func run() throws {
    let preview = try UpdateOperations.previewProducerPatches(scope: location.scope)
    let result: ProducerPatchExport?
    if dryRun {
      result = nil
    } else {
      result = try UpdateOperations.exportProducerPatches(
        preview, to: out.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    if json {
      try Terminal.json(Report(preview: preview, export: result))
    } else {
      for patch in preview.patches {
        Terminal.write(
          "\(Terminal.line(patch.filename))  \(Terminal.line(patch.producer.source))\n")
        for path in patch.paths { Terminal.write("  \(Terminal.line(path))\n") }
      }
      for skip in preview.skipped {
        Terminal.write("Skipped \(location.paths.path(skip.path.path)): \(skip.reason.rawValue)\n")
      }
      if preview.patches.isEmpty { Terminal.write("No exportable edits.\n") }
      if let result {
        for file in result.written { Terminal.write("Wrote \(location.paths.path(file.path))\n") }
        for file in result.reused {
          Terminal.write("Already present: \(location.paths.path(file.path))\n")
        }
        for failure in result.failures {
          Terminal.write(
            "Failed \(location.paths.path(failure.file.path)): \(failure.reason.rawValue)\n")
        }
      }
    }
    if let result, !result.failures.isEmpty { throw ExitCode.failure }
  }

  private struct Report: Encodable {
    let schemaVersion = 1
    let preview: ProducerPatchPreview
    let export: ProducerPatchExport?
  }
}

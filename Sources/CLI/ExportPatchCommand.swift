import ArgumentParser
import Foundation
import KagomeUpdates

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
    let preview: Preview
    let export: Export?

    init(preview: ProducerPatchPreview, export: ProducerPatchExport?) {
      self.preview = Preview(
        patches: preview.patches.map(Patch.init),
        skipped: preview.skipped.map {
          Skip(path: $0.path.absoluteString, reason: $0.reason.rawValue)
        })
      self.export = export.map(Export.init)
    }

    struct Preview: Encodable {
      let patches: [Patch]
      let skipped: [Skip]
    }

    struct Patch: Encodable {
      let filename: String
      let producer: Producer
      let selectors: [String]
      let paths: [String]
      let content: String

      init(_ patch: ProducerPatchFile) {
        filename = patch.filename
        producer = Producer(patch.producer)
        selectors = patch.selectors
        paths = patch.paths
        content = patch.content
      }
    }

    struct Producer: Encodable {
      let source: String
      let package: String?
      let root: String
      let base: Base

      init(_ producer: ProducerPatchProducer) {
        source = producer.source
        package = producer.package
        root = producer.root
        base = Base(producer.base)
      }
    }

    enum Base: Encodable {
      case git(commit: String)
      case release(version: String, contentDigest: String)

      init(_ base: ProducerPatchBase) {
        self =
          switch base {
          case .git(let commit): .git(commit: commit)
          case .release(let version, let contentDigest):
            .release(version: version, contentDigest: contentDigest)
          }
      }
    }

    struct Skip: Encodable {
      let path: String
      let reason: String
    }

    struct Export: Encodable {
      struct Failure: Encodable {
        let file: String
        let reason: String
      }

      let directory: String?
      let written: [String]
      let reused: [String]
      let failures: [Failure]

      init(_ result: ProducerPatchExport) {
        directory = result.directory?.absoluteString
        written = result.written.map(\.absoluteString)
        reused = result.reused.map(\.absoluteString)
        failures = result.failures.map {
          Failure(file: $0.file.absoluteString, reason: $0.reason.rawValue)
        }
      }
    }
  }
}

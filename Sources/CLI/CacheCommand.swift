import AgentsCore
import ArgumentParser
import Foundation

struct CacheCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "cache", abstract: "Inspect and maintain downloaded package data.",
    subcommands: [Info.self, Clean.self, Prune.self])

  struct Info: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "info", abstract: "List cache stores and disk usage.")
    @Flag(help: "Print machine-readable inventory.") var json = false

    func run() throws {
      let inventory = try AcquisitionCache().inspect()
      let stores = AcquisitionCacheStore.allCases.map { kind in
        Store(
          name: kind.rawValue, entries: inventory.entries.filter { $0.store == kind }.count,
          bytes: inventory.bytes(in: kind))
      }
      if json {
        try Terminal.json(
          Inventory(
            root: inventory.root.path, totalBytes: inventory.totalBytes, stores: stores,
            entries: inventory.entries.map(Entry.init), issues: inventory.issues.map(Issue.init)))
      } else {
        Terminal.write("Cache: " + Terminal.line(inventory.root.path) + "\n")
        for store in stores {
          Terminal.write("\(store.name)  \(store.entries) entries  \(store.bytes) bytes\n")
        }
        Terminal.write("Total: \(inventory.totalBytes) bytes\n")
        writeIssues(inventory.issues)
      }
      if !inventory.issues.isEmpty { throw ExitCode.failure }
    }
  }

  struct Clean: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "clean", abstract: "Review or remove disposable cached data.")
    @OptionGroup var options: MaintenanceOptions
    func run() throws { try options.run(.clean) }
  }

  struct Prune: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "prune", abstract: "Review or remove unused Git revisions.")
    @Option(help: "Minimum age in days.") var days = 30
    @OptionGroup var options: MaintenanceOptions
    func validate() throws {
      if days < 0 { throw ValidationError("--days must be nonnegative") }
    }
    func run() throws { try options.run(.prune(days: days)) }
  }

  struct MaintenanceOptions: ParsableArguments {
    @Flag(
      name: [
        .long, .customLong("force"), .customLong("yes"), .customShort("f"), .customShort("y"),
      ],
      help: "Remove the selected entries. The default is a read-only preview.") var apply = false
    @Flag(help: "Print the preview or removal result as JSON.") var json = false

    func run(_ operation: AcquisitionCacheMaintenance) throws {
      let cache = AcquisitionCache()
      let preview = try cache.preview(operation)
      let name: String
      let days: Int?
      switch operation {
      case .clean: (name, days) = ("clean", nil)
      case .prune(let age): (name, days) = ("prune", age)
      }
      if apply {
        let result = try cache.apply(preview)
        if json {
          try Terminal.json(
            Removal(
              operation: name, days: days, root: preview.root.path,
              reclaimedBytes: result.reclaimedBytes, removed: result.removed.map(Entry.init),
              skipped: result.skipped.map(Entry.init), failures: result.failures.map(Issue.init)))
        } else {
          Terminal.write(
            "Removed \(result.removed.count) entries, reclaimed \(result.reclaimedBytes) bytes.\n")
          for entry in result.skipped {
            Terminal.write(
              "Skipped  " + Terminal.line(entry.store.rawValue + "/" + entry.id) + "\n")
          }
          writeIssues(result.failures)
        }
        if !result.isComplete { throw ExitCode.failure }
      } else {
        if json {
          try Terminal.json(
            Preview(
              operation: name, days: days, root: preview.root.path,
              totalBytes: preview.totalBytes, candidates: preview.candidates.map(Entry.init),
              issues: preview.issues.map(Issue.init)))
        } else {
          Terminal.write("Cache: " + Terminal.line(preview.root.path) + "\n")
          for entry in preview.candidates {
            Terminal.write(
              Terminal.line(entry.store.rawValue + "/" + entry.id) + "  \(entry.bytes) bytes\n")
          }
          Terminal.write(
            "Selected \(preview.candidates.count) entries, \(preview.totalBytes) bytes.\n")
          if !preview.candidates.isEmpty {
            Terminal.write("Run again with --apply to remove eligible entries.\n")
          }
          writeIssues(preview.issues)
        }
        if !preview.issues.isEmpty { throw ExitCode.failure }
      }
    }
  }

  private static func writeIssues(_ issues: [AcquisitionCacheIssue]) {
    for issue in issues { Terminal.notice(issue.path + ": " + issue.reason) }
  }

  private struct Entry: Encodable {
    let store: String
    let id: String
    let object: String
    let bytes: Int64
    let lastUsed: String
    let pendingDisposal: Bool
    init(_ entry: AcquisitionCacheEntry) {
      store = entry.store.rawValue
      id = entry.id
      object = entry.object
      bytes = entry.bytes
      lastUsed = entry.lastUsed.ISO8601Format()
      pendingDisposal = entry.pendingDisposal
    }
  }

  private struct Issue: Encodable {
    let path: String
    let reason: String
    init(_ issue: AcquisitionCacheIssue) {
      path = issue.path
      reason = issue.reason
    }
  }

  private struct Store: Encodable {
    let name: String
    let entries: Int
    let bytes: Int64
  }
  private struct Inventory: Encodable {
    let schemaVersion = 1
    let root: String
    let totalBytes: Int64
    let stores: [Store]
    let entries: [Entry]
    let issues: [Issue]
  }

  private struct Preview: Encodable {
    let schemaVersion = 1
    let operation: String
    let days: Int?
    let root: String
    let totalBytes: Int64
    let candidates: [Entry]
    let issues: [Issue]
  }

  private struct Removal: Encodable {
    let schemaVersion = 1
    let operation: String
    let days: Int?
    let root: String
    let reclaimedBytes: Int64
    let removed: [Entry]
    let skipped: [Entry]
    let failures: [Issue]
  }
}

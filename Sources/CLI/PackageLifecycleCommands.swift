import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

struct LifecycleCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "lifecycle", abstract: "Review and manage package lifecycle actions.",
    subcommands: [
      ListLifecycle.self, ValidateLifecycle.self, InitLifecycle.self, TestLifecycle.self,
      TrustLifecycle.self, UntrustLifecycle.self, TrustedLifecycleRoots.self,
    ])
}

struct ListLifecycle: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List actions and their eligibility without running them.")
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let report = LifecycleInspectionReport(
      scope: location.scope, inspection: LifecycleOperations.list(scope: location.scope))
    if json {
      try Terminal.json(report)
    } else {
      LifecycleOutput.inspection(report, paths: location.paths)
    }
    if !report.ok { throw ExitCode.failure }
  }
}

struct ValidateLifecycle: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "validate", abstract: "Validate lifecycle declarations without running actions.")
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let report = LifecycleInspectionReport(
      scope: location.scope, diagnostics: LifecycleOperations.validate(scope: location.scope))
    if json {
      try Terminal.json(report)
    } else if report.ok {
      Terminal.write("Lifecycle declarations are valid.\n")
    } else {
      LifecycleOutput.inspection(report, paths: location.paths)
    }
    if !report.ok { throw ExitCode.failure }
  }
}

struct TestLifecycle: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "test", abstract: "Simulate an event or explicitly execute its eligible actions.")
  @Argument(help: "Lifecycle event. Default: post-install.", transform: parseLifecycleEvent)
  var event: LifecycleEvent = .postInstall
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Execute the eligible actions shown by the simulation.") var execute = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() async throws {
    let review = LifecycleOperations.simulate(event, scope: location.scope)
    let preview = LifecycleInspectionReport(
      scope: location.scope, inspection: review.inspection, event: event)
    if !execute {
      if json {
        try Terminal.json(preview)
      } else {
        LifecycleOutput.inspection(preview, paths: location.paths)
        Terminal.write("Simulation only. Use --execute to run eligible actions.\n")
      }
      if !preview.ok { throw ExitCode.failure }
      return
    }

    if json {
      LifecycleOutput.inspection(preview, paths: location.paths, write: Terminal.notice)
    } else {
      LifecycleOutput.inspection(preview, paths: location.paths)
    }
    let (submission, interrupted) = await withLifecycleCancellation {
      await LifecycleOperations.executeTest(review)
    }
    let results = try completedLifecycleSubmission(submission)
    let report = LifecycleInspectionReport(
      scope: location.scope, inspection: review.inspection, event: event, results: results,
      interrupted: interrupted)
    if json {
      try Terminal.json(report)
    } else {
      LifecycleOutput.results(report.results ?? [], paths: location.paths)
      if interrupted { Terminal.write("Lifecycle test interrupted.\n") }
    }
    if !report.ok { throw ExitCode.failure }
  }
}

private func parseLifecycleEvent(_ value: String) throws -> LifecycleEvent {
  guard let event = LifecycleEvent(rawValue: value) else {
    throw ValidationError(
      "Choose a lifecycle event: "
        + LifecycleEvent.allCases.map(\.rawValue)
        .joined(separator: ", "))
  }
  return event
}

struct InitLifecycle: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "init", abstract: "Review or add starter events to an existing declaration.")
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Save the reviewed starter declaration.") var apply = false
  @Flag(help: "Replace an existing lifecycle declaration with starter events.") var force = false
  @Option(help: "Require the proposed document digest from an earlier scaffold preview.")
  var reviewedDigest: String?
  @Option(help: "Require the original document digest from the same preview.")
  var reviewedOriginalDigest: String?
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    if reviewedDigest != nil && !apply {
      throw ValidationError("--reviewed-digest requires --apply")
    }
    if reviewedOriginalDigest != nil && reviewedDigest == nil {
      throw ValidationError("--reviewed-original-digest requires --reviewed-digest")
    }
    if force && reviewedDigest != nil && reviewedOriginalDigest == nil {
      throw ValidationError("A reviewed replacement requires --reviewed-original-digest")
    }
  }

  func run() async throws {
    let review = try LifecycleOperations.previewScaffold(scope: location.scope, force: force)
    let change = review.documentChange
    var report = LifecycleScaffoldReport(
      scope: location.scope.rawValue, path: review.destination.path, digest: change.digest,
      originalDigest: change.originalDigest,
      declaration: review.declaration.map(LifecycleDeclarationJSON.init))
    if json && !apply {
      try Terminal.json(report)
      return
    }
    func write(_ line: String) {
      if json { Terminal.notice(line) } else { LifecycleOutput.writeLine(line) }
    }
    let verb =
      force ? "Replace lifecycle with starter events in" : "Add lifecycle starter events in"
    write("\(verb) \(location.paths.path(report.path))")
    try report.declaration?.display(write: write)
    write("Original digest  \(report.originalDigest)")
    write("Digest  \(report.digest)")
    guard apply else {
      write("Preview only. Run again with --apply to save the starter events.")
      return
    }
    if let reviewedDigest {
      guard reviewedDigest == report.digest,
        reviewedOriginalDigest == nil || reviewedOriginalDigest == report.originalDigest
      else {
        throw CoreError.invalidState(
          "The document differs from the reviewed scaffold. Review it again.")
      }
    }
    _ = try completedLifecycleSubmission(await LifecycleOperations.save(review)).get()
    report.saved = true
    if json {
      try Terminal.json(report)
    } else {
      Terminal.write("Saved lifecycle scaffold.\n")
    }
  }
}

struct TrustLifecycle: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "trust", abstract: "Review or grant trust to the current project declaration.")
  @Flag(help: "Grant trust to the reviewed project actions.") var apply = false
  @Option(help: "Require the project lifecycle digest from an earlier review.")
  var reviewedDigest: String?
  @Option(help: "Require the physical root ID from the same review.") var reviewedRoot: String?
  @Option(help: "Require the receipt revision from the same review.") var reviewedRevision: UInt64?
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    let any = reviewedDigest != nil || reviewedRoot != nil || reviewedRevision != nil
    if any && (!apply || reviewedDigest == nil || reviewedRoot == nil || reviewedRevision == nil) {
      throw ValidationError(
        "Supply --apply, --reviewed-digest, --reviewed-root and --reviewed-revision together")
    }
  }

  func run() async throws {
    let review = try LifecycleOperations.reviewEnable()
    let enablement = review.enablement
    let rootID = try rootIdentifier(enablement.project)
    var report = LifecycleTrustReviewReport(
      path: enablement.project.canonicalPath, rootID: rootID, digest: enablement.digest,
      revision: enablement.expectedRevision, notice: enablement.shellAccessNotice,
      declaration: LifecycleDeclarationJSON(enablement.declaration))
    if json && !apply {
      try Terminal.json(report)
      return
    }
    func write(_ line: String) {
      if json { Terminal.notice(line) } else { LifecycleOutput.writeLine(line) }
    }
    write("Review project lifecycle actions in \(Terminal.line(report.path))")
    try report.declaration.display(write: write)
    write(report.notice)
    write("Digest  \(report.digest)")
    write("Root ID  \(report.rootID)")
    write("Receipt revision  \(report.revision)")
    guard apply else {
      write("Preview only. Run again with --apply to grant trust.")
      return
    }
    if let reviewedDigest {
      guard reviewedDigest == report.digest, reviewedRoot == rootID,
        reviewedRevision == report.revision
      else {
        throw CoreError.invalidState(
          "The project lifecycle, physical root or trust receipt changed. Review it again.")
      }
    } else {
      guard !json, isatty(STDIN_FILENO) == 1, isatty(STDOUT_FILENO) == 1 else {
        throw ValidationError(
          "Noninteractive trust requires --reviewed-digest, --reviewed-root and --reviewed-revision"
        )
      }
      Terminal.write("Trust these project actions? [y/N] ")
      guard let answer = readLine()?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
        ["y", "yes"].contains(answer)
      else {
        Terminal.write("Trust grant cancelled.\n")
        return
      }
    }

    let receipt = try completedLifecycleSubmission(await LifecycleOperations.enable(review)).get()
    report.applied = true
    report.revision = receipt.revision
    if json {
      try Terminal.json(report)
    } else {
      Terminal.write("Trusted project lifecycle actions.\n")
    }
  }
}

struct TrustedLifecycleRoots: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "trusted", abstract: "List stored trust grants, including absent project roots.")
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let roots = try LifecycleOperations.storedTrust().filter { $0.digest != nil }
      .map(LifecycleRootItem.init)
    if json {
      try Terminal.json(LifecycleRootsReport(roots: roots))
    } else if roots.isEmpty {
      Terminal.write("No trusted lifecycle roots.\n")
    } else {
      for root in roots { Terminal.write(root.summary + "\n") }
    }
  }
}

struct UntrustLifecycle: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "untrust", abstract: "Revoke a stored trust grant by path or physical root ID.")
  @Argument(help: "Stored project path. Defaults to the current directory.") var path: String?
  @Option(help: "Exact ID from lifecycle trusted, including a deleted or replaced root.")
  var rootID: String?
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    if rootID != nil && path != nil { throw ValidationError("Choose a path or --root-id") }
  }

  func run() throws {
    let environment = RuntimeEnvironment()
    let stored = try LifecycleOperations.storedTrust(environment: environment)
      .filter { $0.digest != nil }
    let url =
      path.map { URL(fileURLWithPath: $0, relativeTo: environment.projectDirectory) }
      ?? environment.projectDirectory
    let canonicalPath = url.standardizedFileURL.resolvingSymlinksInPath().path
    let matches = try stored.filter { record in
      if let rootID { return try rootIdentifier(record.project) == rootID }
      return record.project.canonicalPath.utf8.elementsEqual(canonicalPath.utf8)
    }
    guard matches.count == 1, let selected = matches.first else {
      if matches.isEmpty { throw CoreError.notFound("lifecycle trust grant") }
      throw ValidationError("Multiple grants match this path. Choose an ID from lifecycle trusted.")
    }
    let root = try LifecycleRootItem(selected)
    let message = "Revoking lifecycle trust for " + root.summary
    if json { Terminal.notice(message) } else { Terminal.write(message + "\n") }
    let receipt = try LifecycleOperations.revoke(selected.project, environment: environment)
    if json {
      try Terminal.json(
        LifecycleRootsReport(
          kind: "lifecycle-untrust",
          roots: [
            LifecycleRootItem(receipt)
          ]))
    } else {
      Terminal.write("Revoked project lifecycle trust.\n")
    }
  }
}

private struct LifecycleScaffoldReport: Encodable {
  let schemaVersion = 1
  let kind = "lifecycle-init"
  let scope: String
  let path: String
  let digest: String
  let originalDigest: String
  let declaration: LifecycleDeclarationJSON?
  var saved = false
}

private struct LifecycleTrustReviewReport: Encodable {
  let schemaVersion = 1
  let kind = "lifecycle-trust"
  let path: String
  let rootID: String
  let digest: String
  var revision: UInt64
  let notice: String
  let declaration: LifecycleDeclarationJSON
  var applied = false
}

private struct LifecycleRootsReport: Encodable {
  let schemaVersion = 1
  var kind = "lifecycle-trusted"
  let roots: [LifecycleRootItem]
}

private struct LifecycleRootItem: Encodable {
  let path: String
  let rootID: String
  let revision: UInt64
  let digest: String?
  let pathExists: Bool

  init(_ record: LifecycleTrustRecord) throws {
    path = record.project.canonicalPath
    rootID = try rootIdentifier(record.project)
    revision = record.revision
    digest = record.digest
    pathExists = FileManager.default.fileExists(atPath: path)
  }

  var summary: String {
    "\(Terminal.line(path))\(pathExists ? "" : " (path absent)") · \(rootID)"
  }
}

private func rootIdentifier(_ project: LifecycleProjectIdentity) throws -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  return try encoder.encode(project).base64EncodedString()
}

/// The authored lifecycle subtree contains native declaration values.
private struct LifecycleDeclarationJSON: Encodable {
  let value: DeclarationValue

  init(_ value: DeclarationValue) { self.value = value }

  func encode(to encoder: any Encoder) throws {
    var output = encoder.singleValueContainer()
    switch value {
    case .string(let text): try output.encode(text)
    case .integer(let number): try output.encode(number)
    case .boolean(let flag): try output.encode(flag)
    case .null: try output.encodeNil()
    case .array(let items): try output.encode(items.map(Self.init))
    case .dictionary(let fields): try output.encode(fields.mapValues(Self.init))
    case .record, .requirement:
      throw CoreError.invalidState("The lifecycle declaration contains a non-native value.")
    }
  }

  func display(write: (String) -> Void) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    let text = String(decoding: try encoder.encode(self), as: UTF8.self)
    for line in Terminal.splitLines(text) {
      let escaped = line.unicodeScalars.map { scalar in
        scalar.properties.generalCategory == .format
          ? "\\u{\(String(scalar.value, radix: 16))}" : String(scalar)
      }.joined()
      write(Terminal.line(escaped))
    }
  }
}

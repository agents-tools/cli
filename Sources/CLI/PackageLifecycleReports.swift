import AgentsCore
import AgentsUpdates
import Foundation

struct LifecycleDiagnosticItem: Encodable {
  let authority: String
  let path: String
  let event: String?
  let index: Int?
  let field: String?
  let message: String

  init(_ diagnostic: LifecycleDiagnostic) {
    authority = diagnostic.source.authority.rawValue
    path = diagnostic.source.file.path
    event = diagnostic.event
    index = diagnostic.index
    field = diagnostic.field
    message = diagnostic.message
  }

  func summary(paths: HumanPaths) -> String {
    let location = [
      paths.path(path), event, index.map { "[\($0)]" }, field,
    ].compactMap { $0 }.joined(separator: " ")
    return "Lifecycle \(authority) \(location) · \(message)"
  }
}

struct LifecycleActionItem: Encodable {
  let authority: String
  let path: String
  let event: String
  let index: Int
  let kind: String
  let target: String
  let timeoutSeconds: Int
  let withholding: String?

  init(_ action: LifecycleActionSummary) {
    authority = action.source.authority.rawValue
    path = action.source.file.path
    event = action.event.rawValue
    index = action.index
    kind = action.kind.rawValue
    target = action.target
    timeoutSeconds = action.timeoutSeconds
    withholding = action.withheld?.rawValue
  }

  func label(paths: HumanPaths) -> String {
    "\(event)[\(index)] · \(authority) \(paths.path(path)) · \(kind) \(target)"
  }
}

struct LifecycleResultItem: Encodable {
  let action: LifecycleActionItem
  let status: String
  let dispatched: Bool
  let withholding: String?
  let exitStatus: Int32?
  let signal: Int32?
  let httpStatus: Int?
  let stdoutBytes: Int
  let stderrBytes: Int
  let processGroupCleanedUp: Bool?
  let diagnostics: [LifecycleDiagnosticItem]

  init(_ result: LifecycleActionResult) {
    action = LifecycleActionItem(result.action)
    status = result.disposition.rawValue
    dispatched = result.dispatched
    withholding = result.withholding?.rawValue
    exitStatus = result.exitStatus
    signal = result.signal
    httpStatus = result.httpStatus
    stdoutBytes = result.stdoutBytes
    stderrBytes = result.stderrBytes
    processGroupCleanedUp = result.processGroupCleanedUp
    diagnostics = result.diagnostics.map(LifecycleDiagnosticItem.init)
  }

  func summary(paths: HumanPaths) -> String {
    let details = [
      withholding,
      exitStatus.map { "exit \($0)" },
      signal.map { "signal \($0)" },
      httpStatus.map { "HTTP \($0)" },
      processGroupCleanedUp == false ? "process group cleanup incomplete" : nil,
    ].compactMap { $0 }
    let suffix = details.isEmpty ? "" : " (" + details.joined(separator: ", ") + ")"
    return "Lifecycle \(action.label(paths: paths)) · \(status)\(suffix)"
  }
}

struct LifecycleInspectionReport: Encodable {
  let schemaVersion = 1
  let kind: String
  let scope: String
  let ok: Bool
  var event: String?
  var project: String?
  var projectTrusted: Bool?
  var allStartsWithheld: String?
  var actions: [LifecycleActionItem]?
  let diagnostics: [LifecycleDiagnosticItem]
  var results: [LifecycleResultItem]?
  var interrupted: Bool?

  init(scope: InstallScope, diagnostics: [LifecycleDiagnostic]) {
    kind = "lifecycle-validation"
    self.scope = scope.rawValue
    self.diagnostics = diagnostics.map(LifecycleDiagnosticItem.init)
    ok = diagnostics.isEmpty
  }

  init(
    scope: InstallScope, inspection: LifecycleInspection, event: LifecycleEvent? = nil,
    results: [LifecycleActionResult]? = nil, interrupted: Bool = false
  ) {
    kind = event == nil ? "lifecycle-list" : "lifecycle-test"
    self.scope = scope.rawValue
    self.event = event?.rawValue
    project = inspection.project?.canonicalPath
    projectTrusted = inspection.project.map { _ in inspection.projectTrusted }
    allStartsWithheld = inspection.allStartsWithheld?.rawValue
    actions = inspection.actions.map(LifecycleActionItem.init)
    diagnostics = inspection.diagnostics.map(LifecycleDiagnosticItem.init)
    self.results = results?.map(LifecycleResultItem.init)
    self.interrupted = interrupted ? true : nil
    ok = diagnostics.isEmpty && !interrupted && (results?.allSatisfy(\.testSucceeded) ?? true)
  }
}

extension LifecycleActionResult {
  fileprivate var testSucceeded: Bool {
    switch disposition {
    case .commandSucceeded: processGroupCleanedUp != false
    case .httpSucceeded: true
    default: false
    }
  }
}

struct PackageLifecycleReport: Encodable {
  let disposition: String
  let interrupted: Bool?
  let recoveryPending: Bool?
  let pre: [LifecycleResultItem]
  let post: [LifecycleResultItem]
  let diagnostics: [LifecycleDiagnosticItem]

  init?(
    _ result: LifecycleInvocationResult<some Sendable>, diagnostics: [LifecycleDiagnostic],
    interrupted: Bool
  ) {
    let pending = result.package.recovery.pending || result.package.disposition == .recoveryRequired
    guard
      !result.pre.isEmpty || !result.post.isEmpty || !diagnostics.isEmpty || interrupted || pending
    else { return nil }
    disposition = result.package.disposition.rawValue
    self.interrupted = interrupted ? true : nil
    recoveryPending = pending ? true : nil
    pre = result.pre.map(LifecycleResultItem.init)
    post = result.post.map(LifecycleResultItem.init)
    self.diagnostics = diagnostics.map(LifecycleDiagnosticItem.init)
  }
}

enum LifecycleOutput {
  static func writeLine(_ text: String) { Terminal.write(Terminal.line(text) + "\n") }

  static func inspection(
    _ report: LifecycleInspectionReport, paths: HumanPaths,
    write: (String) -> Void = LifecycleOutput.writeLine, showEmpty: Bool = true
  ) {
    for diagnostic in report.diagnostics { write(diagnostic.summary(paths: paths)) }
    if let withholding = report.allStartsWithheld {
      write("Lifecycle starts withheld (\(withholding)).")
    }
    guard let actions = report.actions else { return }
    for action in actions {
      let status = action.withholding.map { "withheld (\($0))" } ?? "eligible"
      write("Lifecycle \(action.label(paths: paths)) · \(status) · \(action.timeoutSeconds)s")
    }
    if showEmpty && actions.isEmpty { write("No lifecycle actions found.") }
  }

  static func results(
    _ results: [LifecycleResultItem], paths: HumanPaths,
    write: (String) -> Void = LifecycleOutput.writeLine
  ) {
    for result in results {
      write(result.summary(paths: paths))
      for diagnostic in result.diagnostics { write(diagnostic.summary(paths: paths)) }
    }
  }
}

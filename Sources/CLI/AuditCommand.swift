import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct AuditCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "audit", abstract: "Inspect local agent prompts for content integrity.",
    discussion: """
      Scan the selected scope, or use --file to inspect one file in that scope.
      Use --file with --strip to preview deletions. Add --apply to write them.
      """)

  enum Format: String, CaseIterable, ExpressibleByArgument {
    case markdown, json, sarif

    var reportFormat: ContentAuditReportFormat {
      switch self {
      case .markdown: .markdown
      case .json: .json
      case .sarif: .sarif
      }
    }
  }

  @OptionGroup var location: ScopeOptions
  @Option(help: "Inspect this file within the selected scope.") var file: String?
  @Option(
    help: "Limit scope discovery to this client. Repeat for multiple clients.",
    transform: AgentID.parse)
  var agent: [AgentID] = []
  @Flag(help: "Fail on critical findings. Advisory findings pass.") var ci = false
  @Option(help: "Scan report format. Default: markdown.") var format: Format?
  @Flag(help: "Preview deletions from one regular text prompt.") var strip = false
  @Flag(help: "Write the deletions from this invocation's strip preview.") var apply = false

  func validate() throws {
    if file != nil && !agent.isEmpty {
      throw ValidationError("--agent filters scope discovery and cannot be used with --file")
    }
    if apply && !strip {
      throw ValidationError("--apply requires --strip")
    }
    if strip && (file == nil || ci || format != nil) {
      throw ValidationError("--strip requires --file and cannot be used with --ci or --format")
    }
  }

  func run() throws {
    let environment = RuntimeEnvironment()
    let report: ContentAuditReport
    if let file {
      let url = URL(fileURLWithPath: file, relativeTo: environment.projectDirectory).absoluteURL
      if strip {
        try runStrip(file: url, environment: environment)
        return
      }
      report = ContentAuditOperations.scan(
        file: url, scope: location.scope, environment: environment)
    } else {
      let agents = Set(agent.isEmpty ? AgentID.allCases : agent)
      report = ContentAuditOperations.scan(
        scope: location.scope, agents: agents, environment: environment)
    }
    var data = try report.export((format ?? .markdown).reportFormat)
    if data.last != 0x0a { data.append(0x0a) }
    try FileHandle.standardOutput.write(contentsOf: data)
    let status = ci ? report.ciExitCode : report.scanExitCode
    if status != 0 { throw ExitCode(status) }
  }

  private func runStrip(file: URL, environment: RuntimeEnvironment) throws {
    let preview: ContentAuditStripPreview
    do {
      preview = try ContentAuditOperations.previewStrip(
        file: file, scope: location.scope, environment: environment)
    } catch ContentAuditStripError.outsideScope {
      Terminal.error(
        ContentAuditReason.outsideScope.message, remedy: "Choose a file within the selected scope")
      throw ExitCode.failure
    } catch ContentAuditStripError.unsupportedFile {
      Terminal.error(
        "This file cannot be stripped", remedy: "Choose a regular UTF-8 Markdown or text prompt")
      throw ExitCode.failure
    }

    guard !preview.edits.isEmpty else {
      Terminal.write("No characters to remove.\n")
      return
    }
    Terminal.write("Proposed deletions in \(location.paths.path(preview.file.path))\n")
    for edit in preview.edits {
      let codePoint = String(format: "U+%04X", edit.codePoint)
      Terminal.write(
        "  \(edit.line):\(edit.column) \(codePoint) (\(edit.severity.rawValue)) \(edit.reason.message)\n"
      )
    }
    if apply {
      try ContentAuditOperations.applyStrip(preview)
      Terminal.write("Applied \(preview.edits.count) deletions.\n")
    } else {
      Terminal.write("Run again with --apply to write the deletions.\n")
    }
  }
}

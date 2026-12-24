import AgentsCore
import AgentsUpdates
import ArgumentParser

struct PluginsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "plugin",
    abstract: "Inspect, declare, remove, and synchronize plugins in host mode.",
    subcommands: [
      ListHostPlugins.self, AddHostPlugin.self, RemoveHostPlugin.self, SyncHostPlugins.self,
    ])
}

struct ListHostPlugins: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "Inspect declared and observed host plugins.")

  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: PluginAgentOptions
  @Flag(help: "Ignore project overlays and conditional profiles.") var pure = false
  @Flag(help: "Show only plugins declared in the selected scope.") var declaredOnly = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let plugins = try ScopeAuditOperations.inspectHostPlugins(
      scope: scope, agents: agents.recipients, environment: runtime,
      includeUnmanaged: !declaredOnly, pure: pure
    )
    let report = HostPluginListReport(scope: scope, plugins: plugins)
    if json {
      try Terminal.json(report)
    } else if report.plugins.isEmpty {
      Terminal.write("No host plugins found.\n")
    } else {
      let paths = HumanPaths(scope: scope, environment: runtime)
      for plugin in report.plugins {
        var state = [plugin.humanDrift]
        if let installed = plugin.installed {
          state.append(installed ? "installed" : "not installed")
        }
        if let enabled = plugin.effectiveEnabled {
          state.append(enabled ? "enabled" : "disabled")
        }
        if let desired = plugin.desiredEnabled, desired != plugin.effectiveEnabled {
          state.append(desired ? "wanted enabled" : "wanted disabled")
        }
        Terminal.write("\(plugin.label): \(state.joined(separator: ", "))\n")
        for path in plugin.locations {
          Terminal.write("  \(paths.path(path))\n")
        }
        if let diagnostic = plugin.diagnostic {
          Terminal.write("  \(Terminal.line(diagnostic))\n")
        }
      }
    }
  }
}

struct PluginAgentOptions: ParsableArguments {
  @Option(
    help:
      "Filter by host (codex, claude-code, cursor, gemini-cli, antigravity). Repeat for several.",
    transform: parseHostPluginAgent)
  var agent: [AgentID] = []

  var recipients: [AgentID]? { agent.isEmpty ? nil : agent }
}

private func parseHostPluginAgent(_ value: String) throws -> AgentID {
  guard let agent = AgentID(rawValue: value),
    [.codex, .claudeCode, .cursor, .geminiCLI, .antigravity].contains(agent)
  else {
    throw ValidationError(
      "Invalid host plugin agent '\(value)'; choose codex, claude-code, cursor, gemini-cli, or antigravity"
    )
  }
  return agent
}

private func parseClaudeScope(_ value: String) throws -> ClaudePluginScope {
  guard let scope = ClaudePluginScope(rawValue: value) else {
    throw ValidationError(
      "Invalid Claude Code plugin scope '\(value)'; choose user, project, or local")
  }
  return scope
}

struct AddHostPlugin: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "add", abstract: "Declare a host plugin and synchronize it.")

  @Argument(
    help:
      "Marketplace plugin ID (for example, github@curated or gmail@antigravity-plugins-official). Omit when using --source and --path."
  )
  var pluginId: String?
  @Option(help: "Declared source alias in agents.yaml, or '.' for the current scope root.")
  var source: String?
  @Option(help: "Bundle path relative to the source discovery root.") var path: String?
  @Option(
    help:
      "Target host: codex, claude-code, cursor, gemini-cli, or antigravity. Repeat for multi-host bundles.",
    transform: parseHostPluginAgent)
  var agent: [AgentID] = []
  @Option(
    help:
      "Declaration name in agents.yaml. Defaults to the plugin ID prefix before '@' or the bundle directory name. For Cursor project Git bundles, this name is also the Cursor plugin ID."
  )
  var name: String?
  @Option(help: "Marketplace location for Codex or Claude Code marketplace plugins.")
  var marketplace: String?
  @Option(help: "Claude Code plugin scope: user, project, or local.", transform: parseClaudeScope)
  var claudeScope: ClaudePluginScope?
  @Flag(help: "Declare the plugin disabled (enabled: false).") var disabled = false
  @OptionGroup var location: DeclarationOptions
  @Flag(help: "Write the declaration without running host synchronization.") var noSync = false
  @Flag(
    help: "Preview declaration and host changes without writing files or running host commands.")
  var dryRun = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  private func pluginSelector() throws -> HostPluginSelector {
    switch (pluginId, source, path) {
    case (let id?, nil, nil):
      return .marketplace(pluginId: id, marketplace: marketplace)
    case (nil, let source?, let path?):
      return .bundle(source: source, path: path)
    default:
      throw ValidationError("Specify a marketplace plugin ID or use --source and --path together")
    }
  }

  func validate() throws {
    let selector = try pluginSelector()
    guard !agent.isEmpty else { throw ValidationError("Specify at least one --agent") }
    guard Set(agent).count == agent.count else {
      throw ValidationError("Specify each --agent only once")
    }
    switch selector {
    case .bundle:
      guard marketplace == nil else {
        throw ValidationError("--marketplace requires a marketplace plugin ID")
      }
    case .marketplace:
      guard agent.count == 1 else {
        throw ValidationError("A marketplace plugin ID requires exactly one --agent")
      }
      guard marketplace == nil || agent == [.codex] || agent == [.claudeCode] else {
        throw ValidationError("--marketplace requires --agent codex or --agent claude-code")
      }
    }
    if let claudeScope {
      guard agent.contains(.claudeCode) else {
        throw ValidationError("--claude-scope requires --agent claude-code")
      }
      if location.local && claudeScope == .project {
        throw ValidationError("--local requires --claude-scope local or omitting --claude-scope")
      }
      guard location.scope == .user ? claudeScope == .user : claudeScope != .user else {
        throw ValidationError(
          "--scope user requires --claude-scope user; --scope project allows project or local")
      }
    }
  }

  func run() async throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let result = try await HostPluginExecutor.add(
      .init(
        selector: try pluginSelector(), agents: agent, name: name, enabled: !disabled,
        claudeScope: claudeScope,
        sync: !noSync, apply: !dryRun),
      scope: scope, environment: runtime, localOverlay: location.local)
    let report = HostPluginAddReport(scope: scope, result: result)
    if json {
      try Terminal.json(report)
    } else {
      HostPluginFormatting(paths: HumanPaths(scope: scope, environment: runtime)).printAdd(report)
    }
    if !report.ok { throw ExitCode.failure }
  }
}

struct RemoveHostPlugin: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Remove a host plugin declaration with optional host cleanup.",
    discussion: """
      By default, remove only unmanages the declaration and leaves host plugins unchanged.
      --uninstall passes --keep-data to Claude Code to preserve the plugin data directory.
      Claude Code may still clear stored plugin options and secrets when uninstalling the last installation across scopes.
      """)

  @Argument(
    help:
      "Declared plugin name (in the first column of 'agents plugin list', after the host) or marketplace pluginId."
  )
  var target: String
  @Option(
    help:
      "Limit removal to codex, claude-code, cursor, gemini-cli, or antigravity. Repeat for several.",
    transform: parseHostPluginAgent)
  var agent: [AgentID] = []
  @Flag(help: "Disable the managed plugin in the host before removing its declaration.")
  var disable = false
  @Flag(
    help: "Uninstall or clean up the managed plugin in the host before removing its declaration.")
  var uninstall = false
  @OptionGroup var location: DeclarationOptions
  @Flag(
    help: "Preview declaration and host changes without writing files or running host commands.")
  var dryRun = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    guard !(disable && uninstall) else {
      throw ValidationError("Choose either --disable or --uninstall")
    }
    guard Set(agent).count == agent.count else {
      throw ValidationError("Specify each --agent only once")
    }
  }

  func run() async throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let cleanup: HostPluginRemoveCleanup = disable ? .disable : uninstall ? .uninstall : .unmanage
    let result = try await HostPluginExecutor.remove(
      .init(target: target, agents: agent.isEmpty ? nil : agent, cleanup: cleanup, apply: !dryRun),
      scope: scope, environment: runtime, localOverlay: location.local)
    let report = HostPluginRemoveReport(scope: scope, result: result)
    if json {
      try Terminal.json(report)
    } else {
      HostPluginFormatting(paths: HumanPaths(scope: scope, environment: runtime)).printRemove(
        report)
    }
    if !report.ok { throw ExitCode.failure }
  }
}

struct SyncHostPlugins: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "sync", abstract: "Preview or apply declared host plugin changes.")

  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: PluginAgentOptions
  @Flag(help: "Ignore project overlays and conditional profiles.") var pure = false
  @Flag(help: "Use local or cached content and skip remote host commands.") var offline = false
  @Flag(help: "Synchronize host plugins and verify the resulting state.") var apply = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() async throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let results = try await HostPluginExecutor.sync(
      scope: scope, agents: agents.recipients, apply: apply, offline: offline, pure: pure,
      environment: runtime)
    let report = HostPluginSyncReport(scope: scope, applied: apply, results: results)
    if json {
      try Terminal.json(report)
    } else {
      HostPluginFormatting(paths: HumanPaths(scope: scope, environment: runtime)).printSync(report)
    }
    if !report.ok { throw ExitCode.failure }
  }
}

struct HostPluginFormatting {
  let paths: HumanPaths

  func printAdd(_ report: HostPluginAddReport) {
    let manifest = report.editedPath.map(Terminal.line) ?? "agents.yaml"
    let name = Terminal.line(report.declaration.name)
    let scopeOption = report.scope == "user" ? " --scope user" : ""
    let sync = "agents plugin sync --apply\(scopeOption)"
    if !report.applied {
      let action = report.declarationAction == "added" ? "Would declare" : "Already declared"
      Terminal.write("\(action) '\(name)' in \(manifest).\n")
    } else if !report.ok {
      let undo = removeCommand(
        for: report.declaration.name,
        scopeOption: report.editedPath == nil ? scopeOption : " --local")
      Terminal.write(
        "Declared '\(name)' in \(manifest); host synchronization failed. Retry with '\(sync)' or undo with \(undo).\n"
      )
    } else if !report.synced {
      Terminal.write(
        "Declared '\(name)' in \(manifest). Run '\(sync)' to synchronize host state.\n")
    } else {
      let action = report.declarationAction == "added" ? "Declared" : "Already declared"
      Terminal.write("\(action) '\(name)' in \(manifest).\n")
    }
    printResults(report.results, applied: report.applied)
    if let diagnostic = report.diagnostic { Terminal.write("\(Terminal.line(diagnostic))\n") }
    if !report.applied { Terminal.write("Preview only. Remove --dry-run to apply.\n") }
  }

  private func removeCommand(for name: String, scopeOption: String) -> String {
    if !name.hasPrefix("-"), name.wholeMatch(of: /[a-zA-Z0-9._\/-]+/) != nil {
      return "'agents plugin remove \(name)\(scopeOption)'"
    }
    let quoted = Terminal.line(name.replacingOccurrences(of: "'", with: "'\\''"))
    return "agents plugin remove\(scopeOption) -- '\(quoted)'"
  }

  func printRemove(_ report: HostPluginRemoveReport) {
    let manifest = report.editedPath.map(Terminal.line) ?? "agents.yaml"
    let name = Terminal.line(report.declaration.name)
    let agents = report.removedAgents.joined(separator: ", ")
    printResults(report.results, applied: report.applied)
    if let diagnostic = report.diagnostic { Terminal.write("\(Terminal.line(diagnostic))\n") }
    guard report.ok else {
      if report.applied {
        Terminal.write(
          "\(manifest) was not changed. Rerun the same 'agents plugin remove' command to retry.\n")
      } else {
        Terminal.write("Preview only. Host cleanup cannot proceed.\n")
      }
      return
    }
    if !report.applied {
      if report.remainingDeclaration == nil {
        Terminal.write("Would remove declaration '\(name)' from \(manifest).\n")
      } else {
        Terminal.write("Would remove \(agents) from declaration '\(name)' in \(manifest).\n")
      }
      Terminal.write("Preview only. Remove --dry-run to apply.\n")
      return
    }
    let action =
      report.remainingDeclaration == nil
      ? "Removed declaration '\(name)' from \(manifest)"
      : "Removed \(agents) from declaration '\(name)' in \(manifest)"
    if report.cleanup == "unmanage" {
      Terminal.write(
        "\(action); host plugin unchanged. Pass --disable or --uninstall when removing to also update host state.\n"
      )
    } else {
      Terminal.write("\(action).\n")
    }
  }

  func printSync(_ report: HostPluginSyncReport) {
    if report.results.isEmpty {
      Terminal.write("No host plugins declared.\n")
      return
    }
    if printResults(report.results, applied: report.applied) {
      Terminal.write("Preview only. Run again with --apply to synchronize host plugins.\n")
    }
  }

  @discardableResult
  func printResults(_ results: [HostPluginSyncReport.Result], applied: Bool) -> Bool {
    var hasChanges = false
    for result in results {
      let status = result.status
      let summary = result.outcome.map { "\($0) (\(status.humanDrift))" } ?? status.humanDrift
      Terminal.write("\(status.label): \(summary)\n")
      if let diagnostic = result.diagnostic ?? status.diagnostic {
        Terminal.write("  \(Terminal.line(diagnostic))\n")
      }
      guard !applied else { continue }
      for command in result.preview.commands {
        let arguments = command.map { argument in
          argument.isEmpty || argument.contains(where: \.isWhitespace)
            ? argument.debugDescription : Terminal.line(argument)
        }.joined(separator: " ")
        Terminal.write("  Command \(arguments)\n")
      }
      for change in result.preview.configurationChanges {
        let key = Terminal.line(change.key.joined(separator: "."))
        let file = paths.path(change.file)
        Terminal.write("  \(file) \(key) \(change.summary(paths: paths))\n")
      }
      for change in result.preview.fileChanges {
        switch change.action {
        case .copy:
          if let source = change.source {
            Terminal.write("  Copy \(paths.path(source)) → \(paths.path(change.destination))\n")
          }
        case .remove:
          Terminal.write("  Remove \(paths.path(change.destination))\n")
        }
      }
      hasChanges =
        hasChanges || !result.preview.commands.isEmpty
        || !result.preview.configurationChanges.isEmpty || !result.preview.fileChanges.isEmpty
    }
    return hasChanges
  }
}

extension HostPluginItem {
  fileprivate var humanDrift: String { drift == "content" ? "outdated" : drift }

  fileprivate var label: String {
    let id = pluginId.flatMap { $0 == name ? nil : " (\(Terminal.line($0)))" } ?? ""
    return "\(agent) \(Terminal.line(name))\(id) [\(claudeScope ?? scope)]"
  }
}

extension HostPluginSyncReport.ConfigurationChange {
  fileprivate func summary(paths: HumanPaths) -> String {
    if before == nil, case .remove = after { return "remove" }
    if case .appendPath(let path) = after { return "append \(paths.path(path))" }
    return
      "\((before ?? .remove).description) → \(after.description)"
  }
}

extension HostPluginSyncReport.Value {
  fileprivate var description: String {
    switch self {
    case .boolean(let value): String(value)
    case .strings(let values): values.debugDescription
    case .string(let value), .appendPath(let value): value.debugDescription
    case .remove: "(unset)"
    }
  }
}

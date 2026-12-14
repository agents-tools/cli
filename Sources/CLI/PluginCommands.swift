import AgentsCore
import AgentsUpdates
import ArgumentParser

struct PluginsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "plugin",
    abstract: "Inspect and synchronize host-native plugins.",
    subcommands: [ListHostPlugins.self, SyncHostPlugins.self])
}

struct ListHostPlugins: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "Inspect declared and observed host plugins.")

  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: AgentOptions
  @Flag(help: "Show only plugins declared in the selected scope.") var declaredOnly = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let plugins = try HostPluginExecutor.inspect(
      scope: scope, agents: agents.recipients, environment: runtime, includeUnmanaged: !declaredOnly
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

struct SyncHostPlugins: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "sync", abstract: "Preview or apply declared host plugin changes.")

  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: AgentOptions
  @Flag(help: "Synchronize host plugins and verify the resulting state.") var apply = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() async throws {
    let runtime = RuntimeEnvironment()
    let scope = location.scope
    let results = try await HostPluginExecutor.sync(
      scope: scope, agents: agents.recipients, apply: apply, environment: runtime)
    let report = HostPluginSyncReport(scope: scope, applied: apply, results: results)
    if json {
      try Terminal.json(report)
    } else {
      printSync(report, paths: HumanPaths(scope: scope, environment: runtime))
    }
    if !report.ok { throw ExitCode.failure }
  }

  private func printSync(_ report: HostPluginSyncReport, paths: HumanPaths) {
    if report.results.isEmpty {
      Terminal.write("No host plugins declared.\n")
      return
    }
    var hasChanges = false
    for result in report.results {
      let status = result.status
      let summary = result.outcome.map { "\($0) (\(status.humanDrift))" } ?? status.humanDrift
      Terminal.write("\(status.label): \(summary)\n")
      if let diagnostic = result.diagnostic ?? status.diagnostic {
        Terminal.write("  \(Terminal.line(diagnostic))\n")
      }
      guard !report.applied else { continue }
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
    if hasChanges {
      Terminal.write("Preview only. Run again with --apply to synchronize host plugins.\n")
    }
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

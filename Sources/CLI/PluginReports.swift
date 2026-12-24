import AgentsCore
import AgentsUpdates

struct HostPluginListReport: Encodable {
  let schemaVersion = 1
  let kind = "plugins"
  let scope: String
  let plugins: [HostPluginItem]

  init(scope: InstallScope, plugins: [HostPluginStatus]) {
    self.scope = scope.rawValue
    self.plugins = plugins.map(HostPluginItem.init)
  }
}

struct HostPluginSyncReport: Encodable {
  let schemaVersion = 1
  let kind = "pluginSync"
  let scope: String
  let applied: Bool
  let ok: Bool
  let results: [Result]

  init(scope: InstallScope, applied: Bool, results: [HostPluginSyncResult]) {
    self.scope = scope.rawValue
    self.applied = applied
    self.results = results.map(Result.init)
    ok = !applied || results.allSatisfy { $0.outcome?.isSuccess == true }
  }

  struct Result: Encodable {
    let preview: Preview
    let status: HostPluginItem
    let outcome: String?
    let commandsRun: [[String]]
    let diagnostic: String?

    init(_ result: HostPluginSyncResult) {
      preview = Preview(result.preview)
      status = HostPluginItem(result.status)
      outcome = result.outcome?.rawValue
      commandsRun = result.commandsRun
      diagnostic = result.diagnostic
    }
  }

  struct Preview: Encodable {
    let status: HostPluginItem
    let commands: [[String]]
    let configurationChanges: [ConfigurationChange]
    let fileChanges: [FileChange]

    init(_ preview: HostPluginPreview) {
      status = HostPluginItem(preview.status)
      commands = preview.commands
      configurationChanges = preview.configurationChanges.map(ConfigurationChange.init)
      fileChanges = preview.fileChanges.map(FileChange.init)
    }
  }

  struct FileChange: Encodable {
    enum Action: String, Encodable {
      case copy, remove
    }

    let action: Action
    let source: String?
    let destination: String

    init(_ change: HostPluginFileChange) {
      action =
        switch change.action {
        case .copy: .copy
        case .remove: .remove
        }
      source = change.source?.path
      destination = change.destination.path
    }
  }

  struct ConfigurationChange: Encodable {
    let file: String
    let key: [String]
    let before: Value?
    let after: Value

    init(_ change: HostPluginConfigurationChange) {
      file = change.file.path
      key = change.key
      before = change.before.map(Value.init)
      after = Value(change.after)
    }
  }

  enum Value: Encodable {
    case boolean(Bool)
    case string(String)
    case remove
    case strings([String])
    case appendPath(String)

    init(_ value: HostPluginConfigurationValue) {
      switch value {
      case .boolean(let enabled): self = .boolean(enabled)
      case .string(let value): self = .string(value)
      case .remove: self = .remove
      case .strings(let values): self = .strings(values)
      case .appendPath(let path): self = .appendPath(path)
      }
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.singleValueContainer()
      switch self {
      case .boolean(let value): try container.encode(value)
      case .string(let value), .appendPath(let value): try container.encode(value)
      case .remove: try container.encodeNil()
      case .strings(let values): try container.encode(values)
      }
    }
  }
}

struct PluginDeclarationReport: Encodable {
  let kind = "plugin"
  let mode = "host"
  let name: String
  let pluginId: String?
  let marketplace: String?
  let source: String?
  let path: String?
  let agents: [String]
  let enabled: Bool
  let claudeScope: String?

  init(_ declaration: HostPluginSpec) {
    name = declaration.name
    agents = declaration.agents.map(\.rawValue)
    enabled = declaration.enabled
    claudeScope = declaration.claudeScope?.rawValue
    switch declaration.selector {
    case .marketplace(let id, let location):
      pluginId = id
      marketplace = location
      source = nil
      path = nil
    case .bundle(let alias, let subpath):
      pluginId = nil
      marketplace = nil
      source = alias
      path = subpath
    }
  }
}

struct HostPluginAddReport: Encodable {
  let schemaVersion = 1
  let kind = "pluginAdd"
  let scope: String
  let applied: Bool
  let synced: Bool
  let ok: Bool
  let editedPath: String?
  let declarationAction: String
  let declaration: PluginDeclarationReport
  let results: [HostPluginSyncReport.Result]
  let diagnostic: String?

  init(scope: InstallScope, result: HostPluginAddResult) {
    self.scope = scope.rawValue
    applied = result.applied
    synced = result.synced
    ok = result.ok
    editedPath = result.editedPath?.path
    declarationAction = result.declarationAction.rawValue
    declaration = PluginDeclarationReport(result.declaration)
    results = result.syncResults.map(HostPluginSyncReport.Result.init)
    diagnostic = result.diagnostic
  }
}

struct HostPluginRemoveReport: Encodable {
  let schemaVersion = 1
  let kind = "pluginRemove"
  let scope: String
  let applied: Bool
  let cleanup: String
  let ok: Bool
  let editedPath: String?
  let declarationAction: String
  let declaration: PluginDeclarationReport
  let removedAgents: [String]
  let remainingDeclaration: PluginDeclarationReport?
  let results: [HostPluginSyncReport.Result]
  let diagnostic: String?

  init(scope: InstallScope, result: HostPluginRemoveResult) {
    self.scope = scope.rawValue
    applied = result.applied
    cleanup = result.cleanup.rawValue
    ok = result.ok
    editedPath = result.editedPath?.path
    declarationAction = result.declarationAction.rawValue
    declaration = PluginDeclarationReport(result.declaration)
    removedAgents = result.removedAgents.map(\.rawValue)
    remainingDeclaration = result.remainingDeclaration.map(PluginDeclarationReport.init)
    results = result.hostResults.map(HostPluginSyncReport.Result.init)
    diagnostic = result.diagnostic
  }
}

struct HostPluginItem: Encodable {
  let kind = "plugin"
  let mode = "host"
  let agent: String
  let scope: String
  let claudeScope: String?
  let name: String
  let pluginId: String?
  let desiredEnabled: Bool?
  let installed: Bool?
  let explicitEnabled: Bool?
  let effectiveEnabled: Bool?
  let locations: [String]
  let drift: String
  let diagnostic: String?

  init(_ status: HostPluginStatus) {
    agent = status.agent.rawValue
    scope = status.scope.rawValue
    claudeScope = status.claudeScope?.rawValue
    name = status.name
    pluginId = status.pluginId
    desiredEnabled = status.desiredEnabled
    installed = status.installed
    explicitEnabled = status.explicitEnabled
    effectiveEnabled = status.effectiveEnabled
    locations = status.locations.map(\.path)
    drift = status.drift.rawValue
    diagnostic = status.diagnostic
  }
}

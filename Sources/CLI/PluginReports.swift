import AgentsCore
import AgentsUpdates

struct HostPluginListReport: Encodable {
  let schemaVersion = 2
  let kind = "hostPlugins"
  let scope: String
  let plugins: [HostPluginItem]

  init(scope: InstallScope, plugins: [HostPluginStatus]) {
    self.scope = scope.rawValue
    self.plugins = plugins.map(HostPluginItem.init)
  }
}

struct HostPluginSyncReport: Encodable {
  let schemaVersion = 2
  let kind = "hostPluginSync"
  let scope: String
  let applied: Bool
  let ok: Bool
  let results: [Result]

  init(scope: InstallScope, applied: Bool, results: [HostPluginSyncResult]) {
    self.scope = scope.rawValue
    self.applied = applied
    self.results = results.map(Result.init)
    ok =
      !applied
      || results.allSatisfy { result in
        switch result.outcome {
        case .installed, .updated, .enabled, .disabled, .unchanged: true
        case .unsupported, .cliUnavailable, .authRequired, .timeout, .failed, nil: false
        }
      }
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

struct HostPluginItem: Encodable {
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

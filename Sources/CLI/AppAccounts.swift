import AgentsCredentials
import ArgumentParser
import Foundation

protocol AppAccountBackend: Sendable {
  func save(_ provider: ProviderID, profile: String, force: Bool, hint: String?) throws
  func change(_ provider: ProviderID, _ change: AppChange, reload: Bool) throws
  func remove(_ provider: ProviderID, profile: String) throws
  func overview(_ provider: ProviderID?) throws -> CredentialReport.AppSection
  func doctor(provider: ProviderID?) -> [DoctorCheck]
}

extension AppCredentialOperations: AppAccountBackend {
  func change(_ provider: ProviderID, _ change: AppChange, reload: Bool) throws {
    try self.change(provider, change, reload: reload, expectedRegistrationID: nil)
  }

  func remove(_ provider: ProviderID, profile: String) throws {
    try remove(provider, profile: profile, expectedRegistrationID: nil)
  }

  func overview(_ provider: ProviderID?) throws -> CredentialReport.AppSection {
    let report = try status(provider: provider)
    return .init(
      supported: true,
      profiles: report.profiles.map {
        .init(
          provider: $0.provider.rawValue, profile: $0.profile, savedAt: $0.savedAt.ISO8601Format(),
          displayHint: $0.displayHint, active: $0.active, available: $0.available)
      },
      providers: report.providers.map {
        .init(
          provider: $0.provider.rawValue, cli: $0.cli, desktop: $0.desktop,
          backend: $0.backend, active: $0.active, lastApplied: $0.lastApplied, pending: $0.pending)
      })
  }
}

struct AppAccounts: ParsableCommand, CredentialScope {
  static let domain: CredentialDomain? = .app
  @TaskLocal static var backend: @Sendable () throws -> any AppAccountBackend = {
    try AppCredentialOperations.live()
  }
  static let warning = "Switching the active macOS login also affects the default bare CLI."
  static let configuration = CommandConfiguration(
    commandName: "app", abstract: "Manage saved app logins on macOS.", discussion: warning,
    subcommands: [
      Save.self, Use.self, Rollback.self, Restore.self, RemoveProfile<AppAccounts>.self,
      CredentialsCommand.List<AppAccounts>.self, CredentialsCommand.Status<AppAccounts>.self,
    ])

  struct Save: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "save", abstract: "Save the current native login in the local Keychain.")
    @OptionGroup var target: ProfileArguments
    @Flag(help: "Replace an existing snapshot.") var force = false
    @Option(help: "Non-secret label, displayed masked.") var hint: String?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let id = target.provider.id
      try backend().save(id, profile: target.profile, force: force, hint: hint)
      try AccountAction("save", domain: .app, provider: id, profile: target.profile)
        .render(json: output.json)
    }
  }

  struct SwitchOptions: ParsableArguments {
    @Flag(help: "Gracefully quit and reopen the desktop app if running.") var reload = false
    @OptionGroup var output: AccountOutput

    func apply(_ change: AppChange, provider: ProviderID) throws {
      try backend().change(provider, change, reload: reload)
      let action: String
      var profile: String?
      switch change {
      case .use(let name):
        action = "use"
        profile = name
      case .rollback: action = "rollback"
      case .restore: action = "restore"
      }
      try AccountAction(action, domain: .app, provider: provider, profile: profile)
        .render(json: output.json)
      if !output.json && provider == .claude { print("Claude Desktop login is unverified.") }
    }
  }

  struct Use: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "use", abstract: "Apply a saved login.", discussion: warning)
    @OptionGroup var target: ProfileArguments
    @OptionGroup var options: SwitchOptions

    func run() throws { try options.apply(.use(target.profile), provider: target.provider.id) }
  }

  struct Rollback: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "rollback", abstract: "Recover an interrupted switch or undo the last switch.",
      discussion: warning)
    @Argument var provider: ProviderArgument
    @OptionGroup var options: SwitchOptions

    func run() throws { try options.apply(.rollback, provider: provider.id) }
  }

  struct Restore: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "restore", abstract: "Restore the login from before the first switch.",
      discussion: warning)
    @Argument var provider: ProviderArgument
    @OptionGroup var options: SwitchOptions

    func run() throws { try options.apply(.restore, provider: provider.id) }
  }
}

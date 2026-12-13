import AgentsCredentials
import ArgumentParser
import Foundation

struct ProviderArgument: ExpressibleByArgument {
  let id: ProviderID
  static let allValueStrings = ProviderID.allCases.map(\.rawValue)

  init?(argument: String) {
    guard let id = ProviderID(rawValue: argument) else { return nil }
    self.id = id
  }
}

struct ProfileArguments: ParsableArguments {
  @Argument var provider: ProviderArgument
  @Argument var profile: String

  func validate() throws {
    guard ProviderID.isValidProfileName(profile) else { throw CredentialError.invalidProfileName }
  }
}

struct AccountOutput: ParsableArguments {
  @Flag(help: "Print a versioned JSON report.") var json = false
}

struct CredentialsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "credentials", abstract: "Manage provider logins and isolated CLI profiles.",
    subcommands: [
      List<CredentialsCommand>.self, Status<CredentialsCommand>.self, Doctor.self,
      CLIAccounts.self, AppAccounts.self,
    ])

  struct List<Scope: CredentialScope>: ParsableCommand {
    static var configuration: CommandConfiguration {
      CommandConfiguration(commandName: "list", abstract: "List registered profiles.")
    }
    @OptionGroup var query: Query

    func run() throws {
      try query.report(Scope.domain, status: false).render(json: query.output.json)
    }
  }

  struct Status<Scope: CredentialScope>: ParsableCommand {
    static var configuration: CommandConfiguration {
      CommandConfiguration(
        commandName: "status", abstract: "Inspect provider and profile availability.")
    }
    @OptionGroup var query: Query

    func run() throws {
      try query.report(Scope.domain, status: true).render(json: query.output.json)
    }
  }

  struct Query: ParsableArguments {
    @Argument var provider: ProviderArgument?
    @OptionGroup var output: AccountOutput

    func report(_ domain: CredentialDomain?, status: Bool) throws -> CredentialReport {
      var app: CredentialReport.AppSection?
      var cli: CredentialReport.CLISection?
      if domain != .cli {
        do {
          app = try AppAccounts.backend().overview(provider?.id)
        } catch AppCredentialError.unsupported where domain == nil {
          app = .init(supported: false, profiles: [], providers: [])
        }
      }
      if domain != .app {
        let operations = try CLIAccounts.operations()
        let rows =
          try status
          ? operations.status(provider: provider?.id) : operations.list(provider: provider?.id)
        cli = .init(profiles: rows.map(CredentialReport.CLIProfile.init))
      }
      return CredentialReport(
        kind: status ? "credentialStatus" : "credentialList", app: app, cli: cli)
    }
  }

  struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "doctor", abstract: "Check credential storage, logins and shims read-only.")
    @OptionGroup var query: Query

    func run() throws {
      let provider = query.provider?.id
      let app: [DoctorCheck]?
      do {
        app = try AppAccounts.backend().doctor(provider: provider)
      } catch AppCredentialError.unsupported {
        app = nil
      }
      let report = try CredentialDoctorReport(
        app: app, cli: CLIAccounts.operations().doctor(provider: provider))
      try report.render(json: query.output.json)
      if !report.ok { throw ExitCode.failure }
    }
  }
}

protocol CredentialScope {
  static var domain: CredentialDomain? { get }
}

extension CredentialsCommand: CredentialScope {
  static let domain: CredentialDomain? = nil
}

struct RemoveProfile<Scope: CredentialScope>: ParsableCommand {
  static var configuration: CommandConfiguration {
    CommandConfiguration(
      commandName: "remove",
      abstract: Scope.domain == .app
        ? "Delete only the saved app snapshot. CLI profiles are preserved."
        : "Delete only the CLI profile. Saved app snapshots are preserved.")
  }
  @OptionGroup var target: ProfileArguments
  @Flag(help: "Confirm permanent removal.") var yes = false
  @OptionGroup var output: AccountOutput

  func run() throws {
    guard yes else { throw AccountFailure("Pass --yes to remove a profile.", code: 64) }
    let id = target.provider.id
    if Scope.domain == .app {
      try AppAccounts.backend().remove(id, profile: target.profile)
    } else {
      let operations = try CLIAccounts.operations()
      try operations.remove(provider: id, profile: target.profile)
      try CLIAccounts.updateShims(operations)
    }
    try AccountAction("remove", domain: Scope.domain, provider: id, profile: target.profile)
      .render(json: output.json)
  }
}

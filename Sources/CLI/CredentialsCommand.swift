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

struct CredentialDomainArgument: ExpressibleByArgument {
  let value: CredentialDomain
  static let allValueStrings = CredentialDomain.allCases.map(\.rawValue)

  init?(argument: String) {
    guard let domain = CredentialDomain(rawValue: argument) else { return nil }
    value = domain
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
    subcommands: [Status.self, Doctor.self, CLIAccounts.self, AppAccounts.self])

  struct Status: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "status", abstract: "Inspect provider and profile availability.")
    @Argument var provider: ProviderArgument?
    @Option(help: "Limit the report to one credential domain.") var domain:
      CredentialDomainArgument?
    @OptionGroup var output: AccountOutput

    func run() throws {
      try report().render(json: output.json)
    }

    func report() throws -> CredentialReport {
      let domain = domain?.value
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
        let rows = try CLIAccounts.operations().status(provider: provider?.id)
        cli = .init(profiles: rows.map(CredentialReport.CLIProfile.init))
      }
      return CredentialReport(app: app, cli: cli)
    }
  }

  struct Doctor: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "doctor",
      abstract: "Check credential storage, provider authentication and aliases read-only.")
    @Argument var provider: ProviderArgument?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let provider = provider?.id
      let app: [DoctorCheck]?
      do {
        app = try AppAccounts.backend().doctor(provider: provider)
      } catch AppCredentialError.unsupported {
        app = nil
      }
      let report = try CredentialDoctorReport(
        app: app, cli: CLIAccounts.operations().doctor(provider: provider))
      try report.render(json: output.json)
      if !report.ok { throw ExitCode.failure }
    }
  }
}

protocol CredentialScope {
  static var domain: CredentialDomain { get }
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
      try CLIAccounts.updateAliases(operations)
    }
    try AccountAction("remove", domain: Scope.domain, provider: id, profile: target.profile)
      .render(json: output.json)
  }
}

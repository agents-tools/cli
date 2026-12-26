import ArgumentParser
import Foundation
import KagomeCredentials

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

struct CLIAccounts: ParsableCommand, CredentialScope {
  static let domain: CredentialDomain = .cli
  static let configuration = CommandConfiguration(
    commandName: "cli", abstract: "Manage isolated native CLI profiles.",
    subcommands: [Login.self, ListProfiles.self, RemoveProfile<CLIAccounts>.self, Cooldown.self])

  @TaskLocal static var operations: @Sendable () throws -> CredentialOperations = {
    try CredentialOperations(paths: CredentialPaths())
  }

  struct ListProfiles: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "list", abstract: "List registered CLI profiles and their availability.")
    @Argument var provider: ProviderArgument?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let profiles = try operations().list(provider: provider?.id)
      try CredentialReport(
        app: nil, cli: .init(profiles: profiles.map(CredentialReport.CLIProfile.init))
      )
      .render(json: output.json)
    }
  }

  struct Cooldown: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "cooldown", abstract: "Mark a CLI profile unavailable for a duration.")
    @OptionGroup var target: ProfileArguments
    @Option(
      name: .customLong("for"),
      help: ArgumentHelp("Cooldown duration, such as 30s or 1h30m.", valueName: "duration"),
      transform: DurationParser.parse)
    var duration: Double
    @Option(help: "Record a short reason tag.") var reason: String?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let provider = target.provider.id
      _ = try operations().cooldown(
        provider: provider, profile: target.profile, duration: duration,
        reason: reason)
      try AccountAction("cooldown", domain: .cli, provider: provider, profile: target.profile)
        .render(json: output.json)
    }
  }

  struct Login: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "login", abstract: "Run the provider login and register a CLI profile.")
    @OptionGroup var target: ProfileArguments
    @OptionGroup var output: AccountOutput

    func run() throws {
      let operations = try operations()
      let provider = target.provider.id
      try withLoginOutput {
        try operations.login(provider: provider, profile: target.profile)
      }
      try AccountAction("login", domain: .cli, provider: provider, profile: target.profile)
        .render(json: output.json)
    }

    // Keep interactive provider output off the JSON stream while the child owns the terminal.
    private func withLoginOutput(_ body: () throws -> Void) throws {
      guard output.json else { return try body() }
      let saved = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, 3)
      guard saved >= 0 else { throw AccountFailure("Could not save standard output.") }
      defer { close(saved) }
      guard dup2(STDERR_FILENO, STDOUT_FILENO) >= 0 else {
        throw AccountFailure("Could not redirect login output.")
      }
      defer { _ = dup2(saved, STDOUT_FILENO) }
      try body()
    }
  }
}

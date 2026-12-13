import AgentsCredentials
import ArgumentParser
import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

struct CLIAccounts: ParsableCommand, CredentialScope {
  static let domain: CredentialDomain? = .cli
  static let configuration = CommandConfiguration(
    commandName: "cli", abstract: "Manage isolated native CLI profiles and launch commands.",
    subcommands: [
      Login.self, Exec.self, CredentialsCommand.List<CLIAccounts>.self,
      CredentialsCommand.Status<CLIAccounts>.self, Cooldown.self, ClearCooldown.self,
      RemoveProfile<CLIAccounts>.self, Shim.self, InitShell.self, Resolve.self,
    ])

  @TaskLocal static var operations: @Sendable () throws -> CredentialOperations = {
    try CredentialOperations(paths: CredentialPaths(), executablePath: EntryPoint.executablePath())
  }

  static func updateShims(_ operations: CredentialOperations) throws {
    do {
      _ = try operations.syncShims(executablePath: EntryPoint.executablePath())
    } catch {
      throw AccountFailure(
        "Profile updated. Fix the shim directory and run 'agents credentials cli shim sync'.",
        status: "shim-sync-failed")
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
      try updateShims(operations)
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

  struct Cooldown: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "cooldown", abstract: "Pause automatic selection of a profile.")
    @OptionGroup var target: ProfileArguments
    @Option(name: .customLong("for"), help: "Positive duration, e.g. 30m or 1h15m.") var duration:
      String
    @Option(help: "Short non-secret reason tag.") var reason: String?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let provider = target.provider.id
      var report = AccountAction(
        "cooldown", domain: .cli, provider: provider, profile: target.profile)
      report.cooldownUntil = try operations().cooldown(
        provider: provider, profile: target.profile,
        duration: DurationParser.parse(duration), reason: reason
      ).ISO8601Format()
      try report.render(json: output.json)
    }
  }

  struct ClearCooldown: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "clear-cooldown", abstract: "Clear a profile's cooldown.")
    @OptionGroup var target: ProfileArguments
    @OptionGroup var output: AccountOutput

    func run() throws {
      try operations().clearCooldown(provider: target.provider.id, profile: target.profile)
      try AccountAction(
        "clear-cooldown", domain: .cli, provider: target.provider.id, profile: target.profile
      )
      .render(json: output.json)
    }
  }
}

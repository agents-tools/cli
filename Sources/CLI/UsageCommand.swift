import AgentsCredentials
import AgentsUsage
import ArgumentParser
import Foundation

struct UsageCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "usage", abstract: "Read offline usage, refresh quota or ingest a status line.",
    subcommands: [Show.self, Refresh.self, Ingest.self], defaultSubcommand: Show.self)

  struct Domain: ExpressibleByArgument {
    let value: CredentialDomain
    static let allValueStrings = CredentialDomain.allCases.map(\.rawValue)
    init?(argument: String) {
      guard let domain = CredentialDomain(rawValue: argument) else { return nil }
      value = domain
    }
  }

  struct Show: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "show", abstract: "Read local usage and quota offline.")
    @Argument var provider: ProviderArgument?
    @Option(help: "Limit the report to this profile.") var profile: String?
    @Option(help: "Limit the report to one credential domain.") var domain: Domain?
    @Flag(help: "Read persisted observations only. Skip session files.") var cached = false
    @OptionGroup var output: AccountOutput

    func run() throws {
      let usage = try UsageOperations(credentials: CLIAccounts.operations())
      let rows =
        try cached
        ? usage.cachedReport(provider: provider?.id, profile: profile, domain: domain?.value)
        : usage.report(provider: provider?.id, profile: profile, domain: domain?.value)
      try UsageReport(rows).render(json: output.json)
    }
  }

  struct Refresh: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "refresh", abstract: "Refresh quota for an agy or codex CLI profile.")
    @OptionGroup var target: ProfileArguments
    @OptionGroup var output: AccountOutput

    func run() throws {
      let provider = target.provider.id
      try UsageOperations(credentials: CLIAccounts.operations()).refresh(
        provider: provider, profile: target.profile)
      try AccountAction(
        "refresh", domain: .cli, provider: provider,
        profile: target.profile, kind: "usageAction"
      ).render(json: output.json)
    }
  }

  struct Ingest: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "ingest",
      abstract: "Read up to 256 KiB of agy or claude status line JSON from stdin.")
    @OptionGroup var target: ProfileArguments
    @Option(help: "Required if both domains contain this profile.") var domain: Domain?
    @OptionGroup var output: AccountOutput

    func run() throws {
      let provider = target.provider.id
      guard provider != .codex else { throw UsageError.unsupportedIngest }
      let usage = try UsageOperations(credentials: CLIAccounts.operations())
      try ingest(from: .standardInput, save: usage.ingest)
      try AccountAction(
        "ingest", domain: domain?.value, provider: provider,
        profile: target.profile, kind: "usageAction"
      ).render(json: output.json)
    }

    func ingest(
      from input: FileHandle,
      save: (ProviderID, String, CredentialDomain?, Data) throws -> Void
    ) throws {
      let limit = UsageOperations.inputLimit
      var data = Data()
      while let chunk = try input.read(upToCount: limit + 1 - data.count), !chunk.isEmpty {
        guard data.count + chunk.count <= limit else { throw UsageError.invalid }
        data.append(chunk)
      }
      try save(target.provider.id, target.profile, domain?.value, data)
    }
  }
}

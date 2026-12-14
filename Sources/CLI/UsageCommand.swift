import AgentsCredentials
import AgentsUsage
import ArgumentParser
import Foundation

struct UsageCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "usage", abstract: "Read offline usage, refresh quota or ingest a status line.",
    subcommands: [Show.self, Ingest.self], defaultSubcommand: Show.self)

  struct Show: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "show",
      abstract: "Report usage and quota, optionally refreshing eligible CLI profiles.")
    @Argument var provider: ProviderArgument?
    @Option(help: "Limit the report to this profile.") var profile: String?
    @Option(help: "Limit the report to one credential domain.") var domain:
      CredentialDomainArgument?
    @Flag(help: "Read persisted observations only. Skip session files.") var cached = false
    @Flag(help: "Refresh quota for matching CLI profiles with official provider support.")
    var latest = false
    @OptionGroup var output: AccountOutput

    func validate() throws {
      if cached && latest { throw ValidationError("Choose either --cached or --latest") }
      if let profile, !ProviderID.isValidProfileName(profile) {
        throw CredentialError.invalidProfileName
      }
    }

    func run() throws {
      let provider = provider?.id
      let domain = domain?.value
      if latest && domain == .app {
        throw AccountFailure("Live refresh is unavailable for app credentials.")
      }
      let usage = try UsageOperations(credentials: CLIAccounts.operations())
      if cached {
        let rows = try usage.cachedReport(provider: provider, profile: profile, domain: domain)
        return try UsageReport(rows).render(json: output.json)
      }
      let refresh = try latest ? refreshQuota(usage, provider: provider, domain: domain) : nil
      let rows = try usage.report(provider: provider, profile: profile, domain: domain)
      try UsageReport(rows, refresh: refresh).render(json: output.json)
      if refresh?.values.contains(.failed) == true { throw ExitCode.failure }
    }

    private func refreshQuota(
      _ usage: UsageOperations, provider: ProviderID?, domain: CredentialDomain?
    ) throws -> [UUID: UsageReport.Refresh.Status] {
      let unavailable = AccountFailure("Live refresh is unavailable for the selected target.")
      let registered: [ProfileUsageReport]
      do {
        registered = try usage.cachedReport(provider: provider, profile: profile, domain: domain)
      } catch CredentialError.unknownProfile {
        throw unavailable
      }
      let eligible = registered.filter { $0.domain == .cli && $0.capabilities.officialRefresh }
      if eligible.isEmpty && (provider != nil || profile != nil || domain != nil) {
        throw unavailable
      }

      var outcomes: [UUID: UsageReport.Refresh.Status] = [:]
      for row in eligible {
        do {
          try usage.refresh(
            provider: row.provider, profile: row.profile, expectedRegistrationID: row.registrationID
          )
          outcomes[row.registrationID] = .succeeded
        } catch {
          outcomes[row.registrationID] = .failed
        }
      }
      return outcomes
    }
  }

  struct Ingest: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "ingest",
      abstract: "Read up to 256 KiB of agy or claude status line JSON from stdin.")
    @OptionGroup var target: ProfileArguments
    @Option(help: "Required if both domains contain this profile.") var domain:
      CredentialDomainArgument?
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

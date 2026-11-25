import AgentsCore
import AgentsManifest
import AgentsUpdates
import ArgumentParser
import Foundation

struct AuthCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "auth", abstract: "Inspect or explicitly export package source credentials.",
    subcommands: [Check.self, Export.self])

  struct Check: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "check", abstract: "Report package source credential status.",
      discussion:
        "Choose either --source or --host. By default, inspection makes no network requests.")

    @Option(
      help: ArgumentHelp(
        "Resolve this install selector in the selected scope.", valueName: "selector"))
    var source: String?
    @Option(
      help: ArgumentHelp(
        "Inspect host-wide configuration. The default port is 443.", valueName: "host[:port]"),
      transform: parseAuthority)
    var host: SourceAuthority?
    @OptionGroup var location: ScopeOptions
    @Flag(
      name: .customLong("validate"),
      help: "Request validation at the source's authorized provider endpoint. Requires --source.")
    var validateCredential = false
    @Flag(help: "Write the credential status report as JSON.") var json = false

    func validate() throws {
      guard (source != nil) != (host != nil) else {
        throw ValidationError("Choose exactly one of --source and --host")
      }
      if validateCredential && source == nil {
        throw ValidationError("--validate requires --source")
      }
    }

    func run() throws {
      let environment = RuntimeEnvironment()
      let status: SourceCredentialReport
      if let host {
        status = try SourceCredentialOperations.inspect(host: host, environment: environment)
      } else if let source {
        let context = try ScopedSource(scope: location.scope, environment: environment)
        if validateCredential {
          status = try SourceCredentialOperations.validate(
            source: source, declaration: context.declaration, environment: environment,
            policy: context.policy)
        } else {
          status = try SourceCredentialOperations.inspect(
            source: source, declaration: context.declaration, environment: environment,
            policy: context.policy)
        }
      } else {
        throw ValidationError("Choose exactly one of --source and --host")
      }

      if json {
        try Terminal.json(CheckReport(status, scope: host == nil ? location.scope : nil))
      } else {
        Terminal.write("Provider  \(status.provider?.rawValue ?? "unclassified")\n")
        Terminal.write("Transport  \(status.transport.rawValue)\n")
        if let host = status.effectiveHost {
          Terminal.write("Effective host  \(Terminal.line(host))\n")
        }
        Terminal.write("Credential source  \(status.credentialSource?.rawValue ?? "none")\n")
        Terminal.write("Availability  \(status.availability.rawValue)\n")
        Terminal.write("Validation  \(status.validation?.rawValue ?? "skipped")\n")
      }
      if status.validation == .refused
        || (status.transport != .local
          && (status.availability == .unavailable || status.availability == .unconfigured))
      {
        throw ExitCode.failure
      }
    }
  }

  struct Export: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "export",
      abstract: "Write one explicitly exportable source credential to a pipe.",
      discussion:
        "Use a trusted pipe recipient. The recipient controls what happens to the credential.")

    @Option(
      help: ArgumentHelp(
        "Resolve this install selector in the selected scope.", valueName: "selector"))
    var source: String
    @OptionGroup var location: ScopeOptions

    func run() throws {
      let environment = RuntimeEnvironment()
      let context = try ScopedSource(scope: location.scope, environment: environment)
      try SourceCredentialOperations.export(
        source: source, declaration: context.declaration, environment: environment,
        policy: context.policy)
    }
  }

  private struct ScopedSource {
    let declaration: Declaration
    let policy: EffectiveSourcePolicy

    init(scope: InstallScope, environment: RuntimeEnvironment) throws {
      declaration = try StateStore(scope: scope, environment: environment).loadDeclaration()
      policy = try SourcePolicyOperations.inspect(scope: scope, environment: environment).effective
    }
  }

  private struct CheckReport: Encodable {
    let schemaVersion = 1
    let scope: InstallScope?
    let provider: SourceProvider?
    let effectiveHost: String?
    let transport: SourceCredentialReport.Transport
    let credentialSource: SourceCredentialBinding.Category?
    let availability: SourceCredentialReport.Availability
    let validation: SourceCredentialReport.Validation?

    init(_ status: SourceCredentialReport, scope: InstallScope?) {
      self.scope = scope
      provider = status.provider
      effectiveHost = status.effectiveHost
      transport = status.transport
      credentialSource = status.credentialSource
      availability = status.availability
      validation = status.validation
    }
  }

  private static func parseAuthority(_ input: String) throws -> SourceAuthority {
    let invalid = ValidationError("--host requires HOST[:PORT]")
    guard !input.contains("%"), !input.hasSuffix(":"),
      let parts = URLComponents(string: "https://\(input)", encodingInvalidCharacters: false),
      let host = parts.host, parts.user == nil, parts.password == nil, parts.path.isEmpty,
      parts.query == nil, parts.fragment == nil,
      parts.rangeOfPort == nil || parts.port != nil,
      let authority = try? SourceAuthority(host: host, port: parts.port ?? 443)
    else { throw invalid }
    return authority
  }
}

import AgentsCore
import AgentsManifest
import AgentsUpdates
import ArgumentParser
import Foundation

enum SourceCredentialDiagnostics {
  static func run(
    source: String?, host: SourceAuthority?, scope: InstallScope, validate: Bool, json: Bool
  ) throws {
    let environment = RuntimeEnvironment()
    let status: SourceCredentialReport
    if let host {
      status = try SourceCredentialOperations.inspect(host: host, environment: environment)
    } else if let source {
      let context = try ScopedSource(scope: scope, environment: environment)
      if validate {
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
      try Terminal.json(Report(status, scope: host == nil ? scope : nil))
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

  private struct ScopedSource {
    let declaration: Declaration
    let policy: EffectiveSourcePolicy

    init(scope: InstallScope, environment: RuntimeEnvironment) throws {
      declaration = try StateStore(scope: scope, environment: environment).loadDeclaration()
      policy = try SourcePolicyOperations.inspect(scope: scope, environment: environment).effective
    }
  }

  private struct Report: Encodable {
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

  static func parseAuthority(_ input: String) throws -> SourceAuthority {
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

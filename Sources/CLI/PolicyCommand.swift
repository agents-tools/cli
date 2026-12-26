import ArgumentParser
import Foundation
import KagomeCore
import KagomeManifest
import KagomeUpdates

struct PolicyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "policy", abstract: "Inspect organization policy and configure allowed sources.",
    subcommands: [Source.self, OrganizationPolicyStatusCommand.self])

  struct Source: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "source", abstract: "Inspect and configure source allowlists.",
      subcommands: [ShowSourcePolicy.self, SetSourcePolicy.self])
  }
}

struct ShowSourcePolicy: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "show", abstract: "Show the policy layers that apply to this scope.")
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Write the effective policy as JSON.") var json = false

  func run() throws {
    let inspection = try SourcePolicyOperations.inspect(scope: location.scope)
    if json {
      try Terminal.json(inspection.effective)
      return
    }
    if inspection.effective.layers.isEmpty { Terminal.write("No source policy configured.\n") }
    for layer in inspection.effective.layers {
      Terminal.write("\(layer.scope.rawValue)  \(Terminal.line(layer.url.path))\n")
      let yaml = try SourcePolicyDocument.bytes(for: layer.rules)
      Terminal.write(String(decoding: yaml, as: UTF8.self) + "\n")
    }
  }
}

struct SetSourcePolicy: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "set", abstract: "Preview or apply source policy YAML for one scope.")
  @Argument(help: "Path to the policy YAML file.") var file: String
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Save this policy.") var apply = false

  func run() throws {
    let editor = try SourcePolicyEditor(scope: location.scope)
    let bytes = try Data(contentsOf: URL(fileURLWithPath: file))
    _ = try SourcePolicyDocument.parse(bytes, identity: DocumentIdentity(file))
    if apply {
      try editor.save(bytes)
      Terminal.write("Saved policy to \(Terminal.line(editor.url.path)).\n")
    } else if bytes == editor.original {
      Terminal.write("Policy is up to date.\n")
    } else {
      Terminal.write("Proposed policy for \(Terminal.line(editor.url.path)):\n")
      Terminal.write(String(decoding: bytes, as: UTF8.self) + "\n")
      Terminal.write("Run again with --apply to save.\n")
    }
  }
}

struct OrganizationPolicyStatusCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "status", abstract: "Show effective organization policy and its findings.")
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Write policy evidence and findings as JSON.") var json = false

  func run() throws {
    let audit = try OrganizationPolicyOperations.audit(scope: location.scope)
    if json {
      try Terminal.json(audit)
    } else {
      if audit.organization.policies.isEmpty {
        Terminal.write("No organization policy selected.\n")
      }
      for policy in audit.organization.policies {
        Terminal.write("\(policy.authority.rawValue)  \(policy.outcome.rawValue)\n")
        for document in policy.documents {
          Terminal.write("  \(Terminal.line(document.url.absoluteString))  \(document.digest)\n")
        }
      }
      for finding in audit.organization.findings {
        Terminal.write(
          "\(finding.outcome.rawValue)  \(Terminal.line(finding.rule))  \(Terminal.line(finding.identity))  \(Terminal.line(finding.message))\n"
        )
      }
      if audit.pendingMarketplaceDeployment {
        Terminal.write("The package lock is awaiting deployment.\n")
        for finding in audit.pendingMarketplacePolicy?.findings ?? [] {
          let check = CheckItem(finding)
          Terminal.write("  " + check.status + "  " + Terminal.line(check.message) + "\n")
        }
      }
      if let issue = audit.closureIssue { Terminal.write(Terminal.line(issue) + "\n") }
      for finding in audit.sourceViolations {
        Terminal.write(Terminal.line(CheckItem(finding).message) + "\n")
      }
    }
    if audit.isBlocked { throw ExitCode.failure }
  }
}

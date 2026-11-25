import AgentsCore
import AgentsManifest
import AgentsUpdates
import ArgumentParser
import Foundation

struct PolicyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "policy", abstract: "Inspect and configure allowed sources.",
    subcommands: [ShowSourcePolicy.self, SetSourcePolicy.self])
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

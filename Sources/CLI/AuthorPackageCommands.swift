import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct CreateAuthorProject: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "init", abstract: "Create an author project with a starter skill.")
  @Argument(help: "New project directory.") var directory: String
  @Option(help: "Package name.") var name: String
  @Option(help: "Release version.") var packageVersion: String

  func run() throws {
    let url = URL(fileURLWithPath: directory)
    try AuthorPackageOperations.scaffold(.init(name: name, version: packageVersion), at: url)
    Terminal.write(
      Terminal.line(url.appendingPathComponent(AuthorPackageOperations.specificationFilename).path)
        + "\n")
  }
}

struct PackAuthorProject: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pack", abstract: "Review and package the current author project.")
  @Option(help: "Write the reviewed package to a portable archive.") var output: String?
  @Option(help: "Publish to a local marketplace directory.") var publishTo: String?
  @Option(help: "Require the SHA-256 digest from an earlier review.") var reviewedDigest: String?

  func validate() throws {
    if publishTo != nil && output != nil {
      throw ValidationError("Choose --output or --publish-to")
    }
    if publishTo != nil && reviewedDigest == nil {
      throw ValidationError(
        "Run agents package bundle pack, then supply its digest with --reviewed-digest")
    }
  }

  func run() throws {
    let artifact: AuthorPackageArtifact
    if let reviewedDigest {
      artifact = try AuthorPackageOperations.rebuild(expectedDigest: reviewedDigest)
    } else {
      artifact = try AuthorPackageOperations.preview()
    }
    Terminal.write(
      Terminal.line(artifact.inspection.package.name + "@" + artifact.inspection.package.version)
        + "\n")
    for member in artifact.inspection.components {
      Terminal.write("  " + member.kind.rawValue + "  " + Terminal.line(member.name) + "\n")
    }
    for path in artifact.includedPaths {
      Terminal.write("  " + Terminal.line(path.member.name + " / " + path.entry.path) + "\n")
    }
    writeAuthorFindings(artifact.warnings, artifact.contentFindings, artifact.policyFindings)
    Terminal.write("Digest  " + artifact.digest + "\n")
    if let output {
      try AuthorPackageOperations.write(artifact, to: URL(fileURLWithPath: output))
    } else if let publishTo {
      try AuthorPackageOperations.publish(artifact, to: URL(fileURLWithPath: publishTo))
    }
  }
}

struct ExportNativePlugin: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "export-plugin",
    abstract: "Preview or export a native plugin from the author project.")
  @Option(help: "Native client format.") var target: String
  @Option(help: "Generate a one-plugin marketplace with this name.") var marketplace: String?
  @Option(help: "Category for a Codex marketplace listing.") var category: String?
  @Option(help: "Write the distribution to a new directory.") var output: String?
  @Option(help: "Require the native tree digest from an earlier review.") var reviewedDigest:
    String?

  func run() throws {
    guard let target = NativePluginTarget(rawValue: target) else {
      throw ValidationError(
        "Choose a format: " + NativePluginTarget.allCases.map(\.rawValue).joined(separator: ", "))
    }
    if category != nil && (target != .codex || marketplace == nil) {
      throw ValidationError("--category requires --target codex and --marketplace")
    }
    if target == .codex && marketplace != nil && category == nil {
      throw ValidationError("Supply --category for the Codex marketplace listing")
    }
    let plugin = try NativePluginOperations.preview(
      AuthorPackageOperations.preview(), for: target,
      marketplace: marketplace.map { NativePluginMarketplace(name: $0, category: category) })
    for entry in plugin.entries { Terminal.write(Terminal.line(entry.path) + "\n") }
    writeAuthorFindings(plugin.warnings, plugin.contentFindings, plugin.policyFindings)
    Terminal.write("Digest  " + plugin.digest + "\n")
    if let reviewedDigest, reviewedDigest != plugin.digest {
      throw ValidationError("The plugin differs from the reviewed tree. Review it again.")
    }
    if let output {
      try NativePluginOperations.write(
        plugin, to: URL(fileURLWithPath: output), expectedDigest: reviewedDigest)
    }
  }
}

private func writeAuthorFindings(
  _ warnings: [AuthorPackageWarning], _ content: [ContentAuditFinding],
  _ policy: [OrganizationPolicyFinding]
) {
  for warning in warnings {
    Terminal.write(
      "  " + Terminal.line(warning.member.name) + " · "
        + warning.reason.rawValue + " (" + String(warning.count) + ")\n")
  }
  for finding in content {
    Terminal.write("  " + Terminal.line(finding.location.path + " · " + finding.message) + "\n")
  }
  for finding in policy {
    Terminal.write("  " + Terminal.line(finding.identity + " · " + finding.message) + "\n")
  }
}

import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct BundleCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "bundle", abstract: "Share selected instructions, skills and MCP servers.",
    subcommands: [
      CreateAuthorProject.self, PackAuthorProject.self, InspectBundle.self,
      ImportBundle.self, ExportBundle.self, ExportNativePlugin.self,
    ])
}

struct ExportBundle: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "export", abstract: "Write a portable archive of selected locked components.")
  @Argument(help: "Destination archive path.") var output: String
  @Option(help: "Package name.") var name: String
  @Option(help: "Package version.") var packageVersion: String
  @Option(help: "Component identity from component list --json. Repeat to combine components.")
  var component: [String]
  @Option(help: "Require [CATALOG:]PACKAGE@REQUIREMENT. Repeat for multiple packages.")
  var dependency: [String] = []
  @OptionGroup var location: ScopeOptions

  func run() throws {
    let inspection = try UpdateOperations.inspect(scope: location.scope)
    try requireCommittedInspection(inspection)
    let selected = try component.map { identity in
      let matches = inspection.components.filter { $0.selection.identity == identity }
      guard matches.count == 1, let item = matches.first else {
        throw ValidationError("Unknown or ambiguous component identity: " + Terminal.line(identity))
      }
      return item.selection
    }
    let dependencies = try dependency.map { value in
      let fields = value.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
      guard fields.count == 2 else {
        throw ValidationError("--dependency expects [CATALOG:]PACKAGE@REQUIREMENT")
      }
      let reference = try MarketplacePackageReference(String(fields[0]), scope: location.scope)
      return try MarketplacePackageRequirement(
        package: reference.package, requirement: parseMarketplaceRequirement(String(fields[1])),
        catalog: reference.catalog)
    }
    let data = try BundleOperations.export(
      BundlePackage(name: name, version: packageVersion, dependencies: dependencies),
      selections: selected,
      scope: location.scope, environment: RuntimeEnvironment())
    try data.write(to: URL(fileURLWithPath: output), options: .withoutOverwriting)
  }
}

struct InspectBundle: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "inspect", abstract: "Verify a package and list its selectable components.")
  @Argument(help: "Portable archive path.") var file: String

  func run() throws {
    let bundle = try BundleOperations.inspect(Data(contentsOf: URL(fileURLWithPath: file)))
    Terminal.write(
      "\(Terminal.line(bundle.package.name))  \(Terminal.line(bundle.package.version))\n")
    for dependency in bundle.package.dependencies ?? [] {
      let catalog = dependency.catalog.map { "  \(Terminal.line($0.location))" } ?? ""
      Terminal.write(
        "Requires \(Terminal.line(dependency.package))  \(MarketplaceOutput.requirement(dependency.requirement))\(catalog)\n"
      )
    }
    for component in bundle.components {
      Terminal.write(
        "\(Terminal.line(component.id))  \(component.kind.rawValue)  \(Terminal.line(component.name))\n"
      )
    }
  }
}

struct ImportBundle: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "import", abstract: "Preview or apply selected archive entries to clients.")
  @Argument(help: "Portable archive path.") var file: String
  @OptionGroup var installation: BundleInstallOptions

  func run() async throws {
    let bundle = try BundleOperations.inspect(Data(contentsOf: URL(fileURLWithPath: file)))
    let selections = installation.selections(in: bundle)
    let options = installation.options
    let scope = options.location.scope
    let environment = RuntimeEnvironment()
    if options.apply {
      let review = try BundleOperations.previewImportLifecycle(
        bundle, selections: selections, intent: .install, scope: scope,
        environment: environment, replace: installation.replace)
      try await options.applyImport(review, bindings: installation.bindings)
    } else {
      let preview = try BundleOperations.previewImport(
        bundle, selections: selections, scope: scope, environment: environment,
        replace: installation.replace)
      try options.showImport(preview)
    }
  }
}

struct BundleInstallOptions: ParsableArguments {
  @Option(help: "Entry ID from package bundle inspect. Omit to include the whole package.")
  var component: [String] = []
  @Option(help: "Destination client. Repeat for multiple clients.", transform: AgentID.parse)
  var agent: [AgentID]
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions
  @Flag(help: "Replace conflicting instruction content as shown by the preview.") var replace =
    false

  func selections(in bundle: BundleInspection) -> [BundleImportSelection] {
    let ids = component.isEmpty ? bundle.components.map(\.id) : component
    return ids.map { BundleImportSelection(componentID: $0, targets: agent) }
  }
}

extension UpdateOptions {
  func showImport(_ preview: BundleImportPreview) throws {
    if json {
      try Terminal.json(UpdateReport(preview.report))
    } else {
      Terminal.updateDifferences(preview.report, paths: location.paths)
    }
    if let conflict = preview.ownershipConflict { throw CoreError.invalidState(conflict) }
    if !apply && !json {
      previewNotice(changed: preview.report.hasChanges)
    }
  }

  func applyImport(
    _ review: LifecyclePackageReview<BundleImportPreview, UpdateApplyResult>,
    bindings: BindingOptions
  ) async throws {
    try showImport(review.report)
    try await applyLifecycle(review, scope: location.scope, bindingProvider: bindings.provider())
  }
}

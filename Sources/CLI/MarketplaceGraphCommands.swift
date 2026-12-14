import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct MarketplaceVersionOptions: ParsableArguments {
  @Option(help: "Exact package release.") var packageVersion: String?
  @Option(
    name: .customLong("requirement"),
    help: "Accepts VERSION, major:VERSION, minor:VERSION, or LOWER..<UPPER.")
  var requirementExpression: String?

  func requirement() throws -> SourceRequirement? {
    if let requirementExpression {
      guard packageVersion == nil else {
        throw ValidationError("Choose either --package-version or --requirement")
      }
      return try parseMarketplaceRequirement(requirementExpression)
    }
    return try packageVersion.map { try SourceRequirement.exact($0).canonicalized() }
  }
}

func parseMarketplaceRequirement(_ text: String) throws -> SourceRequirement {
  let requirement: SourceRequirement
  if text.hasPrefix("major:") {
    requirement = .upToNextMajor(from: String(text.dropFirst("major:".count)))
  } else if text.hasPrefix("minor:") {
    requirement = .upToNextMinor(from: String(text.dropFirst("minor:".count)))
  } else {
    let bounds = text.components(separatedBy: "..<")
    if bounds.count == 2 {
      requirement = .range(from: bounds[0], to: bounds[1])
    } else {
      requirement = .exact(text)
    }
  }
  return try requirement.canonicalized()
}

struct MarketplacePackageReference {
  let package: String
  let catalog: MarketplaceOrigin?

  init(_ text: String, scope: InstallScope) throws {
    let fields = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
    package = String(fields.last ?? "")
    if fields.count == 2 {
      catalog = try MarketplaceDirectory.lookup(String(fields[0]), scope: scope).origin
    } else {
      catalog = nil
    }
  }
}

struct MarketplaceMemberOptions: ParsableArguments {
  @Option(
    help: "Destination client for each selected member. Repeat for multiple clients.",
    transform: AgentID.parse)
  var agent: [AgentID] = []
  @Option(help: "Select [CATALOG:]PACKAGE/KIND/NAME. Repeat for multiple members.")
  var member: [String] = []

  func selections(in scope: InstallScope) throws -> [MarketplaceMemberSelection]? {
    guard !member.isEmpty else { return nil }
    guard !agent.isEmpty else { throw ValidationError("--member requires --agent") }
    let targets = Array(Set(agent))
    return try member.map { value in
      let fields = value.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
      guard fields.count == 3, let kind = DeclaredComponentKind(rawValue: String(fields[1])) else {
        throw ValidationError("--member expects [CATALOG:]PACKAGE/KIND/NAME")
      }
      let reference = try MarketplacePackageReference(String(fields[0]), scope: scope)
      return try MarketplaceMemberSelection(
        package: reference.package, catalog: reference.catalog,
        member: .init(kind: kind, name: String(fields[2])), targets: targets)
    }
  }
}

struct ResolveMarketPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "resolve", abstract: "Resolve package versions and members without applying.")
  @Argument(help: "Prospective package. Omit to resolve the declared roots.") var package: String?
  @Option(help: "Root alias for a prospective package. Defaults to its package name.")
  var alias: String?
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var source: CatalogOptions
  @OptionGroup var version: MarketplaceVersionOptions
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the versioned JSON resolution.") var json = false

  func validate() throws {
    let requirement = try version.requirement()
    if package != nil {
      try source.validateSelection()
    } else if source.specified || requirement != nil || alias != nil {
      throw ValidationError("Catalog, release requirement and alias options need a package name")
    }
  }

  func run() throws {
    let scope = location.scope
    let requirement = try version.requirement()
    let access = try hosted.access()
    let request: MarketplaceResolutionRequest
    if let package {
      let registration = try source.registration(in: scope)
      let constraint: SourceRequirement
      if let requirement {
        constraint = requirement
      } else {
        let release = try MarketplaceOperations.browse(
          registration, scope: scope, hostedAccess: access
        ).select(
          package: package)
        constraint = .exact(release.coordinate.version)
      }
      request = .install(
        try MarketplaceRoot(
          name: alias ?? package, catalog: registration.origin, package: package,
          requirement: constraint))
    } else {
      request = .reconcile
    }
    let result = try MarketplaceOperations.resolve(request, scope: scope, hostedAccess: access)
    if json {
      try Terminal.json(MarketplaceResolutionReport(result, scope: scope))
    } else {
      MarketplaceOutput.resolution(result, showMembers: true)
    }
  }
}

struct MarketplaceDependencies: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "deps", abstract: "Show roots and edges from the committed dependency graph.")
  @OptionGroup var location: ScopeOptions

  func run() throws {
    let inspection = try committedMarketplaceInspection(location.scope)
    if let graph = inspection.marketplaceGraph {
      MarketplaceOutput.roots(graph.roots)
      for node in graph.nodes {
        Terminal.write(
          "\(Terminal.line(node.id.description))  locked \(Terminal.line(node.coordinate.version))\n"
        )
        MarketplaceOutput.edges(node.dependencies)
      }
    }
    for pin in inspection.marketplacePackages {
      let dependency = pin.dependency
      let coordinate = dependency.coordinate
      Terminal.write(
        "Root \(Terminal.line(dependency.name))  \(coordinate.package)@\(coordinate.version)\n")
    }
    if inspection.marketplaceGraph == nil && inspection.marketplacePackages.isEmpty {
      Terminal.write("No marketplace packages installed.\n")
    }
  }
}

struct MarketplaceWhy: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "why", abstract: "Show which roots and packages require a locked package.")
  @Argument(help: "Package name as shown by package deps.") var package: String
  @OptionGroup var location: ScopeOptions

  func run() throws {
    let inspection = try committedMarketplaceInspection(location.scope)
    let pins = inspection.marketplacePackages.filter { $0.dependency.coordinate.package == package }
    for pin in pins {
      let dependency = pin.dependency
      let coordinate = dependency.coordinate
      Terminal.write(
        "\(coordinate.package)@\(coordinate.version)  root \(Terminal.line(dependency.name))\n")
    }
    let graph = inspection.marketplaceGraph
    let matches = (graph?.nodes ?? []).filter { $0.id.package == package }
    guard !matches.isEmpty || !pins.isEmpty else { throw MarketplaceError.missingPin(package) }
    guard let graph else { return }
    for node in matches {
      Terminal.write("\(Terminal.line(node.id.description))  \(node.coordinate.version)\n")
      for root in graph.rootsRequiring(node.id) {
        Terminal.write("  Required by root \(Terminal.line(root))\n")
      }
      for incoming in graph.incoming(to: node.id) {
        Terminal.write(
          "  Required by \(Terminal.line(incoming.parent.description))  \(MarketplaceOutput.requirement(incoming.requirement.requirement))\n"
        )
      }
    }
  }
}

func committedMarketplaceInspection(_ scope: InstallScope) throws -> ScopeInspection {
  let inspection = try UpdateOperations.inspect(scope: scope)
  try requireCommittedInspection(inspection)
  if let error = inspection.marketplaceIssue { throw error }
  return inspection
}

extension MarketplaceResolution {
  func rootMembers(named name: String) -> [BundleComponent]? {
    guard let root = roots.first(where: { $0.intent.name == name }) else { return nil }
    return nodes.first { $0.versions.node == root.node }?.availableMembers
  }
}

extension MarketplaceResolutionRequest {
  var lifecycleIntent: LifecycleOperationIntent {
    switch self {
    case .install: .install
    case .upgrade, .reconcile: .update
    case .remove: .uninstall
    }
  }
}

extension UpdateOptions {
  func finishMarketplace(
    _ request: MarketplaceResolutionRequest, bindings: BindingOptions, replace: Bool = false,
    lockOnly: Bool = false, hostedAccess: HostedMarketplaceAccess? = nil,
    checking check: (MarketplaceResolution) throws -> Void = { _ in }
  ) async throws {
    if lockOnly {
      try await finishPendingLock(request, hostedAccess: hostedAccess, checking: check)
      return
    }
    let review =
      try apply
      ? MarketplaceOperations.previewResolutionLifecycle(
        request, intent: request.lifecycleIntent, scope: location.scope, replace: replace,
        hostedAccess: hostedAccess)
      : nil
    let preview =
      try review?.report
      ?? MarketplaceOperations.previewResolution(
        request, scope: location.scope, replace: replace, hostedAccess: hostedAccess)
    try check(preview.resolution)
    if json {
      try Terminal.json(MarketplacePreviewReport(preview))
    } else {
      MarketplaceOutput.resolution(preview.resolution)
      if let change = preview.report.marketplaceGraphChange {
        MarketplaceOutput.changes(change)
      }
      Terminal.updateDifferences(preview.report, paths: location.paths)
    }
    if let conflict = preview.ownershipConflict { throw CoreError.invalidState(conflict) }
    if let review {
      try await applyLifecycle(review, scope: location.scope, bindingProvider: bindings.provider())
    } else if !json {
      previewNotice(changed: preview.report.hasChanges)
    }
  }
}

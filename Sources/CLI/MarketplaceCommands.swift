import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct MarketplaceCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "marketplace", abstract: "Browse team packages and manage their releases.",
    subcommands: [
      RegisterMarketplace.self, ListMarketplaces.self, UnregisterMarketplace.self,
      SearchMarketplace.self, VerifyMarketplace.self, PublishPackage.self,
      InstallMarketPackage.self,
      InstalledPackages.self, OutdatedPackages.self, UpgradeMarketPackage.self,
      RemoveMarketPackage.self, ResolveMarketPackages.self, MarketplaceDependencies.self,
      MarketplaceWhy.self,
    ])
}

struct CatalogOptions: ParsableArguments {
  @Option(help: "Existing team marketplace directory.") var directory: String?
  @Option(help: "Git marketplace repository.") var git: String?
  @Option(help: "Git ref to browse.") var ref: String?
  @Option(help: "Marketplace directory within the Git repository.") var subpath: String?

  @Option(help: "Registered marketplace name.") var catalog: String?

  func directOrigin(anchorDirectory: Bool = false) throws -> MarketplaceOrigin {
    guard catalog == nil else {
      throw ValidationError("Choose a directory or Git repository to register")
    }
    let origin: MarketplaceOrigin
    switch (directory, git) {
    case (let path?, nil) where ref == nil && subpath == nil:
      origin = try MarketplaceOrigin(
        kind: .directory,
        location: anchorDirectory ? URL(fileURLWithPath: path).standardizedFileURL.path : path)
    case (nil, let repository?):
      origin = try MarketplaceOrigin(kind: .git, location: repository, ref: ref, subpath: subpath)
    default:
      throw ValidationError(
        "Specify either --directory or --git; --ref and --subpath require --git")
    }
    return origin
  }

  func registration(in scope: InstallScope) throws -> MarketplaceRegistration {
    if let catalog {
      guard directory == nil, git == nil, ref == nil, subpath == nil else {
        throw ValidationError("--catalog cannot be combined with an explicit marketplace address")
      }
      return try MarketplaceDirectory.lookup(catalog, scope: scope)
    }
    return try MarketplaceRegistration(name: "catalog", origin: directOrigin(anchorDirectory: true))
  }

  var specified: Bool {
    catalog != nil || directory != nil || git != nil || ref != nil || subpath != nil
  }

  func browse(in scope: InstallScope) throws -> MarketplaceCatalog {
    try MarketplaceOperations.browse(registration(in: scope), scope: scope)
  }
}

struct RegisterMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "register", abstract: "Save a named marketplace in this scope.")
  @Argument var name: String
  @OptionGroup var source: CatalogOptions
  @OptionGroup var location: ScopeOptions
  func run() throws {
    try MarketplaceDirectory.register(
      MarketplaceRegistration(name: name, origin: source.directOrigin()), scope: location.scope)
  }
}

struct ListMarketplaces: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List the marketplaces visible in this scope.")
  @OptionGroup var location: ScopeOptions
  func run() throws {
    for entry in try MarketplaceDirectory.list(scope: location.scope) {
      let origin = entry.registration.origin
      let fields = [
        entry.registration.name, entry.scope.rawValue, origin.kind.rawValue, origin.location,
        origin.ref, origin.subpath,
      ]
      Terminal.write(fields.compactMap { $0 }.map(Terminal.line).joined(separator: "  ") + "\n")
    }
  }
}

struct UnregisterMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "unregister", abstract: "Remove a marketplace name from this scope.")
  @Argument var name: String
  @OptionGroup var location: ScopeOptions
  func run() throws { try MarketplaceDirectory.unregister(name, scope: location.scope) }
}

struct SearchMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "search", abstract: "List package releases by name or summary.")
  @OptionGroup var location: ScopeOptions
  @Argument(help: "Optional package name or summary text.") var query: String?
  @OptionGroup var source: CatalogOptions

  func run() throws {
    let releases = try source.browse(in: location.scope).search(query ?? "")
    for release in releases {
      Terminal.write(
        "\(Terminal.line(release.coordinate.package))  \(Terminal.line(release.coordinate.version))  \(Terminal.line(release.summary ?? ""))\n"
      )
    }
    if releases.isEmpty { Terminal.write("No matching packages.\n") }
  }
}

struct VerifyMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "verify", abstract: "Verify the metadata and bundle of every marketplace release.")
  @OptionGroup var location: ScopeOptions
  @OptionGroup var source: CatalogOptions

  func run() throws {
    let catalog = try MarketplaceOperations.verifyCatalog(
      source.registration(in: location.scope), scope: location.scope)
    for release in catalog.releases {
      Terminal.write(
        "\(Terminal.line(release.coordinate.package + "@" + release.coordinate.version))  \(release.archiveDigest)\n"
      )
    }
    Terminal.write("Verified releases: \(catalog.releases.count)\n")
  }
}

struct PublishPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "publish", abstract: "Publish a bundle to a team marketplace directory.")
  @Argument(help: "Verified portable bundle to publish.") var archive: String
  @OptionGroup var source: CatalogOptions
  @OptionGroup var location: ScopeOptions
  @Option(help: "Short description for the catalog.") var summary: String?

  func run() throws {
    let address = try source.registration(in: location.scope).origin
    guard address.kind == .directory else {
      throw ValidationError("Publishing requires a directory marketplace")
    }
    let published = try MarketplaceOperations.publishBundle(
      Data(contentsOf: URL(fileURLWithPath: archive)), to: URL(fileURLWithPath: address.location),
      summary: summary)
    Terminal.write(
      "\(Terminal.line(published.coordinate.package))  \(Terminal.line(published.coordinate.version))  \(published.archiveDigest)\n"
    )
  }
}

struct InstalledPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "installed", abstract: "List this scope's locked marketplace packages.")
  @OptionGroup var location: ScopeOptions

  func run() throws {
    let inspection = try committedMarketplaceInspection(location.scope)
    let pins = inspection.marketplacePackages
    let graph = inspection.marketplaceGraph
    for pin in pins {
      let dependency = pin.dependency
      Terminal.write(
        "\(Terminal.line(dependency.name))  \(Terminal.line(dependency.coordinate.package))  \(Terminal.line(dependency.coordinate.version))  \(pin.archiveDigest)\n"
      )
    }
    if let graph {
      let nodes = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
      for root in graph.roots {
        guard let node = nodes[root.node] else { continue }
        Terminal.write(
          "\(Terminal.line(root.intent.name))  \(Terminal.line(node.coordinate.package))  \(Terminal.line(node.coordinate.version))  \(node.archiveDigest)\n"
        )
      }
    }
    if pins.isEmpty && graph == nil { Terminal.write("No marketplace packages installed.\n") }
  }
}

struct OutdatedPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "outdated", abstract: "Check installed packages for newer releases.")
  @OptionGroup var location: ScopeOptions
  @Argument(help: "Installed dependency name. Omit to check all packages.") var name: String?

  func run() throws {
    let scope = location.scope
    let inspection = try committedMarketplaceInspection(scope)
    let roots = (inspection.marketplaceGraph?.roots ?? []).filter {
      name == nil || name == $0.intent.name
    }
    let pins = inspection.marketplacePackages.filter { name == nil || name == $0.dependency.name }
    if let name, pins.isEmpty && roots.isEmpty { throw MarketplaceError.missingPin(name) }
    for pin in pins {
      let newer = try MarketplaceOperations.availableUpdates(for: pin, scope: scope)
      let latest = newer.first?.coordinate.version ?? "No newer release"
      Terminal.write(
        "\(Terminal.line(pin.dependency.name))  \(Terminal.line(pin.dependency.coordinate.version))  \(Terminal.line(latest))\n"
      )
    }
    for root in roots {
      let alias = root.intent.name
      let report = try MarketplaceOperations.resolve(.upgrade(alias), scope: scope)
      Terminal.write("Root \(Terminal.line(alias))\n")
      MarketplaceOutput.resolution(report, from: [root.node])
    }
    if pins.isEmpty && roots.isEmpty { Terminal.write("No marketplace packages installed.\n") }
  }
}

struct UpgradeMarketPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "upgrade",
    abstract: "Review a newer release using this project's installed selections.")
  @Argument(help: "Installed dependency name.") var name: String
  @OptionGroup var version: MarketplaceVersionOptions
  @OptionGroup var members: MarketplaceMemberOptions
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func run() throws {
    let scope = options.location.scope
    let inspection = try committedMarketplaceInspection(scope)
    let requirement = try version.requirement()
    guard members.agent.isEmpty || !members.member.isEmpty else {
      throw ValidationError("--agent on upgrade requires --member")
    }
    if inspection.marketplaceGraph?.roots.contains(where: { $0.intent.name == name }) == true
      || version.requirementExpression != nil || !members.member.isEmpty
    {
      try options.finishMarketplace(
        .upgrade(name, requirement: requirement, selections: try members.selections(in: scope)),
        bindings: bindings)
      return
    }
    guard let pin = inspection.marketplacePackages.first(where: { $0.dependency.name == name })
    else {
      throw MarketplaceError.missingPin(name)
    }
    let newer = try MarketplaceOperations.availableUpdates(for: pin, scope: scope)
    guard
      let release = newer.first(where: {
        version.packageVersion == nil || $0.coordinate.version == version.packageVersion
      })
    else {
      if let packageVersion = version.packageVersion {
        throw MarketplaceError.releaseNotFound(name + "@" + packageVersion)
      }
      if options.json {
        try Terminal.json(UpdateReport(scope: scope.rawValue, results: []))
      } else {
        Terminal.write("No newer release for \(Terminal.line(name)).\n")
      }
      return
    }
    let verified = try MarketplaceOperations.acquire(release, scope: scope)
    let bundle = try verified.inspectBundle()
    if bundle.package.dependencies != nil {
      try options.finishMarketplace(
        .upgrade(name, requirement: .exact(release.coordinate.version)), bindings: bindings)
      return
    }
    let selections = try bundle.retainedSelections(for: pin, in: inspection)
    guard !selections.isEmpty else {
      throw ValidationError(
        "No installed components match this release. Choose its components with marketplace install."
      )
    }
    let preview = try verified.previewImport(as: name, selections: selections, scope: scope)
    try options.finishImport(preview, bindings: bindings)
  }
}

struct InstallMarketPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "install", abstract: "Preview or apply a marketplace release to this scope.")
  @Argument(help: "Package name in the marketplace.") var package: String
  @OptionGroup var version: MarketplaceVersionOptions
  @Option(help: "Name for this dependency in the declaration. Defaults to its package name.")
  var alias: String?
  @OptionGroup var source: CatalogOptions
  @OptionGroup var members: MarketplaceMemberOptions
  @Option(help: "Root entry ID from bundle inspect. Repeat for several entries.")
  var component: [String] = []
  @Flag(help: "Record a root with no selected native components.") var metadataOnly = false
  @Flag(help: "Replace conflicting instruction content shown by the preview.") var replace = false
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func validate() throws {
    if metadataOnly {
      guard members.agent.isEmpty, members.member.isEmpty, component.isEmpty else {
        throw ValidationError("--metadata-only cannot be combined with component selections")
      }
    } else if members.agent.isEmpty {
      throw ValidationError("Specify --agent or choose --metadata-only")
    }
    if !members.member.isEmpty && !component.isEmpty {
      throw ValidationError("Choose either --component or --member")
    }
    _ = try version.requirement()
  }

  func run() throws {
    let scope = options.location.scope
    let name = alias ?? package
    let registration = try source.registration(in: scope)
    let inspection = try UpdateOperations.inspect(scope: scope)
    try requireCommittedInspection(inspection)
    let existing = inspection.declaration?.marketplaceRoots.first { $0.name == name }
    let requirement = try version.requirement() ?? existing?.requirement
    // Exact leaf pins support upgrading to the newest release. Graph roots retain their constraint.
    let useExactImport =
      existing == nil && version.requirementExpression == nil && !metadataOnly
      && members.member.isEmpty
      && inspection.marketplaceGraph?.nodes.contains(where: { $0.id.package == package }) != true
    let constraint: SourceRequirement
    if let requirement, !useExactImport {
      constraint = requirement
    } else {
      let release = try MarketplaceOperations.browse(registration, scope: scope).select(
        package: package, version: version.packageVersion)
      if useExactImport {
        let verified = try MarketplaceOperations.acquire(release, scope: scope)
        let contents = try verified.inspectBundle()
        if contents.package.dependencies == nil {
          let ids = component.isEmpty ? contents.components.map(\.id) : component
          let selections = ids.map {
            BundleImportSelection(componentID: $0, targets: members.agent)
          }
          let preview = try verified.previewImport(
            as: name, selections: selections, scope: scope, replace: replace)
          try options.finishImport(preview, bindings: bindings)
          return
        }
      }
      constraint = .exact(release.coordinate.version)
    }

    func root(_ selections: [MarketplaceMemberSelection]) throws -> MarketplaceRoot {
      try MarketplaceRoot(
        name: name, catalog: registration.origin, package: package, requirement: constraint,
        selections: selections)
    }
    if metadataOnly {
      try options.finishMarketplace(.install(root([])), bindings: bindings, replace: replace)
    } else if let selected = try members.selections(in: scope) {
      try options.finishMarketplace(.install(root(selected)), bindings: bindings, replace: replace)
    } else {
      let candidate = try MarketplaceOperations.resolve(.install(root([])), scope: scope)
      guard let available = candidate.rootMembers(named: name) else {
        throw ValidationError("The selected release archive is unavailable for component discovery")
      }
      let selected =
        try component.isEmpty
        ? available
        : component.map { id in
          guard let item = available.first(where: { $0.id == id }) else {
            throw ValidationError("Unknown bundle entry: " + Terminal.line(id))
          }
          return item
        }
      let selections = try selected.map {
        try MarketplaceMemberSelection(
          package: package, member: $0.marketplaceKey, targets: members.agent)
      }
      try options.finishMarketplace(
        .install(root(selections)), bindings: bindings, replace: replace
      ) { resolution in
        guard resolution.rootMembers(named: name)?.map(\.id) == available.map(\.id) else {
          throw ValidationError("Available package members changed. Run marketplace install again")
        }
      }
    }
  }
}

struct RemoveMarketPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Preview or remove a package installed in this scope.")
  @Argument(help: "Dependency name from marketplace installed.") var name: String
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func run() throws {
    let scope = options.location.scope
    let inspection = try committedMarketplaceInspection(scope)
    if inspection.marketplaceGraph?.roots.contains(where: { $0.intent.name == name }) == true {
      try options.finishMarketplace(.remove(name), bindings: bindings)
      return
    }
    let request = MarketplaceOperations.removalRequest(for: name)
    let report = try UpdateOperations.preview(request, scope: scope)
    if options.json {
      try Terminal.json(UpdateReport(report))
    } else {
      Terminal.updateDifferences(report, paths: options.location.paths)
    }
    if options.apply {
      _ = try withRecovery {
        try UpdateOperations.withPreparedUpdate(
          request, scope: scope, bindingProvider: bindings.provider()
        ) {
          try $0.apply(ifUnchangedFrom: report.displayedFingerprint)
        }
      }
    } else if !options.json {
      options.previewNotice(changed: report.hasChanges)
    }
  }
}

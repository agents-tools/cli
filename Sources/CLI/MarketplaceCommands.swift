import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct PackageCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "package", abstract: "Manage package dependencies, catalogs and bundles.",
    subcommands: [
      InstallMarketPackage.self, UpgradeMarketPackage.self, RemoveMarketPackage.self,
      InstalledPackages.self, OutdatedPackages.self, ResolveMarketPackages.self,
      MarketplaceDependencies.self, MarketplaceWhy.self, ResolvePendingMarketPackages.self,
      DeployLockedMarketPackages.self, Catalog.self, BundleCommand.self,
    ])

  struct Catalog: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "catalog", abstract: "Manage package release catalogs.",
      subcommands: [
        RegisterMarketplace.self, ListMarketplaces.self, UnregisterMarketplace.self,
        SearchMarketplace.self, VerifyMarketplace.self, PublishPackage.self,
        StageHostedMarketplace.self,
      ])
  }
}

struct CatalogOriginOptions: ParsableArguments {
  @Option(help: "Existing team marketplace directory.") var directory: String?
  @Option(help: "Hosted marketplace HTTPS index URL.") var index: String?
  @Option(help: "Git marketplace repository.") var git: String?
  @Option(help: "Git ref to browse.") var ref: String?
  @Option(help: "Marketplace directory within the Git repository.") var subpath: String?

  var specified: Bool {
    directory != nil || git != nil || index != nil || ref != nil || subpath != nil
  }

  func origin(anchorDirectory: Bool = false) throws -> MarketplaceOrigin {
    let origin: MarketplaceOrigin
    switch (directory, git, index) {
    case (let path?, nil, nil) where ref == nil && subpath == nil:
      origin = try MarketplaceOrigin(
        kind: .directory,
        location: anchorDirectory ? URL(fileURLWithPath: path).standardizedFileURL.path : path)
    case (nil, let repository?, nil):
      origin = try MarketplaceOrigin(kind: .git, location: repository, ref: ref, subpath: subpath)
    case (nil, nil, let address?) where ref == nil && subpath == nil:
      guard let url = URL(string: address) else { throw ValidationError("Invalid index URL") }
      origin = try MarketplaceOrigin(hostedIndex: url)
    default:
      throw ValidationError(
        "Choose one of --directory, --git and --index. --ref and --subpath require --git.")
    }
    return origin
  }
}

struct CatalogOptions: ParsableArguments {
  @Option(help: "Registered catalog name.") var catalog: String?
  @OptionGroup var explicit: CatalogOriginOptions

  var specified: Bool { catalog != nil || explicit.specified }

  func validateSelection() throws {
    if catalog != nil {
      if explicit.specified {
        throw ValidationError("--catalog cannot be combined with an explicit catalog address")
      }
    } else {
      _ = try explicit.origin()
    }
  }

  func registration(in scope: InstallScope) throws -> MarketplaceRegistration {
    if let catalog { return try MarketplaceDirectory.lookup(catalog, scope: scope) }
    return try MarketplaceRegistration(
      name: "catalog", origin: explicit.origin(anchorDirectory: true))
  }
}

struct HostedAccessOptions: ParsableArguments {
  @Option(
    help:
      "Bind a user-registered catalog to a bearer-token environment variable as NAME=VARIABLE. Repeat for multiple catalogs."
  )
  var tokenEnv: [String] = []
  @Option(help: "Trusted HTTPS download origin for archive redirects. Repeat for multiple origins.")
  var downloadOrigin: [String] = []

  func access() throws -> HostedMarketplaceAccess? {
    guard !tokenEnv.isEmpty || !downloadOrigin.isEmpty else { return nil }
    var tokens: [URL: String] = [:]
    for binding in tokenEnv {
      let fields = binding.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      guard fields.count == 2, !fields[0].isEmpty, !fields[1].isEmpty else {
        throw ValidationError(
          "--token-env expects a user catalog name and variable as NAME=VARIABLE")
      }
      let catalog = try MarketplaceDirectory.lookup(String(fields[0]), scope: .user)
      guard let index = catalog.origin.hostedIndex else {
        throw ValidationError("--token-env requires a user-registered HTTPS index")
      }
      guard tokens[index] == nil else {
        throw ValidationError("Supply only one token binding per HTTPS index")
      }
      guard let value = ProcessInfo.processInfo.environment[String(fields[1])], !value.isEmpty
      else {
        throw ValidationError("The specified token environment variable is empty or unset")
      }
      tokens[index] = value
    }
    let origins = try downloadOrigin.map { address in
      guard let url = URL(string: address) else { throw ValidationError("Invalid download origin") }
      return url
    }
    return try HostedMarketplaceAccess(trustedDownloadOrigins: origins) { [tokens] in tokens[$0] }
  }
}

struct RegisterMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "add", abstract: "Save a named marketplace in this scope.")
  @Argument var name: String
  @OptionGroup var source: CatalogOriginOptions
  @OptionGroup var location: ScopeOptions

  func validate() throws { _ = try source.origin() }

  func run() throws {
    try MarketplaceDirectory.register(
      MarketplaceRegistration(name: name, origin: source.origin()), scope: location.scope)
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
    commandName: "remove", abstract: "Remove a marketplace name from this scope.")
  @Argument var name: String
  @OptionGroup var location: ScopeOptions
  func run() throws { try MarketplaceDirectory.unregister(name, scope: location.scope) }
}

struct SearchMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "search", abstract: "List package releases by name or summary.")
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var location: ScopeOptions
  @Argument(help: "Optional package name or summary text.") var query: String?
  @OptionGroup var source: CatalogOptions

  func validate() throws { try source.validateSelection() }

  func run() throws {
    let catalog = try MarketplaceOperations.browse(
      source.registration(in: location.scope), scope: location.scope, hostedAccess: hosted.access())
    let releases = catalog.search(query ?? "")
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
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var location: ScopeOptions
  @OptionGroup var source: CatalogOptions

  func validate() throws { try source.validateSelection() }

  func run() throws {
    let catalog = try MarketplaceOperations.verifyCatalog(
      source.registration(in: location.scope), scope: location.scope, hostedAccess: hosted.access())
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
  @Option(help: "Local catalog directory.") var directory: String?
  @Option(help: "Registered local catalog name.") var catalog: String?
  @OptionGroup var location: ScopeOptions
  @Option(help: "Short description for the catalog.") var summary: String?

  func validate() throws {
    guard (directory != nil) != (catalog != nil) else {
      throw ValidationError("Choose either --directory or --catalog")
    }
    if let directory { _ = try MarketplaceOrigin(kind: .directory, location: directory) }
  }

  func run() throws {
    let destination: URL
    if let catalog {
      let address = try MarketplaceDirectory.lookup(catalog, scope: location.scope).origin
      guard address.kind == .directory else {
        throw ValidationError("Publishing requires a directory catalog")
      }
      destination = URL(fileURLWithPath: address.location)
    } else if let directory {
      destination = URL(fileURLWithPath: directory)
    } else {
      throw ValidationError("Choose either --directory or --catalog")
    }
    let published = try MarketplaceOperations.publishBundle(
      Data(contentsOf: URL(fileURLWithPath: archive)), to: destination,
      summary: summary, scope: location.scope)
    Terminal.write(
      "\(Terminal.line(published.coordinate.package))  \(Terminal.line(published.coordinate.version))  \(published.archiveDigest)\n"
    )
  }
}

struct StageHostedMarketplace: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "stage", abstract: "Add a verified bundle to a local HTTPS marketplace export.")
  @Argument(help: "Portable bundle file.") var archive: String
  @Option(help: "Local static hosting directory.") var directory: String
  @Option(help: "Short description for the catalog.") var summary: String?

  func run() throws {
    let package = try AuthorPackageOperations.readArchive(at: URL(fileURLWithPath: archive))
    let index = try MarketplaceOperations.exportHostedBundle(
      package.archive, to: URL(fileURLWithPath: directory), summary: summary)
    Terminal.write(Terminal.line(index.path) + "\n")
  }
}

struct InstalledPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List this scope's locked marketplace packages.")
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
    if let pending = inspection.pendingMarketplaceDeployment {
      Terminal.write("Awaiting deployment: " + pending.digest + "\n")
      if let desired = pending.graph {
        MarketplaceOutput.roots(desired.roots)
        for node in desired.nodes {
          Terminal.write(
            "  " + Terminal.line(node.id.description) + "  " + node.coordinate.version + "\n")
        }
      } else {
        Terminal.write("  Remove all marketplace roots.\n")
      }
    }
  }
}

struct OutdatedPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "outdated", abstract: "Check installed packages for newer releases.")
  @OptionGroup var hosted: HostedAccessOptions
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
      let report = try MarketplaceOperations.resolve(
        .upgrade(alias), scope: scope, hostedAccess: hosted.access())
      Terminal.write("Root \(Terminal.line(alias))\n")
      MarketplaceOutput.resolution(report, from: [root.node])
    }
    if pins.isEmpty && roots.isEmpty { Terminal.write("No marketplace packages installed.\n") }
  }
}

struct UpgradeMarketPackage: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "upgrade",
    abstract: "Review a newer release using this project's installed selections.")
  @Argument(help: "Installed dependency name.") var name: String
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var version: MarketplaceVersionOptions
  @OptionGroup var members: MarketplaceMemberOptions
  @Flag(help: "Save the resolution and selected recipients for later deployment.") var lockOnly =
    false
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func validate() throws {
    _ = try version.requirement()
    try bindings.validateDeployment(lockOnly: lockOnly)
  }

  func run() async throws {
    let scope = options.location.scope
    let inspection = try committedMarketplaceInspection(scope)
    let requirement = try version.requirement()
    guard members.agent.isEmpty || !members.member.isEmpty else {
      throw ValidationError("--agent on upgrade requires --member")
    }
    if lockOnly
      || inspection.marketplaceGraph?.roots.contains(where: { $0.intent.name == name }) == true
      || version.requirementExpression != nil || !members.member.isEmpty
    {
      try await options.finishMarketplace(
        .upgrade(name, requirement: requirement, selections: try members.selections(in: scope)),
        bindings: bindings, lockOnly: lockOnly, hostedAccess: hosted.access())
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
      try await options.finishMarketplace(
        .upgrade(name, requirement: .exact(release.coordinate.version)), bindings: bindings,
        hostedAccess: hosted.access())
      return
    }
    let selections = try bundle.retainedSelections(for: pin, in: inspection)
    guard !selections.isEmpty else {
      throw ValidationError(
        "No installed components match this release. Choose its components with agents package install."
      )
    }
    if options.apply {
      let review = try verified.previewImportLifecycle(
        as: name, selections: selections, intent: .update, scope: scope)
      try await options.applyImport(review, bindings: bindings)
    } else {
      try options.showImport(verified.previewImport(as: name, selections: selections, scope: scope))
    }
  }
}

struct InstallMarketPackage: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "install", abstract: "Preview or apply a marketplace release to this scope.")
  @Argument(help: "Package name in the marketplace.") var package: String
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var version: MarketplaceVersionOptions
  @Option(help: "Name for this dependency in the declaration. Defaults to its package name.")
  var alias: String?
  @OptionGroup var source: CatalogOptions
  @OptionGroup var members: MarketplaceMemberOptions
  @Option(help: "Root entry ID from package bundle inspect. Repeat for several entries.")
  var component: [String] = []
  @Flag(help: "Record a root with no selected native components.") var metadataOnly = false
  @Flag(help: "Replace conflicting instruction content shown by the preview.") var replace = false
  @Flag(help: "Save the resolution and selected recipients for later deployment.") var lockOnly =
    false
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func validate() throws {
    try source.validateSelection()
    try bindings.validateDeployment(lockOnly: lockOnly)
    if lockOnly && replace { throw ValidationError("--replace applies during deployment") }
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

  func run() async throws {
    let scope = options.location.scope
    let name = alias ?? package
    let registration = try source.registration(in: scope)
    let access = try hosted.access()
    let inspection = try UpdateOperations.inspect(scope: scope)
    try requireCommittedInspection(inspection)
    let existing = inspection.declaration?.marketplaceRoots.first { $0.name == name }
    let requirement = try version.requirement() ?? existing?.requirement
    // Exact leaf pins support upgrading to the newest release. Graph roots retain their constraint.
    let useExactImport =
      registration.origin.kind != .hosted && existing == nil && version.requirementExpression == nil
      && !metadataOnly && !lockOnly
      && members.member.isEmpty
      && inspection.marketplaceGraph?.nodes.contains(where: { $0.id.package == package }) != true
    let constraint: SourceRequirement
    if let requirement, !useExactImport {
      constraint = requirement
    } else {
      let release = try MarketplaceOperations.browse(
        registration, scope: scope, hostedAccess: access
      ).select(
        package: package, version: version.packageVersion)
      if useExactImport {
        let verified = try MarketplaceOperations.acquire(release, scope: scope)
        let contents = try verified.inspectBundle()
        if contents.package.dependencies == nil {
          let ids = component.isEmpty ? contents.components.map(\.id) : component
          let selections = ids.map {
            BundleImportSelection(componentID: $0, targets: members.agent)
          }
          if options.apply {
            let review = try verified.previewImportLifecycle(
              as: name, selections: selections, intent: .install, scope: scope, replace: replace)
            try await options.applyImport(review, bindings: bindings)
          } else {
            try options.showImport(
              verified.previewImport(
                as: name, selections: selections, scope: scope, replace: replace))
          }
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
      try await options.finishMarketplace(
        .install(root([])), bindings: bindings, replace: replace, lockOnly: lockOnly,
        hostedAccess: access)
    } else if let selected = try members.selections(in: scope) {
      try await options.finishMarketplace(
        .install(root(selected)), bindings: bindings, replace: replace, lockOnly: lockOnly,
        hostedAccess: access)
    } else {
      let discovery = try MarketplaceResolutionRequest.install(root([]))
      let candidate: MarketplaceResolution
      if lockOnly {
        candidate = try MarketplaceOperations.previewLockOnly(
          discovery, scope: scope, hostedAccess: access
        ).resolution
      } else {
        candidate = try MarketplaceOperations.resolve(discovery, scope: scope, hostedAccess: access)
      }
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
      try await options.finishMarketplace(
        .install(root(selections)), bindings: bindings, replace: replace, lockOnly: lockOnly,
        hostedAccess: access
      ) { resolution in
        guard resolution.rootMembers(named: name)?.map(\.id) == available.map(\.id) else {
          throw ValidationError(
            "Available package members changed. Run agents package install again")
        }
      }
    }
  }
}

struct RemoveMarketPackage: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Preview or remove a package installed in this scope.")
  @Argument(help: "Dependency name from package list.") var name: String
  @Flag(help: "Save the resolution and selected recipients for later deployment.") var lockOnly =
    false
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func validate() throws {
    try bindings.validateDeployment(lockOnly: lockOnly)
  }

  func run() async throws {
    let scope = options.location.scope
    let inspection = try committedMarketplaceInspection(scope)
    if lockOnly
      || inspection.marketplaceGraph?.roots.contains(where: { $0.intent.name == name }) == true
    {
      try await options.finishMarketplace(
        .remove(name), bindings: bindings, lockOnly: lockOnly, hostedAccess: hosted.access())
      return
    }
    let request = MarketplaceOperations.removalRequest(for: name)
    if options.apply {
      let review = try UpdateOperations.previewLifecycle(request, intent: .uninstall, scope: scope)
      Terminal.updateDifferences(review.report, paths: options.location.paths)
      try await applyLifecycle(review, scope: scope, bindingProvider: bindings.provider())
    } else {
      let report = try UpdateOperations.preview(request, scope: scope)
      if options.json {
        try Terminal.json(UpdateReport(report))
      } else {
        Terminal.updateDifferences(report, paths: options.location.paths)
        options.previewNotice(changed: report.hasChanges)
      }
    }
  }
}

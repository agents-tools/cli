import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct MarketplaceCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "marketplace", abstract: "Browse team packages and manage their releases.",
    subcommands: [
      RegisterMarketplace.self, ListMarketplaces.self, UnregisterMarketplace.self,
      SearchMarketplace.self, PublishPackage.self, InstallMarketPackage.self,
      InstalledPackages.self, OutdatedPackages.self, UpgradeMarketPackage.self,
      RemoveMarketPackage.self,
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
    let pins = try MarketplaceOperations.installed(scope: location.scope)
    for pin in pins {
      let dependency = pin.dependency
      Terminal.write(
        "\(Terminal.line(dependency.name))  \(Terminal.line(dependency.coordinate.package))  \(Terminal.line(dependency.coordinate.version))  \(pin.archiveDigest)\n"
      )
    }
    if pins.isEmpty { Terminal.write("No marketplace packages installed.\n") }
  }
}

struct OutdatedPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "outdated", abstract: "Check installed packages for newer releases.")
  @OptionGroup var location: ScopeOptions
  @Argument(help: "Installed dependency name. Omit to check all packages.") var name: String?

  func run() throws {
    let installed = try MarketplaceOperations.installed(scope: location.scope)
    let pins = installed.filter { name == nil || name == $0.dependency.name }
    if let name, pins.isEmpty { throw MarketplaceError.missingPin(name) }
    for pin in pins {
      let newer = try MarketplaceOperations.availableUpdates(for: pin, scope: location.scope)
      let latest = newer.first?.coordinate.version ?? "No newer release"
      Terminal.write(
        "\(Terminal.line(pin.dependency.name))  \(Terminal.line(pin.dependency.coordinate.version))  \(Terminal.line(latest))\n"
      )
    }
    if pins.isEmpty { Terminal.write("No marketplace packages installed.\n") }
  }
}

struct UpgradeMarketPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "upgrade",
    abstract: "Review a newer release using this project's installed selections.")
  @Argument(help: "Installed dependency name.") var name: String
  @Option(help: "Newer release to select. Defaults to the newest available version.")
  var packageVersion: String?
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func run() throws {
    let scope = options.location.scope
    let inspection = try UpdateOperations.inspect(scope: scope)
    try requireCommittedInspection(inspection)
    guard let pin = inspection.marketplacePackages.first(where: { $0.dependency.name == name })
    else {
      throw MarketplaceError.missingPin(name)
    }
    let newer = try MarketplaceOperations.availableUpdates(for: pin, scope: scope)
    guard
      let release = newer.first(where: {
        packageVersion == nil || $0.coordinate.version == packageVersion
      })
    else {
      if let packageVersion { throw MarketplaceError.releaseNotFound(name + "@" + packageVersion) }
      if options.json {
        try Terminal.json(UpdateReport(scope: scope.rawValue, results: []))
      } else {
        Terminal.write("No newer release for \(Terminal.line(name)).\n")
      }
      return
    }
    let verified = try MarketplaceOperations.acquire(release, scope: scope)
    let selections = try verified.inspectBundle().retainedSelections(for: pin, in: inspection)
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
  @Option(help: "Exact release. Omit to select the latest version.") var packageVersion: String?
  @Option(help: "Name for this dependency in the declaration. Defaults to its package name.")
  var alias: String?
  @OptionGroup var source: CatalogOptions
  @OptionGroup var installation: BundleInstallOptions

  func run() throws {
    let scope = installation.options.location.scope
    let release = try source.browse(in: scope).select(package: package, version: packageVersion)
    let verified = try MarketplaceOperations.acquire(release, scope: scope)
    let contents = try verified.inspectBundle()
    let preview = try verified.previewImport(
      as: alias ?? package, selections: installation.selections(in: contents),
      scope: installation.options.location.scope, replace: installation.replace)
    try installation.finish(preview)
  }
}

struct RemoveMarketPackage: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Preview or remove a package installed in this scope.")
  @Argument(help: "Dependency name from marketplace installed.") var name: String
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions

  func run() throws {
    let request = MarketplaceOperations.removalRequest(for: name)
    let scope = options.location.scope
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

import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct MarketplacePendingReport: Encodable {
  let schemaVersion = 1
  let resolution: MarketplaceResolutionReport
  let pendingDigest: String
  let changed: Bool
  let policyFindings: [CheckItem]

  init(_ preview: MarketplaceLockPreview) {
    resolution = MarketplaceResolutionReport(preview.resolution, scope: preview.report.scope)
    pendingDigest = preview.report.pendingDeployment.digest
    changed = preview.report.hasChanges
    policyFindings = preview.report.organizationPolicy?.findings.map(CheckItem.init) ?? []
  }
}

struct ResolvePendingMarketPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "lock", abstract: "Resolve the package declaration for a later offline deployment."
  )
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var options: UpdateOptions

  func run() throws { try options.finishPendingLock(.reconcile, hostedAccess: hosted.access()) }
}

extension UpdateOptions {
  func finishPendingLock(
    _ request: MarketplaceResolutionRequest, hostedAccess: HostedMarketplaceAccess? = nil,
    checking check: (MarketplaceResolution) throws -> Void = { _ in }
  ) throws {
    let preview = try MarketplaceOperations.previewLockOnly(
      request, scope: location.scope, hostedAccess: hostedAccess)
    try check(preview.resolution)
    if json {
      try Terminal.json(MarketplacePendingReport(preview))
    } else {
      MarketplaceOutput.resolution(preview.resolution)
      if let change = preview.report.marketplaceGraphChange { MarketplaceOutput.changes(change) }
      for finding in preview.report.organizationPolicy?.findings ?? [] {
        Terminal.write(Terminal.line(finding.message) + "\n")
      }
      Terminal.write("Pending deployment: " + preview.report.pendingDeployment.digest + "\n")
    }
    if apply {
      _ = try MarketplaceOperations.writeLockOnly(preview)
    } else if !json {
      previewNotice(changed: preview.report.hasChanges)
    }
  }
}

struct DeployLockedMarketPackages: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "deploy", abstract: "Deploy the selected recipients from the pending lock.")
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions
  @Flag(help: "Replace conflicting instruction content shown by the preview.") var replace = false

  func run() throws {
    let preview = try MarketplaceOperations.previewFrozenDeployment(
      scope: options.location.scope, replace: replace)
    if options.json {
      try Terminal.json(UpdateReport(preview.report))
    } else {
      Terminal.updateDifferences(preview.report, paths: options.location.paths)
    }
    if let conflict = preview.ownershipConflict { throw CoreError.invalidState(conflict) }
    if options.apply {
      _ = try MarketplaceOperations.deployFrozen(preview, bindingProvider: bindings.provider())
    } else if !options.json {
      options.previewNotice(changed: preview.report.hasChanges)
    }
  }
}

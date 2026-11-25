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

struct ResolvePendingMarketPackages: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "lock", abstract: "Resolve the package declaration for a later offline deployment."
  )
  @OptionGroup var hosted: HostedAccessOptions
  @OptionGroup var options: UpdateOptions

  func run() async throws {
    try await options.finishPendingLock(.reconcile, hostedAccess: hosted.access())
  }
}

extension UpdateOptions {
  func finishPendingLock(
    _ request: MarketplaceResolutionRequest, hostedAccess: HostedMarketplaceAccess? = nil,
    checking check: (MarketplaceResolution) throws -> Void = { _ in }
  ) async throws {
    let review =
      try apply
      ? MarketplaceOperations.previewLockOnlyLifecycle(
        request, intent: request.lifecycleIntent, scope: location.scope, hostedAccess: hostedAccess)
      : nil
    let preview =
      try review?.report
      ?? MarketplaceOperations.previewLockOnly(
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
    if let review {
      try await applyLifecycle(review, scope: location.scope)
    } else if !json {
      previewNotice(changed: preview.report.hasChanges)
    }
  }
}

struct DeployLockedMarketPackages: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "deploy", abstract: "Deploy the selected recipients from the pending lock.")
  @OptionGroup var options: UpdateOptions
  @OptionGroup var bindings: BindingOptions
  @Flag(help: "Replace conflicting instruction content shown by the preview.") var replace = false

  func run() async throws {
    let scope = options.location.scope
    if options.apply {
      let review = try MarketplaceOperations.previewFrozenLifecycle(
        intent: .install, scope: scope, replace: replace)
      Terminal.updateDifferences(review.report, paths: options.location.paths)
      if let conflict = review.ownershipConflict { throw CoreError.invalidState(conflict) }
      try await applyLifecycle(review, scope: scope, bindingProvider: bindings.provider())
    } else {
      let preview = try MarketplaceOperations.previewFrozenDeployment(
        scope: scope, replace: replace)
      if options.json {
        try Terminal.json(UpdateReport(preview.report))
      } else {
        Terminal.updateDifferences(preview.report, paths: options.location.paths)
      }
      if let conflict = preview.ownershipConflict { throw CoreError.invalidState(conflict) }
      if !options.json {
        options.previewNotice(changed: preview.report.hasChanges)
      }
    }
  }
}

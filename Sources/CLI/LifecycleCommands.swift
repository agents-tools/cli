import AgentsCore
import AgentsInstructions
import AgentsSkills
import AgentsUpdates
import ArgumentParser
import Foundation

struct Install: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "install",
    abstract: "Restore all components using exact pins and recipients from the lock.")

  @OptionGroup var location: ScopeOptions
  @OptionGroup var bindings: BindingOptions
  @Flag(help: "Preview restoration and stale deployment cleanup without writing.") var dryRun =
    false
  @Flag(
    name: .customLong("sync-plugins"),
    help: "Synchronize vendor plugins after restoration. With --dry-run, preview both steps.")
  var syncPlugins = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() async throws {
    if dryRun {
      let report = try UpdateOperations.preview(
        UpdateRequest(operation: .restore), scope: location.scope)
      let plugins = try await vendorPlugins(apply: false)
      if json {
        var output = InstallReport(preview: report)
        output.plugins = plugins?.results
        try Terminal.json(output)
      } else {
        let paths = location.paths
        Terminal.instructionNotes(report.instructions)
        for skill in report.plannedSkills {
          Terminal.write(
            "Would restore skill \(Terminal.line(skill.name)) for \(skill.agent) (\(skill.mode)) at \(paths.path(skill.path)).\n"
          )
        }
        for target in report.instructions.targets where target.changed && target.after != nil {
          Terminal.write("Would restore instructions in \(paths.path(target.url.path)).\n")
        }
        Terminal.componentChanges(report.activeComponents, paths: paths, applied: false)
        Terminal.cleanup(report, paths: paths, applied: false)
        if let plugins {
          HostPluginFormatting(paths: paths).printResults(plugins.results, applied: false)
        }
        Terminal.write("Preview only. Run again without --dry-run to apply.\n")
      }
      return
    }
    let review = try previewAfterRecovery(scope: location.scope) {
      try UpdateOperations.previewLifecycle(
        UpdateRequest(operation: .restore), intent: .install, scope: location.scope)
    }
    try await applyLifecycle(
      review, scope: location.scope, bindingProvider: bindings.provider(), json: json,
      completed: finish)
  }

  private func vendorPlugins(apply: Bool) async throws -> HostPluginSyncReport? {
    guard syncPlugins else { return nil }
    let results = try await HostPluginExecutor.sync(
      scope: location.scope, apply: apply, vendorOnly: true)
    return HostPluginSyncReport(scope: location.scope, applied: apply, results: results)
  }

  private func finish(_ result: UpdateApplyResult, _ lifecycle: PackageLifecycleReport?)
    async throws
  {
    // The lifecycle also reports committed results on interruption or pending recovery.
    let plugins: HostPluginSyncReport?
    if lifecycle?.interrupted == true || lifecycle?.recoveryPending == true {
      plugins = nil
    } else {
      do {
        plugins = try await vendorPlugins(apply: true)
      } catch {
        Terminal.notice("Static installation succeeded. Vendor plugin synchronization failed.")
        throw error
      }
    }
    if json {
      var output = InstallReport(result, lifecycle: lifecycle)
      output.plugins = plugins?.results
      try Terminal.json(output)
    } else {
      Terminal.instructionNotes(result.report.instructions)
      if result.installedSkills.isEmpty {
        Terminal.write("No locked skills to restore.\n")
      } else {
        Terminal.installed(result.installedSkills)
      }
      if result.report.instructions.targets.isEmpty {
        Terminal.write("No locked instruction targets to restore.\n")
      } else {
        for target in result.report.instructions.targets where target.changed {
          if target.after == nil {
            Terminal.instructionCompletion(target, paths: location.paths)
          } else {
            Terminal.write("Restored instructions in \(location.paths.path(target.url.path)).\n")
          }
        }
      }
      Terminal.componentChanges(
        result.report.activeComponents, paths: location.paths, applied: true)
      Terminal.cleanup(result.report, paths: location.paths, applied: true)
      if let plugins {
        HostPluginFormatting(paths: location.paths).printResults(plugins.results, applied: true)
        if !plugins.ok {
          Terminal.write("Static installation succeeded. Vendor plugin synchronization failed.\n")
        }
      }
    }
    if plugins?.ok == false { throw ExitCode.failure }
  }
}

extension CombinedUpdateReport {
  fileprivate var activeComponents: [ComponentUpdateChange] {
    components.filter { change in
      !pruned.contains {
        $0.path == change.path && $0.kind == change.kind && $0.name == change.name
      }
    }
  }
}

extension Terminal {
  static func cleanup(_ report: CombinedUpdateReport, paths: HumanPaths, applied: Bool) {
    for item in report.pruned {
      let verb = applied ? "Pruned" : "Would prune"
      write("\(verb) stale \(line(item.kind)) \(line(item.name)) (\(paths.path(item.path))).\n")
    }
    for item in report.driftedOrphans {
      let verb = applied ? "Kept" : "Would keep"
      write(
        "\(verb) modified orphan \(line(item.kind)) \(line(item.name)) (\(paths.path(item.path))).\n"
      )
    }
  }
}

struct UpdateOptions: ParsableArguments {
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Show differences, then replace installations and update the lock.") var apply = false
  @Flag(help: "Print the versioned JSON preview; cannot be used with --apply.") var json = false

  func validate() throws {
    if json && apply { throw ValidationError("--json is for previews; remove --apply or --json") }
  }

  func previewNotice(changed: Bool) {
    if !apply && changed {
      Terminal.write("Preview only. Run again with --apply to write these changes.\n")
    }
  }
}

struct Update: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "update",
    abstract: "Preview or apply updates to all declared components.")
  @OptionGroup var options: UpdateOptions
  @OptionGroup var writing: ComponentWriteOptions

  func run() async throws {
    let scope = options.location.scope
    let paths = options.location.paths
    if options.apply {
      let review = try previewAfterRecovery(scope: scope) {
        try UpdateOperations.previewLifecycle(writing.request(), intent: .update, scope: scope)
      }
      if review.ownershipConflict == nil {
        Terminal.updateDifferences(review.report, paths: paths)
      }
      try await applyLifecycle(review, scope: scope, bindingProvider: writing.bindings.provider()) {
        receipt, _ in
        Terminal.cleanup(receipt.report, paths: paths, applied: true)
        Terminal.updatedSkills(
          receipt.report.skills, keptPaths: Set(receipt.report.driftedOrphans.map(\.path)))
        Terminal.updatedInstructions(receipt.report.instructions, paths: paths)
        Terminal.componentChanges(receipt.report.activeComponents, paths: paths, applied: true)
        Terminal.promptReminder(receipt.report.instructions.changedPrompts)
      }
    } else {
      let report = try UpdateOperations.preview(writing.request(), scope: options.location.scope)
      if options.json {
        try Terminal.json(UpdateReport(report))
      } else {
        Terminal.updateDifferences(report, paths: paths)
        Terminal.cleanup(report, paths: paths, applied: false)
        options.previewNotice(changed: report.hasChanges && report.instructions.conflicts.isEmpty)
      }
    }
  }
}

struct UpdateSkills: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "update", abstract: "Preview or apply updates to selected or all declared skills.")
  @Argument(help: "Limit the update to these skill names.") var names: [String] = []
  @OptionGroup var options: UpdateOptions

  func run() async throws {
    let scope = options.location.scope
    if options.apply {
      let review = try previewAfterRecovery(scope: scope) {
        try UpdateOperations.previewLifecycle(
          UpdateRequest(kinds: [.skills], names: names), intent: .update, scope: scope)
      }
      if review.ownershipConflict == nil {
        Terminal.differences(review.report.skills, paths: options.location.paths)
      }
      try await applyLifecycle(review, scope: scope) { receipt, _ in
        Terminal.updatedSkills(receipt.report.skills)
      }
      return
    }

    let skills = try SkillOperations.updateInstalled(scope: scope, skillNames: names)
    if options.json {
      try Terminal.json(UpdateReport(scope: scope.rawValue, results: skills))
    } else {
      Terminal.differences(skills, paths: options.location.paths)
      options.previewNotice(changed: skills.contains(where: \.changed))
    }
  }
}

struct Doctor: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "doctor",
    abstract: "Check workspace state or inspect source credentials.",
    discussion: """
      The --agent filter limits workspace skill installation and governance checks.
      Instructions are audited across the scope's physical targets.

      Use --source or --host for source credentials. Inspection is offline unless
      --validate is passed with --source.
      """
  )
  @Option(help: ScopeOptions.help, transform: parseScope)
  var scope: InstallScope?
  @Option(
    help: ArgumentHelp("Inspect credentials for an install selector.", valueName: "selector"))
  var source: String?
  @Option(
    help: ArgumentHelp(
      "Inspect host-wide credentials. The default port is 443.", valueName: "host[:port]"),
    transform: SourceCredentialDiagnostics.parseAuthority)
  var host: SourceAuthority?
  @Flag(name: .customLong("validate"), help: "Validate at the source's authorized endpoint.")
  var validateCredential = false
  @OptionGroup var agents: AgentOptions
  @Option(
    name: .long, parsing: .upToNextOption,
    help: "Audit these project directories read-only. Repeat for several.")
  var root: [String] = []
  @Flag(help: "Fail CI for missing, changed, or stale managed deployments.") var ci = false
  @Flag(help: "Require a readable organization source policy in the audit.")
  var requireOrganizationPolicy = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    if source != nil && host != nil {
      throw ValidationError("Choose either --source or --host")
    }
    if validateCredential && source == nil {
      throw ValidationError("--validate requires --source")
    }
    if source != nil || host != nil {
      guard agents.agent.isEmpty, root.isEmpty, !ci, !requireOrganizationPolicy else {
        throw ValidationError("--source and --host cannot be combined with workspace audit options")
      }
    }
    if host != nil && scope != nil {
      throw ValidationError("--scope is available for workspace and --source diagnostics")
    }
    if !root.isEmpty && scope == .user {
      throw ValidationError("--root audits projects; use --scope project or omit --root")
    }
  }

  func run() throws {
    let scope = scope ?? .project
    if source != nil || host != nil {
      return try SourceCredentialDiagnostics.run(
        source: source, host: host, scope: scope, validate: validateCredential, json: json)
    }
    let environment = RuntimeEnvironment()
    let directories = root.isEmpty ? [environment.projectDirectory.path] : root
    var reports: [DoctorRoot] = []
    for directory in directories {
      let project = URL(fileURLWithPath: directory, relativeTo: environment.projectDirectory)
        .standardizedFileURL
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: project.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        throw CoreError.notFound("project directory \(project.path); provide an existing --root")
      }
      let runtime = RuntimeEnvironment(
        projectDirectory: project, homeDirectory: environment.homeDirectory,
        environment: environment.environment)
      let report = try SkillOperations.doctor(
        scope: scope, agents: agents.recipients,
        environment: runtime)
      let instructions = try InstructionOperations.doctor(
        scope: scope, environment: runtime)
      let inventory = try UpdateOperations.inspect(scope: scope, environment: runtime)
      let pendingRecovery =
        inventory.recovery.pending
        || report.checks.contains {
          ["pending-recovery", "unresolved-transaction"].contains($0.id)
        }
        || instructions.diagnostics.contains {
          $0.kind == .pendingRecovery || $0.kind == .unresolvedTransaction
        }
      let governance: SkillGovernanceReport?
      let governanceChecks: [CheckItem]
      if pendingRecovery {
        governance = nil
        governanceChecks = []
      } else {
        do {
          governance = try SkillGovernance.inspect(
            scope: scope, agents: agents.recipients, environment: runtime)
          governanceChecks = []
        } catch {
          governance = nil
          governanceChecks = [
            CheckItem(
              kind: "governance", id: "governance-unavailable", status: "warning",
              message: String(describing: error), path: nil)
          ]
        }
      }
      let policyChecks: [CheckItem]
      if inventory.recovery.pending {
        policyChecks = []
      } else {
        do {
          let hasSelection =
            runtime.userOrganizationPolicy != nil
            || (scope == .project && runtime.projectOrganizationPolicy != nil)
          var checks: [CheckItem]
          var loadedGovernance = false
          if hasSelection {
            let audit = try OrganizationPolicyOperations.audit(
              scope: scope, environment: runtime)
            loadedGovernance = audit.organization.policies.contains { $0.outcome == .loaded }
            var findings = audit.organization.findings
            for finding in audit.pendingMarketplacePolicy?.findings ?? []
            where !findings.contains(finding) {
              findings.append(finding)
            }
            checks =
              audit.sourceViolations.map(CheckItem.init)
              + findings.map(CheckItem.init)
          } else {
            let audit = try SourcePolicyOperations.audit(
              scope: scope, environment: runtime)
            checks = audit.violations.map(CheckItem.init)
          }
          if requireOrganizationPolicy && !loadedGovernance {
            let layers = try SourcePolicyOperations.inspect(
              scope: scope, environment: runtime
            ).effective.layers
            if !layers.contains(where: { $0.scope == .organization }) {
              checks.append(
                CheckItem(
                  kind: "sourcePolicy", id: "missingOrganizationPolicy",
                  status: "error", message: "Select a readable organization policy.", path: nil))
            }
          }
          policyChecks = checks
        } catch {
          policyChecks = [
            CheckItem(
              kind: "sourcePolicy", id: "auditUnavailable", status: "error",
              message: String(describing: error), path: nil)
          ]
        }
      }
      reports.append(
        DoctorRoot(
          root: scope == .user ? environment.homeDirectory.path : project.path,
          scope: scope.rawValue, report: report, instructions: instructions,
          environment: runtime, inventory: inventory, policyChecks: policyChecks,
          governance: governance, governanceChecks: governanceChecks, ci: ci))
    }
    let report = DoctorOutput(roots: reports)
    if json {
      try Terminal.json(report)
    } else {
      let paths = HumanPaths(scope: scope)
      for root in reports {
        Terminal.write("\(paths.path(root.root)) (\(root.scope))\n")
        if root.checks.isEmpty { Terminal.write("  No problems found.\n") }
        for check in root.checks {
          let path = check.path.map { " (\(paths.path($0)))" } ?? ""
          Terminal.write(
            "  \(check.kind) \(check.status): \(Terminal.line(check.message))\(path)\n")
        }
      }
    }
    if !report.ok { throw ExitCode.failure }
  }
}

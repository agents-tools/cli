import AgentsCore
import AgentsInstructions
import AgentsSkills
import AgentsUpdates
import Foundation

// These DTOs own the CLI schema independently of core's Codable representations.
struct InstalledListReport: Encodable {
  let schemaVersion = 1
  let kind = "installed"
  let scope: String
  let skills: [InstalledItem]

  init(scope: String, skills: [InstalledSkill]) {
    self.scope = scope
    self.skills = skills.map(InstalledItem.init)
  }
}

struct InstalledItem: Encodable {
  let name: String
  let agent: String
  let path: String
  let source: String?
  let installed: Bool
  let status: String
  let mode: String?

  init(_ skill: InstalledSkill) {
    name = skill.name
    agent = skill.agent.rawValue
    path = skill.path
    source = skill.sourceIdentity
    installed = skill.isInstalled
    status = skill.status.rawValue
    mode = skill.mode?.rawValue
  }
}

struct SourceListReport: Encodable {
  let schemaVersion = 1
  let kind = "source"
  let scope: String
  let source: String
  let skills: [AvailableItem]

  init(scope: String, outcome: AddOutcome) {
    self.scope = scope
    source = outcome.sourceID
    skills = outcome.availableSkills.sorted { $0.name < $1.name }.map(AvailableItem.init)
  }
}

struct AvailableItem: Encodable {
  let name: String
  let description: String
  let path: String
  let skillFile: String
  let plugin: String?

  init(_ skill: Skill) {
    name = skill.name
    description = skill.description
    path = skill.path
    skillFile = skill.skillFile
    plugin = skill.pluginName
  }
}

struct UpdateReport: Encodable {
  let schemaVersion = 2
  let scope: String
  let changed: Bool
  let skills: [UpdateItem]
  let instructions: InstructionChanges?

  let marketplaceChanges: [PackagePinChange]?
  let lockMissing: Bool?
  let components: [ComponentChangeItem]?

  init(scope: String, results: [UpdateResult]) {
    self.scope = scope
    changed = results.contains(where: \.changed)
    skills = results.map(UpdateItem.init)
    instructions = nil
    marketplaceChanges = nil
    lockMissing = nil
    components = nil
  }

  init(_ report: CombinedUpdateReport) {
    scope = report.scope.rawValue
    changed = report.hasChanges
    skills = report.skills.map(UpdateItem.init)
    instructions = InstructionChanges(report.instructions)
    marketplaceChanges = report.marketplaceChanges?.compactMap(PackagePinChange.init)
    lockMissing = report.lockMissing
    components = report.components.map(ComponentChangeItem.init)
  }
}

struct PackagePinChange: Encodable {
  struct Release: Encodable {
    let package: String
    let version: String
    let archiveDigest: String
    let catalogCommit: String?

    init(_ pin: MarketplacePin) {
      package = pin.dependency.coordinate.package
      version = pin.dependency.coordinate.version
      archiveDigest = pin.archiveDigest
      catalogCommit = pin.catalogCommit
    }
  }

  let name: String
  let before: Release?
  let after: Release?

  init?(_ change: MarketplacePackageUpdate) {
    guard let pin = change.after ?? change.before else { return nil }
    name = pin.dependency.name
    before = change.before.map(Release.init)
    after = change.after.map(Release.init)
  }
}

struct UpdateItem: Encodable {
  let name: String
  let source: String
  let changed: Bool
  let oldRevision: String?
  let newRevision: String?
  let oldVersion: String?
  let newVersion: String?
  let lockMissing: Bool
  let membership: [MembershipChange]
  let oldHash: String?
  let newHash: String?
  let files: [FileChange]

  init(_ result: UpdateResult) {
    name = result.skill
    source = result.sourceIdentity
    changed = result.changed
    oldRevision = result.oldRevision
    newRevision = result.newRevision
    oldVersion = result.oldVersion
    newVersion = result.newVersion
    lockMissing = result.lockMissing
    membership = result.membership.map(MembershipChange.init)
    oldHash = result.oldHash
    newHash = result.newHash
    files = result.changes.map(FileChange.init)
  }
}

struct MembershipChange: Encodable {
  let agent: String
  let path: String
  let before: MembershipState
  let after: MembershipState

  init(_ change: SkillMembershipChange) {
    agent = change.agent.rawValue
    path = change.path
    before = MembershipState(change.before)
    after = MembershipState(change.after)
  }
}

struct MembershipState: Encodable {
  let kind: String
  let mode: String?

  init(_ membership: SkillMembership) {
    switch membership {
    case .absent:
      kind = "absent"
      mode = nil
    case .installed(let mode):
      kind = "installed"
      self.mode = mode.rawValue
    }
  }
}

struct FileChange: Encodable {
  let path: String
  let before: FileEntry?
  let after: FileEntry?

  init(_ change: SkillFileChange) {
    path = change.path
    before = change.before.map(FileEntry.init)
    after = change.after.map(FileEntry.init)
  }

  init(_ change: WatchFileChange) {
    path = change.path
    before = change.before.map(FileEntry.init)
    after = change.after.map(FileEntry.init)
  }
}

struct FileEntry: Encodable {
  let kind: String
  var base64: String?
  var destination: String?
  var executable: Bool?

  init(data: Data) {
    kind = "file"
    base64 = data.base64EncodedString()
  }

  init(_ entry: SkillFileEntry) {
    switch entry {
    case .file(let data, let executable):
      kind = "file"
      base64 = data.base64EncodedString()
      self.executable = executable
    case .directory:
      kind = "directory"
    case .symbolicLink(let target):
      kind = "symlink"
      destination = target
    }
  }

  init(_ entry: WatchFileEntry) {
    switch entry {
    case .file(let data, let executable):
      kind = "file"
      base64 = data.base64EncodedString()
      self.executable = executable
    case .directory:
      kind = "directory"
    case .symbolicLink(let target):
      kind = "symlink"
      destination = target
    }
  }
}

struct DoctorOutput: Encodable {
  let schemaVersion = 1
  let ok: Bool
  let roots: [DoctorRoot]

  init(roots: [DoctorRoot]) {
    self.roots = roots
    ok = roots.allSatisfy(\.ok)
  }
}

struct DoctorRoot: Encodable {
  let root: String
  let scope: String
  let ok: Bool
  let checks: [CheckItem]
  let skillBudgets: [SkillBudgetItem]?

  init(
    root: String, scope: String, report: DoctorReport, instructions: InstructionDoctorReport,
    environment: RuntimeEnvironment, inventory: ScopeInspection? = nil,
    policyChecks: [CheckItem] = [], governance: SkillGovernanceReport? = nil,
    governanceChecks: [CheckItem] = [], ci: Bool = false
  ) {
    self.root = root
    self.scope = scope
    checks =
      report.checks.map { CheckItem($0, environment: environment, ci: ci) }
      + instructions.diagnostics.map { CheckItem($0, environment: environment, ci: ci) }
      + (inventory.map { CheckItem.inventory($0, environment: environment) } ?? [])
      + policyChecks
      + (governance?.checks.map(CheckItem.init) ?? [])
      + governanceChecks
    ok = !checks.contains { $0.status == "error" }
    if let budgets = governance?.skillBudgets, !budgets.isEmpty {
      skillBudgets = budgets.map(SkillBudgetItem.init)
    } else {
      skillBudgets = nil
    }
  }
}

struct SkillBudgetItem: Encodable {
  let agent: String
  let skills: Int
  let utf8Bytes: Int
  let advisoryThreshold: Int
  let estimate: String

  init(_ budget: SkillListingBudget) {
    agent = budget.agent.rawValue
    skills = budget.skills
    utf8Bytes = budget.utf8Bytes
    advisoryThreshold = budget.advisoryThreshold
    estimate = budget.estimate
  }
}

struct CheckItem: Encodable {
  let kind: String
  let id: String
  let status: String
  let message: String
  let path: String?

  init(_ check: DoctorCheck, environment: RuntimeEnvironment, ci: Bool = false) {
    kind = "skills"
    id = check.id
    status =
      (["pending-recovery", "unresolved-transaction"].contains(check.id)
        || (ci && ["missing", "copy-drift", "broken-link"].contains(check.id)))
      ? "error" : check.status.rawValue
    message =
      check.id == "pending-recovery"
      ? Self.pendingRecoveryMessage(path: check.path, environment: environment) : check.message
    path = check.path
  }

  init(_ diagnostic: InstructionDiagnostic, environment: RuntimeEnvironment, ci: Bool = false) {
    kind = "instructions"
    id = diagnostic.kind.rawValue
    switch diagnostic.kind {
    case .invalidTarget, .foreignTarget, .invalidLink, .invalidConfiguration, .stateUnavailable,
      .pendingRecovery, .unresolvedTransaction:
      status = "error"
    case .drift, .missingTarget, .missingLock, .ownChanged:
      status = ci ? "error" : "warning"
    default:
      status = "warning"
    }
    message =
      diagnostic.kind == .pendingRecovery
      ? Self.pendingRecoveryMessage(path: diagnostic.path?.path, environment: environment)
      : diagnostic.message
    path = diagnostic.path?.path
  }

  init(_ violation: SourcePolicyViolation) {
    kind = "sourcePolicy"
    id = violation.reason.rawValue
    status = "error"
    let reference = violation.reference.map { " (" + $0 + ")" } ?? ""
    message =
      "\(violation.scope.rawValue) policy: \(violation.reason.rawValue) \(violation.origin)\(reference)"
    path = violation.policyURL.path
  }

  init(_ finding: OrganizationPolicyFinding) {
    self.init(
      kind: "organizationPolicy", id: finding.rule,
      status: finding.outcome == .block ? "error" : "warning",
      message: finding.identity + " — " + finding.message,
      path: finding.document.map { $0.isFileURL ? $0.path : $0.absoluteString })
  }

  init(_ check: SkillGovernanceCheck) {
    self.init(
      kind: "governance", id: check.id, status: check.status.rawValue, message: check.message,
      path: check.path)
  }

  init(kind: String, id: String, status: String, message: String, path: String?) {
    self.kind = kind
    self.id = id
    self.status = status
    self.message = message
    self.path = path
  }

  static func inventory(_ inspection: ScopeInspection, environment: RuntimeEnvironment)
    -> [CheckItem]
  {
    if inspection.recovery.pending {
      return [
        .init(
          kind: "components",
          id: inspection.recovery.requiresOwner ? "unresolved-transaction" : "pending-recovery",
          status: "error",
          message: inspection.recovery.requiresOwner
            ? (inspection.recovery.diagnostic ?? "Transaction recovery requires owner action")
            : pendingRecoveryMessage(
              path: StateStore(scope: inspection.scope, environment: environment).directory.path,
              environment: environment),
          path: StateStore(scope: inspection.scope, environment: environment).directory.path)
      ]
    }
    let owners = Set(
      inspection.components.filter { $0.kind != .skills && $0.kind != .instructions }.map(\.record))
    let packageChecks: [CheckItem] =
      inspection.marketplaceIssue.map {
        [
          .init(
            kind: "marketplace", id: "package-lock", status: "error", message: $0.description,
            path: StateStore(scope: inspection.scope, environment: environment).declarationURL.path)
        ]
      } ?? []
    let pendingChecks: [CheckItem] =
      inspection.pendingMarketplaceDeployment.map { pending in
        [
          .init(
            kind: "marketplace", id: "pending-deployment", status: "error",
            message: "Package lock " + pending.digest
              + " awaits deployment. Review it with 'agents marketplace deploy'.",
            path: nil)
        ]
      } ?? []
    return packageChecks + pendingChecks
      + inspection.deployments.filter { !owners.isDisjoint(with: $0.ownerRecords) }.map {
        .init(
          kind: "components", id: $0.format, status: $0.status == .current ? "ok" : "error",
          message: $0.diagnostic ?? "Managed deployment is \($0.status.rawValue)",
          path: $0.location.path)
      }
  }

  private static func pendingRecoveryMessage(path: String?, environment: RuntimeEnvironment)
    -> String
  {
    let state = path.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
    let action: String
    switch state {
    case StateStore(scope: .user, environment: environment).directory.path:
      action = "'agents install --scope user'"
    case StateStore(scope: .project, environment: environment).directory.path:
      action = "'agents install' in '\(environment.projectDirectory.path)'"
    default:
      action = "a command that changes the affected state directory"
    }
    return "Transaction recovery is pending; run \(action) to finish recovery."
  }
}

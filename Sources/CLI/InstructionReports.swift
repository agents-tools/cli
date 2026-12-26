import KagomeCore
import KagomeInstructions
import KagomeSkills
import KagomeUpdates

struct SectionItem: Encodable {
  let name: String
  let source: String
  let revision: String?
  let version: String?
  let path: String
  let hash: String

  init(_ section: LockedSection) {
    name = section.name
    source = section.source
    revision = section.revision
    version = section.version
    path = section.path
    hash = section.hash
  }
}

struct InstructionSourceReport: Encodable {
  let schemaVersion = 1
  let kind = "source"
  let scope: String
  let source: String
  let sections: [AvailableSection]

  init(scope: String, outcome: InstructionAddOutcome) {
    self.scope = scope
    source = outcome.sourceID
    sections = outcome.available.map(AvailableSection.init)
  }
}

struct AvailableSection: Encodable {
  let heading: String
  let level: Int
  let description: String
  let paths: [String]
  let section: SectionItem

  init(_ unit: InstructionUnit) {
    heading = unit.section.heading
    level = unit.section.level
    description = unit.section.description
    paths = unit.section.paths
    section = SectionItem(unit.record)
  }
}

struct InstructionListReport: Encodable {
  let schemaVersion = 1
  let kind = "installed"
  let scope: String
  let sections: [SectionItem]
  let targets: [InstructionTargetItem]
  let prompts: [PromptItem]

  init(scope: String, locked: LockedInstructions) {
    self.scope = scope
    sections = locked.sections.map(SectionItem.init)
    targets = locked.targets.sorted { $0.key < $1.key }.map {
      InstructionTargetItem(target: $0.key, record: $0.value)
    }
    prompts = locked.chatgpt.sorted { $0.key < $1.key }.map {
      PromptItem(name: $0.key, prompt: $0.value)
    }
  }
}

struct InstructionTargetItem: Encodable {
  let target: String
  let agents: [String]
  let `import`: String?
  let blockHash: String
  let created: Bool

  init(target: String, record: LockedTarget) {
    self.target = target
    agents = record.agents.map(\.rawValue).sorted()
    `import` = record.import
    blockHash = record.blockHash
    created = record.created
  }
}

struct PromptItem: Encodable {
  let name: String
  let sections: [SectionItem]
  let append: String?

  init(name: String, prompt: LockedPrompt) {
    self.name = name
    sections = prompt.sections.map(SectionItem.init)
    append = prompt.append
  }
}

struct InstructionPreviewReport: Encodable {
  let schemaVersion = 1
  let scope: String
  let changed: Bool
  let instructions: InstructionChanges

  init(scope: String, instructions: InstructionChanges) {
    self.scope = scope
    changed = instructions.changed
    self.instructions = instructions
  }
}

struct InstructionChanges: Encodable {
  let changed: Bool
  let lockMissing: Bool
  let sections: [SectionChange]
  let targets: [InstructionTargetChangeItem]
  let changedPrompts: [String]
  let advisories: [String]?
  let conflicts: [String]?

  init(_ report: InstructionUpdateReport) {
    lockMissing = report.lockMissing
    sections = report.sections.map(SectionChange.init)
    targets = report.targets.map(InstructionTargetChangeItem.init)
    changedPrompts = report.changedPrompts
    advisories = report.advisories.isEmpty ? nil : report.advisories
    conflicts = report.conflicts.isEmpty ? nil : report.conflicts
    changed = report.hasChanges
  }
}

struct SectionChange: Encodable {
  let before: SectionItem?
  let after: SectionItem?

  init(_ change: InstructionSectionChange) {
    before = change.before.map(SectionItem.init)
    after = change.after.map(SectionItem.init)
  }
}

struct InstructionTargetChangeItem: Encodable {
  let target: String
  let path: String
  let changed: Bool
  let agentsChanged: Bool
  let beforeAgents: [String]?
  let afterAgents: [String]
  let before: FileEntry?
  let after: FileEntry?
  let drift: String?
  let foreign: Bool

  init(_ change: InstructionTargetChange) {
    target = change.target
    path = change.url.path
    changed = change.changed
    agentsChanged = change.agentsChanged
    beforeAgents = change.beforeAgents?.map(\.rawValue)
    afterAgents = change.afterAgents.map(\.rawValue)
    before = change.before.map { FileEntry(data: $0) }
    after = change.after.map { FileEntry(data: $0) }
    switch change.drift {
    case .clean: drift = "clean"
    case .drifted: drift = "drifted"
    case .missing: drift = "missing"
    case nil: drift = nil
    }
    foreign = change.foreign
  }

  private enum CodingKeys: String, CodingKey {
    case target, path, changed, agentsChanged, beforeAgents, afterAgents
    case before, after, drift, foreign
  }

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(target, forKey: .target)
    try container.encode(path, forKey: .path)
    try container.encode(changed, forKey: .changed)
    try container.encode(agentsChanged, forKey: .agentsChanged)
    try container.encode(beforeAgents, forKey: .beforeAgents)
    try container.encode(afterAgents, forKey: .afterAgents)
    try container.encodeIfPresent(before, forKey: .before)
    try container.encodeIfPresent(after, forKey: .after)
    try container.encodeIfPresent(drift, forKey: .drift)
    try container.encode(foreign, forKey: .foreign)
  }
}

struct InstructionExportReport: Encodable {
  let schemaVersion = 1
  let scopes: [ScopeMapping]

  init(_ mappings: [InstructionMapping]) {
    scopes = mappings.map(ScopeMapping.init)
  }
}

struct ScopeMapping: Encodable {
  let scope: String
  let root: String
  let status: String
  let message: String?
  let targets: [TargetMapping]
  let unplaced: [SectionItem]
  let prompts: [PromptMapping]

  init(_ mapping: InstructionMapping) {
    scope = mapping.scope.rawValue
    root = mapping.root.path
    switch mapping.status {
    case .locked: (status, message) = ("locked", nil)
    case .missingLock: (status, message) = ("missingLock", nil)
    case .pendingRecovery: (status, message) = ("pendingRecovery", nil)
    case .unavailable(let reason): (status, message) = ("unavailable", reason)
    }
    targets = mapping.targets.map(TargetMapping.init)
    unplaced = mapping.unplaced.map(SectionItem.init)
    prompts = mapping.prompts.sorted { $0.key < $1.key }.map {
      PromptMapping(name: $0.key, sections: $0.value.map(SectionItem.init))
    }
  }
}

struct TargetMapping: Encodable {
  let target: String
  let agents: [String]
  let `import`: String?
  let sections: [SectionItem]

  init(_ target: InstructionMapping.Target) {
    self.target = target.target
    agents = target.agents.map(\.rawValue).sorted()
    `import` = target.import
    sections = target.sections.map(SectionItem.init)
  }
}

struct PromptMapping: Encodable {
  let name: String
  let sections: [SectionItem]
}

struct InstallReport: Encodable {
  let schemaVersion = 1
  let scope: String
  let dryRun: Bool?
  let skills: [RestoredSkill]
  let instructions: InstructionChanges
  let components: [ComponentChangeItem]
  let pruned: [PrunedItem]?
  let driftedOrphans: [DriftedOrphanItem]?
  let lifecycle: PackageLifecycleReport?
  var plugins: [HostPluginSyncReport.Result]?

  init(_ result: UpdateApplyResult, lifecycle: PackageLifecycleReport?) {
    self.init(
      result.report, skills: result.installedSkills.map(RestoredSkill.init),
      dryRun: nil, lifecycle: lifecycle)
  }

  init(preview report: CombinedUpdateReport) {
    self.init(report, skills: report.plannedSkills, dryRun: true, lifecycle: nil)
  }

  private init(
    _ report: CombinedUpdateReport, skills: [RestoredSkill], dryRun: Bool?,
    lifecycle: PackageLifecycleReport?
  ) {
    scope = report.scope.rawValue
    self.dryRun = dryRun
    self.skills = skills
    instructions = InstructionChanges(report.instructions)
    components = report.components.map(ComponentChangeItem.init)
    pruned = report.prunedItems
    driftedOrphans = report.driftedOrphanItems
    self.lifecycle = lifecycle
  }
}

struct RestoredSkill: Encodable {
  let name: String
  let agent: String
  let mode: String
  let path: String
}

extension RestoredSkill {
  init(_ result: InstallResult) {
    name = result.skill
    agent = result.agent.rawValue
    mode = result.mode.rawValue
    path = result.path
  }
}

struct PrunedItem: Encodable {
  let path: String
  let kind: String
  let name: String
  let region: String?
}

struct DriftedOrphanItem: Encodable {
  let path: String
  let kind: String
  let component: String
  let name: String
  let reason: String
  let region: String?
}

extension CombinedUpdateReport {
  var plannedSkills: [RestoredSkill] {
    skills.flatMap { skill in
      skill.membership.compactMap { change -> RestoredSkill? in
        guard case .installed(let mode) = change.after else { return nil }
        return RestoredSkill(
          name: skill.skill, agent: change.agent.rawValue, mode: mode.rawValue, path: change.path)
      }
    }
  }

  var prunedItems: [PrunedItem]? {
    guard !pruned.isEmpty else { return nil }
    return pruned.map { .init(path: $0.path, kind: $0.kind, name: $0.name, region: $0.region) }
  }

  var driftedOrphanItems: [DriftedOrphanItem]? {
    guard !driftedOrphans.isEmpty else { return nil }
    return driftedOrphans.map {
      .init(
        path: $0.path, kind: $0.kind, component: $0.component, name: $0.name,
        reason: $0.reason, region: $0.region)
    }
  }
}

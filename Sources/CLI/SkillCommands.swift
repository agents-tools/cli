import AgentsCore
import AgentsSkills
import AgentsUpdates
import ArgumentParser
import Foundation

struct Add: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "add", abstract: "Declare and install skills from a source.")

  @Argument(
    help:
      "Git URL, local directory, well-known URL, or declared source alias, optionally followed by selectors such as @branch:main or @skill:name."
  )
  var source: String
  @Argument(
    help:
      "Skills to add. Omit to add the source's only skill, or to list the choices when it has several."
  )
  var names: [String] = []
  @OptionGroup var location: DeclarationOptions
  @OptionGroup var agents: AddAgentOptions
  @OptionGroup var discovery: DiscoveryOptions
  @OptionGroup var requirements: RequirementOptions
  @Option(
    help: "How to install: link (default), copy, or edit (a live link to a local source).",
    transform: parseMode)
  var mode: InstallMode = .link
  @Flag(help: "Select all skills, including future members on update.") var all = false

  func validate() throws {
    if all && !names.isEmpty {
      throw ValidationError("Use skill names or --all, not both")
    }
    if mode == .edit && requirements.requirement != nil {
      throw ValidationError("--mode edit requires an unpinned local source; remove the requirement")
    }
  }

  func run() throws {
    let outcome = try withRecovery {
      try SkillOperations.add(
        AddOptions(
          source: source, agents: agents.recipients, skillNames: names,
          scope: location.scope, mode: mode, all: all, fullDepth: discovery.fullDepth,
          path: discovery.path, sourceRequirement: requirements.requirement),
        localOverlay: location.local)
    }
    if let path = outcome.editedPath {
      Terminal.write("Updated \(Terminal.line(path.path)).\n")
    }
    if outcome.installed.isEmpty && outcome.editedPath == nil {
      Terminal.available(outcome.availableSkills)
      let option = location.local ? " --local" : ""
      Terminal.write(
        "Select names with 'agents skill add\(option) <source> <names...>' or use --all.\n")
    } else {
      Terminal.installed(outcome.installed)
    }
  }
}

struct ListSkills: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list", abstract: "List managed skills, or discover skills in a source.")

  @Argument(help: "Inspect this source instead of managed installations.") var source: String?
  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: AgentOptions
  @OptionGroup var discovery: DiscoveryOptions
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    if source == nil && (discovery.path != nil || discovery.fullDepth) {
      throw ValidationError("--path and --full-depth require a source argument")
    }
  }

  func run() throws {
    if let source {
      let outcome = try SkillOperations.add(
        AddOptions(
          source: source, agents: agents.recipients, scope: location.scope, listOnly: true,
          fullDepth: discovery.fullDepth, path: discovery.path))
      if json {
        try Terminal.json(
          SourceListReport(scope: location.scope.rawValue, outcome: outcome))
      } else {
        Terminal.available(outcome.availableSkills)
      }
    } else {
      let skills = try SkillOperations.listManaged(
        scope: location.scope, agents: agents.recipients)
      if json {
        try Terminal.json(InstalledListReport(scope: location.scope.rawValue, skills: skills))
      } else if skills.isEmpty {
        Terminal.write("No managed \(location.scope.rawValue) skills.\n")
      } else {
        for skill in skills {
          Terminal.write(
            "\(Terminal.line(skill.name))  \(skill.agent.rawValue)  \(skill.status.rawValue)  \(location.paths.path(skill.path))\n"
          )
        }
      }
    }
  }
}

struct Remove: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Remove declared skills and their installations.")

  @Argument(help: "Names of managed skills to remove.") var names: [String]
  @OptionGroup var location: DeclarationOptions
  @OptionGroup var agents: AgentOptions

  func validate() throws {
    if names.isEmpty { throw ValidationError("Specify at least one skill name") }
  }

  func run() async throws {
    if location.local {
      let environment = RuntimeEnvironment()
      var primary = environment
      primary.projectDirectory = try GitWorktreeResolver(checkoutRoot: environment.projectDirectory)
        .primaryRoot.resolvingSymlinksInPath()
      let manifest = StateStore(scope: location.scope, environment: primary).localDeclarationURL
      let removed = try withRecovery {
        try SkillOperations.remove(
          skillNames: names, scope: location.scope, agents: agents.recipients,
          environment: environment, localOverlay: true)
      }
      Terminal.write("Updated \(Terminal.line(manifest.path)).\n")
      for name in removed {
        Terminal.write("Removed \(Terminal.line(name)) from the local overlay.\n")
      }
      return
    }
    let selectedNames = names.map(PathSafety.sanitizeName)
    let request = ExecutionIntent.remove(
      .init(kinds: [.skills], names: selectedNames, agents: agents.recipients))
    let review = try previewAfterRecovery(scope: location.scope) {
      try UpdateOperations.previewLifecycle(request, intent: .uninstall, scope: location.scope)
    }
    guard Set(selectedNames).isSubset(of: Set(review.report.skills.map(\.skill))) else {
      throw CoreError.notFound("skill is not installed")
    }
    let previous = SkillOutputInventory.read(scope: location.scope, agents: agents.recipients)
    try await applyLifecycle(review, scope: location.scope) { _, _ in
      Terminal.removedSkills(selectedNames, previous: previous)
    }
  }
}

struct Initialize: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "init",
    abstract: "Create SKILL.md in the current directory or a named subdirectory.")

  @Argument(help: "New skill directory name; omit to use the current directory.") var name: String?

  func run() throws {
    let root = try withRecovery {
      try SkillOperations.initializeSkill(
        named: name, directory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
    }
    Terminal.write("Created \(HumanPaths().path(root.appendingPathComponent("SKILL.md").path)).\n")
  }
}

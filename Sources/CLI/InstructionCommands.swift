import AgentsCore
import AgentsInstructions
import AgentsManifest
import AgentsUpdates
import ArgumentParser
import Foundation

struct InstructionsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "instructions",
    abstract: "Add, inspect, render, and maintain instructions.",
    subcommands: [
      AddInstructions.self, ListInstructions.self, RemoveInstructions.self,
      UpdateInstructions.self, RenderInstructions.self, ExportInstructions.self,
      InitializeInstructions.self,
    ])
}

struct InstructionAgentOptions: ParsableArguments {
  @Option(
    name: .long,
    help:
      "Select recipients: codex, claude-code, cursor, gemini-cli, opencode, or antigravity. Repeat for several. Omit to use the configured default recipients.",
    transform: AgentID.parse)
  var agent: [AgentID] = []

  var recipients: [AgentID]? {
    agent.isEmpty ? nil : Array(Set(agent)).sorted { $0.rawValue < $1.rawValue }
  }
}

struct AddInstructions: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "add", abstract: "Declare and install instruction sections from a source.",
    discussion:
      "With --agent antigravity, install the selected sections as rules in the selected scope. Other sections keep their recipients."
  )

  @Argument(
    help:
      "Git URL, local Git directory or declared source alias, optionally followed by selectors such as @branch:main; '.' selects the project's own instructions in .agent/instructions."
  )
  var source: String
  @Argument(
    help:
      "Instructions files to add in order, by name. Omit to add the source's only file, or to list the choices when it has several."
  )
  var names: [String] = []
  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: InstructionAgentOptions
  @OptionGroup var discovery: SourcePathOptions
  @OptionGroup var requirements: RequirementOptions
  @Flag(help: "Show differences, then take over target files that agents did not generate.")
  var replace = false

  func run() throws {
    let outcome = try withRecovery {
      try InstructionOperations.add(
        InstructionAddOptions(
          source: source, names: names, replace: replace, agents: agents.recipients,
          scope: location.scope, path: discovery.path, sourceRequirement: requirements.requirement),
        beforeApply: {
          Terminal.instructionNotes($0)
          Terminal.instructionTargets($0, paths: location.paths, foreignOnly: true)
        })
    }
    guard let result = outcome.result else {
      Terminal.availableInstructions(outcome.available)
      Terminal.write("Select names with 'agents instructions add <source> <names...>'.\n")
      return
    }
    let paths = location.paths
    let roots = location.scope == .user ? [] : [paths.environment.projectDirectory]
    let mapping = InstructionOperations.export(projectRoots: roots, environment: paths.environment)
      .first { $0.scope == location.scope }
    let selected = names.isEmpty ? outcome.available.map(\.record.name) : names
    for target in result.targets where target.changed {
      let assignment = mapping?.targets.first { $0.target == target.target }
      let added = selected.filter { name in
        assignment?.sections.contains { $0.name == name && $0.source == outcome.sourceID } == true
      }
      if added.isEmpty {
        Terminal.instructionCompletion(target, paths: paths)
      } else {
        Terminal.write(
          "Added \(added.map(Terminal.line).joined(separator: ", ")) to \(paths.path(target.url.path)) (\(Terminal.recipients(target.afterAgents))).\n"
        )
      }
    }
  }
}

struct ListInstructions: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "list",
    abstract: "List managed sections and targets, or the instructions files a source provides.")

  @Argument(
    help:
      "Inspect this source instead of managed instructions; '.' lists the project's own instructions."
  )
  var source: String?
  @OptionGroup var location: ScopeOptions
  @OptionGroup var discovery: SourcePathOptions
  @Flag(help: "Print the versioned JSON report.") var json = false

  func validate() throws {
    if source == nil && discovery.path != nil {
      throw ValidationError("--path requires a source argument")
    }
  }

  func run() throws {
    if let source {
      let outcome = try InstructionOperations.add(
        InstructionAddOptions(
          source: source, listOnly: true, scope: location.scope, path: discovery.path))
      if json {
        try Terminal.json(InstructionSourceReport(scope: location.scope.rawValue, outcome: outcome))
      } else {
        Terminal.availableInstructions(outcome.available)
      }
    } else {
      let locked = try InstructionOperations.listManaged(scope: location.scope)
      let report = InstructionListReport(scope: location.scope.rawValue, locked: locked)
      if json {
        try Terminal.json(report)
      } else {
        Terminal.managedInstructions(report, paths: location.paths)
      }
    }
  }
}

struct RemoveInstructions: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "remove", abstract: "Remove declared sections from instruction files and prompts.",
    discussion: "Use --agent to set the recipient list for remaining sections in this scope.")

  @Argument(help: "Section names, or source-alias:name when a name is ambiguous.") var names:
    [String]
  @OptionGroup var location: ScopeOptions
  @OptionGroup var agents: InstructionAgentOptions

  func validate() throws {
    if names.isEmpty { throw ValidationError("Specify at least one instruction section name") }
  }

  func run() async throws {
    let request = UpdateRequest(
      operation: .remove, kinds: [.instructions], names: names, agents: agents.recipients)
    let review = try previewAfterRecovery(scope: location.scope) {
      try UpdateOperations.previewLifecycle(request, intent: .uninstall, scope: location.scope)
    }
    if review.ownershipConflict == nil {
      Terminal.instructionNotes(review.report.instructions)
      Terminal.instructionTargets(review.report.instructions, paths: location.paths)
    }
    try await applyLifecycle(review, scope: location.scope) { receipt, _ in
      let result = receipt.report.instructions
      Terminal.updatedInstructions(result, paths: location.paths)
      Terminal.promptReminder(result.changedPrompts)
    }
  }
}

struct UpdateInstructions: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "update", abstract: "Preview or apply updates to all declared instructions.",
    discussion: "Use --agent to set the recipient list for all sections in this scope.")

  @OptionGroup var options: UpdateOptions
  @OptionGroup var agents: InstructionAgentOptions
  @Flag(help: "With --apply, take over target files that agents did not generate.")
  var replace = false

  func validate() throws {
    if replace && !options.apply { throw ValidationError("--replace requires --apply") }
  }

  func run() async throws {
    let scope = options.location.scope
    let paths = options.location.paths
    if options.apply {
      let review = try previewAfterRecovery(scope: scope) {
        try InstructionOperations.previewCompilation(
          scope: scope, agents: agents.recipients, replace: replace)
      }
      if review.ownershipConflict == nil {
        Terminal.instructionDifferences(review.report.instructions, paths: paths)
      }
      try await applyLifecycle(review, scope: scope) { receipt, _ in
        Terminal.updatedInstructions(receipt.report.instructions, paths: paths)
      }
      return
    }

    let result = try InstructionOperations.updateInstalled(scope: scope, agents: agents.recipients)
    if options.json {
      try Terminal.json(
        InstructionPreviewReport(scope: scope.rawValue, instructions: InstructionChanges(result)))
    } else {
      Terminal.instructionDifferences(result, paths: paths)
      options.previewNotice(changed: result.hasChanges && result.conflicts.isEmpty)
    }
  }
}

struct RenderInstructions: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "render", abstract: "Print a ChatGPT prompt from the locked sections.",
    subcommands: [RenderChatGPT.self])
}

struct RenderChatGPT: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "chatgpt", abstract: "Print a locked ChatGPT prompt for pasting, without markers.")

  @Argument(help: "Name of a ChatGPT prompt in the scope's declaration and lock.") var prompt:
    String
  @OptionGroup var location: ScopeOptions

  func run() throws {
    let declaration = try StateStore(scope: location.scope).loadDeclaration()
    guard try declaration.instructions?.chatgpt?[prompt] != nil else {
      throw HumanOutputError.undeclaredPrompt(prompt)
    }
    let bytes = try InstructionOperations.renderChatGPT(prompt: prompt, scope: location.scope)
    Terminal.write(Terminal.text(String(decoding: bytes, as: UTF8.self)))
  }
}

struct ExportInstructions: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "export",
    abstract: "Print the locked mapping of instruction targets to sections.",
    discussion:
      "Reads the user scope and each project root's lock without writing. Without --root, the current directory is the project root."
  )

  @Option(
    name: .long, parsing: .upToNextOption,
    help: "Include these project directories. Repeat for several.")
  var root: [String] = []
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let environment = RuntimeEnvironment()
    let roots = (root.isEmpty ? [environment.projectDirectory.path] : root).map {
      URL(fileURLWithPath: $0, relativeTo: environment.projectDirectory).standardizedFileURL
    }
    for project in roots {
      var isDirectory: ObjCBool = false
      guard FileManager.default.fileExists(atPath: project.path, isDirectory: &isDirectory),
        isDirectory.boolValue
      else {
        throw CoreError.notFound("project directory \(project.path); provide an existing --root")
      }
    }
    let mappings = InstructionOperations.export(projectRoots: roots, environment: environment)
    if json {
      try Terminal.json(InstructionExportReport(mappings))
    } else {
      Terminal.instructionMappings(mappings, paths: HumanPaths())
    }
  }
}

struct InitializeInstructions: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "init",
    abstract: "Create an instructions file with front matter in the project's .agent/instructions.")

  @Argument(help: "New instructions file name, without the .md extension.") var name: String

  func run() throws {
    let file = try withRecovery {
      try InstructionOperations.initializeInstructions(named: name)
    }
    Terminal.write("Created \(HumanPaths().path(file.path)).\n")
  }
}

enum HumanOutputError: Error, CustomStringConvertible {
  case undeclaredPrompt(String)

  var description: String {
    switch self {
    case .undeclaredPrompt(let name): "No ChatGPT prompt named '\(name)' is declared."
    }
  }
}

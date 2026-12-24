import AgentsCore
import ArgumentParser
import Foundation

struct ScopeOptions: ParsableArguments {
  static let help: ArgumentHelp =
    "Where state lives: project (./.agent) or user (~/.agents). Default: project."

  @Option(help: help, transform: parseScope)
  var scope: InstallScope = .project

  var paths: HumanPaths { HumanPaths(scope: scope) }
}

struct DeclarationOptions: ParsableArguments {
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Edit .agent/agents.local.yaml in the primary Git checkout.")
  var local = false

  var scope: InstallScope { location.scope }

  func validate() throws {
    if local && scope == .user {
      throw ValidationError("--local requires project scope. Remove --scope user.")
    }
  }
}

extension RuntimeEnvironment {
  func selectingProject(_ directory: String) throws -> RuntimeEnvironment {
    let project = URL(fileURLWithPath: directory, relativeTo: projectDirectory).standardizedFileURL
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: project.path, isDirectory: &isDirectory),
      isDirectory.boolValue
    else {
      throw CoreError.notFound("project directory \(project.path); provide an existing --root")
    }
    return RuntimeEnvironment(
      projectDirectory: project, homeDirectory: homeDirectory, environment: environment)
  }
}

func parseScope(_ value: String) throws -> InstallScope {
  guard let scope = InstallScope(rawValue: value) else {
    throw ValidationError("Invalid scope '\(value)'; choose project or user")
  }
  return scope
}

struct AgentOptions: ParsableArguments {
  @Option(
    name: .long,
    help:
      "Limit to this agent: codex, claude-code, cursor, gemini-cli, opencode, or antigravity. Repeat for several. Default: all recipients.",
    transform: parseSkillAgent)
  var agent: [AgentID] = []

  var recipients: [AgentID]? {
    agent.isEmpty ? nil : Array(Set(agent)).sorted { $0.rawValue < $1.rawValue }
  }
}

struct AddAgentOptions: ParsableArguments {
  @Option(
    name: .long,
    help:
      "Agent to install for: codex, claude-code, cursor, gemini-cli, opencode, or antigravity. Repeat for several. Default: the agents already recorded for this skill or source, else the declaration's agents, else codex and claude-code.",
    transform: parseSkillAgent)
  var agent: [AgentID] = []

  var recipients: [AgentID]? {
    agent.isEmpty ? nil : Array(Set(agent)).sorted { $0.rawValue < $1.rawValue }
  }
}

struct SourcePathOptions: ParsableArguments {
  @Option(help: "Search this subdirectory of the source.")
  var path: String?
}

private func parseSkillAgent(_ value: String) throws -> AgentID {
  let agent = try AgentID.parse(value)
  guard agent.supportsSkills else {
    throw ValidationError("\(agent.rawValue) does not support skills")
  }
  return agent
}

struct DiscoveryOptions: ParsableArguments {
  @OptionGroup var sourcePath: SourcePathOptions

  var path: String? { sourcePath.path }

  @Flag(help: "Search all source directories recursively.")
  var fullDepth = false
}

struct RequirementOptions: ParsableArguments {
  @Option(help: "Follow a Git branch.") var branch: String?
  @Option(help: "Pin a Git revision.") var revision: String?
  @Option(help: "Require an exact semantic version.") var exact: String?
  @Option(help: "Require versions from this version up to the next major.") var from: String?
  @Option(help: "Require versions from this version up to the next minor.")
  var upToNextMinorFrom: String?
  @Option(help: "With --from, set an exclusive upper version bound.") var to: String?

  func validate() throws {
    guard [branch, revision, exact, from, upToNextMinorFrom].compactMap({ $0 }).count <= 1,
      to == nil || from != nil
    else {
      throw ValidationError("Choose one requirement; --to must accompany --from")
    }
    if let requirement {
      do {
        _ = try requirement.canonicalized()
      } catch {
        throw ValidationError("\(error)\nProvide a valid source requirement.")
      }
    }
  }

  var requirement: SourceRequirement? {
    if let branch { return .branch(branch) }
    if let revision { return .revision(revision) }
    if let exact { return .exact(exact) }
    if let from { return to.map { .range(from: from, to: $0) } ?? .upToNextMajor(from: from) }
    if let upToNextMinorFrom { return .upToNextMinor(from: upToNextMinorFrom) }
    return nil
  }
}

func parseMode(_ value: String) throws -> InstallMode {
  guard let mode = InstallMode(rawValue: value) else {
    throw ValidationError("Invalid mode '\(value)'; choose link, copy, or edit")
  }
  return mode
}

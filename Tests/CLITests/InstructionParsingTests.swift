import AgentsCore
import Testing

@testable import CLI

struct InstructionParsingTests {
  @Test func addOptions() throws {
    let command = try #require(
      try Agents.parseAsRoot([
        "instruction", "add", "owner/repo", "one", "two", "--replace", "--agent", "codex",
        "--agent", "claude", "--scope", "user", "--path", "collection", "--branch", "main",
      ]) as? AddInstructions)
    #expect(command.source == "owner/repo" && command.names == ["one", "two"])
    #expect(command.replace && command.agents.recipients == [.claudeCode, .codex])
    #expect(command.location.scope == .user && command.discovery.path == "collection")
    #expect(command.requirements.requirement == .branch("main"))
    let defaults = try #require(
      try Agents.parseAsRoot(["instruction", "add", "."]) as? AddInstructions)
    #expect(defaults.names.isEmpty && !defaults.replace && defaults.agents.recipients == nil)
    #expect(defaults.location.scope == .project && defaults.discovery.path == nil)
    #expect(defaults.requirements.requirement == nil)
  }

  @Test(arguments: [
    (["--revision", "abc123"], SourceRequirement.revision("abc123")),
    (["--exact", "1.2.3"], .exact("1.2.3")),
    (["--from", "1.2.3"], .upToNextMajor(from: "1.2.3")),
    (["--up-to-next-minor-from", "1.2.3"], .upToNextMinor(from: "1.2.3")),
    (["--from", "1.2.3", "--to", "2.0.0"], .range(from: "1.2.3", to: "2.0.0")),
  ])
  func requirements(arguments: [String], expected: SourceRequirement) throws {
    let command = try #require(
      try Agents.parseAsRoot(["instruction", "add", "."] + arguments) as? AddInstructions)
    #expect(command.requirements.requirement == expected)
  }

  @Test func listOptions() throws {
    let source = try #require(
      try Agents.parseAsRoot([
        "instruction", "list", "rules", "--scope", "user", "--path", "collection", "--json",
      ]) as? ListInstructions)
    #expect(source.source == "rules" && source.location.scope == .user)
    #expect(source.discovery.path == "collection" && source.json)
    let managed = try #require(
      try Agents.parseAsRoot(["instruction", "list"]) as? ListInstructions)
    #expect(managed.source == nil && managed.location.scope == .project && !managed.json)
  }

  @Test func removeAndUpdateOptions() throws {
    let remove = try #require(
      try Agents.parseAsRoot([
        "instruction", "remove", "rules:one", "two", "--scope", "user", "--agent", "gemini",
      ]) as? RemoveInstructions)
    #expect(remove.names == ["rules:one", "two"] && remove.location.scope == .user)
    #expect(remove.agents.recipients == [.geminiCLI])
    let apply = try #require(
      try Agents.parseAsRoot([
        "instruction", "update", "--apply", "--scope", "user", "--agent", "opencode",
        "--agent", "cursor",
      ]) as? UpdateInstructions)
    #expect(apply.options.apply && !apply.options.json && apply.options.location.scope == .user)
    #expect(apply.agents.recipients == [.cursor, .opencode])
    let preview = try #require(
      try Agents.parseAsRoot(["instruction", "update", "--json"]) as? UpdateInstructions)
    #expect(preview.options.json && !preview.options.apply && preview.agents.recipients == nil)
    let defaults = try #require(
      try Agents.parseAsRoot(["instruction", "update"]) as? UpdateInstructions)
    #expect(!defaults.options.apply && !defaults.options.json)
  }

  @Test func renderInitAndInstall() throws {
    let render = try #require(
      try Agents.parseAsRoot([
        "instruction", "render", "chatgpt", "weekly", "--scope", "user",
      ]) as? RenderChatGPT)
    #expect(render.prompt == "weekly" && render.location.scope == .user)
    let initialize = try #require(
      try Agents.parseAsRoot(["instruction", "init", "canonical-artifacts"])
        as? InitializeInstructions)
    #expect(initialize.name == "canonical-artifacts")
    let install = try #require(
      try Agents.parseAsRoot(["install", "--scope", "user", "--json"]) as? Install)
    #expect(install.json && install.location.scope == .user)
  }

  @Test(arguments: [
    ["instruction", "unknown"], ["instruction", "add"], ["instruction", "remove"],
    ["instruction", "init"], ["instruction", "init", "one", "two"],
    ["instruction", "render", "chatgpt"], ["instruction", "render", "unknown", "prompt"],
    ["instruction", "render", "chatgpt", "prompt", "--json"],
    ["instruction", "list", "--path", "collection"], ["instruction", "list", "--agent", "codex"],
    ["instruction", "list", ".", "--full-depth"], ["instruction", "list", "--scope", "global"],
    ["instruction", "add", ".", "--agent", "chatgpt"], ["instruction", "add", ".", "--all"],
    ["instruction", "add", ".", "--mode", "copy"], ["instruction", "add", ".", "--exact", "bad"],
    ["instruction", "add", ".", "--branch", "main", "--revision", "123"],
    ["instruction", "add", ".", "--to", "2.0.0"],
    ["instruction", "update", "name"], ["instruction", "update", "--apply", "--json"],
    ["instruction", "update", "--path", "collection"],
    ["instruction", "remove", "one", "--replace"],
  ])
  func invalidArguments(_ arguments: [String]) {
    #expect(throws: (any Error).self) { try Agents.parseAsRoot(arguments) }
  }
}

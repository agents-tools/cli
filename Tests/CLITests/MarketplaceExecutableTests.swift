import Foundation
import Testing

struct MarketplaceExecutableTests {
  @Test func graphResolutionUpgradeAndRemovalUseTheNamedCatalog() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("shared", version: "1.0.0", members: ["scan"])
    try market.publish("shared", version: "2.0.0", members: ["scan"])
    try market.publish(
      "starter", version: "1.0.0", members: ["scan", "relay"],
      dependencies: ["shared@major:1.0.0"])
    try market.publish(
      "extension", version: "1.0.0", members: ["relay"], dependencies: ["shared@major:1.0.0"])

    let project = try market.consumer("consumer")
    let state = project.appendingPathComponent(".agent")
    let lock = state.appendingPathComponent("agents.resolved")
    let manifest = state.appendingPathComponent("agents.yaml")
    let fm = FileManager.default
    let source = ["--catalog", "team"]
    let discovery = try fixture.success(
      ["marketplace", "resolve", "starter", "--json"] + source, directory: project
    ).json()
    let nodes = try #require(discovery["nodes"] as? [[String: Any]])
    let shared = try #require(nodes.first { nodePackage($0) == "shared" })
    #expect(shared["eligible"] as? String == "1.0.0")
    #expect(shared["latest"] as? String == "2.0.0")
    #expect(shared["locked"] == nil)
    #expect(!fm.fileExists(atPath: state.path))

    let ordinaryPreview = try fixture.success(
      ["marketplace", "install", "starter", "--agent", "codex", "--json"] + source,
      directory: project
    ).json()
    let ordinaryResolution = try #require(ordinaryPreview["resolution"] as? [String: Any])
    let ordinaryNodes = try #require(ordinaryResolution["nodes"] as? [[String: Any]])
    #expect(ordinaryNodes.contains { nodePackage($0) == "shared" })
    let ordinaryRoots = try #require(ordinaryResolution["roots"] as? [[String: Any]])
    let ordinarySelections = try #require(ordinaryRoots.first?["selections"] as? [[String: Any]])
    #expect(ordinarySelections.map { $0["package"] as? String } == ["starter", "starter"])
    let invalid = try fixture.run(
      [
        "marketplace", "install", "starter", "--agent", "codex", "--requirement", "9.0.0",
        "--apply",
      ]
        + source, directory: project)
    #expect(invalid.status != 0)
    #expect(!fm.fileExists(atPath: state.path))

    let add =
      ["marketplace", "install", "starter", "--alias", "base"] + source + [
        "--requirement", "major:1.0.0",
        "--agent", "codex", "--member", "starter/mcpServer/relay", "--member", "shared/skills/scan",
      ]
    let preview = try fixture.success(add + ["--json"], directory: project).json()
    #expect(preview["affectedRoots"] as? [String] == ["base"])
    let update = try #require(preview["update"] as? [String: Any])
    let components = try #require(update["components"] as? [[String: Any]])
    let relay = try #require(components.first { $0["name"] as? String == "relay" })
    let nativeConfig = try #require(relay["path"] as? String)
    #expect(!fm.fileExists(atPath: state.path))
    #expect(!fm.fileExists(atPath: nativeConfig))
    try fixture.success(add + ["--apply"], directory: project)
    let codex = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    let claude = project.appendingPathComponent(".claude/skills/scan/SKILL.md")
    #expect(fm.fileExists(atPath: codex.path))
    #expect(!fm.fileExists(atPath: claude.path))
    #expect(try String(contentsOfFile: nativeConfig, encoding: .utf8).contains("relay"))
    try fixture.success(
      ["marketplace", "install", "extension", "--alias", "extra", "--apply"] + source + [
        "--agent", "claude-code", "--member", "shared/skills/scan",
      ], directory: project)
    #expect(fm.fileExists(atPath: claude.path))

    let installed = try fixture.success(["marketplace", "installed"], directory: project)
    #expect(installed.stdout.contains("base  starter  1.0.0"))
    #expect(installed.stdout.contains("extra  extension  1.0.0"))
    let why = try fixture.success(["marketplace", "why", "shared"], directory: project)
    #expect(why.stdout.contains("Required by root base"))
    #expect(why.stdout.contains("Required by root extra"))
    #expect(why.stdout.contains("major:1.0.0"))

    let coldFixture = try CLIFixture()
    let cold = coldFixture.project
    let coldState = cold.appendingPathComponent(".agent")
    try fm.createDirectory(at: coldState, withIntermediateDirectories: true)
    let coldLock = coldState.appendingPathComponent(lock.lastPathComponent)
    try fm.copyItem(at: lock, to: coldLock)
    try fm.copyItem(at: manifest, to: coldState.appendingPathComponent(manifest.lastPathComponent))
    let previousLock = try Data(contentsOf: lock)
    let originalSkill = try Data(contentsOf: codex)

    let shadow = try market.consumer("shadow-catalog")
    try fixture.success(
      ["marketplace", "register", "team", "--directory", shadow.path], directory: project)
    let rebound = try fixture.run(add + ["--apply"], directory: project)
    #expect(rebound.status != 0)
    #expect(try Data(contentsOf: lock) == previousLock)
    try fixture.success(["marketplace", "unregister", "team"], directory: project)

    let updatedAuthor = try CLIFixture()
    let updatedMarket = try MarketplaceFixture(
      updatedAuthor, catalog: market.directory, skillBody: "Upgraded scan contents")
    try updatedMarket.publish("shared", version: "1.1.0", members: ["scan"])
    let outdated = try fixture.success(["marketplace", "outdated", "base"], directory: project)
    #expect(outdated.stdout.contains("locked 1.0.0  eligible 1.1.0  latest 2.0.0"))
    let upgrade = ["marketplace", "upgrade", "base"]
    let proposed = try fixture.success(upgrade + ["--json"], directory: project).json()
    #expect(proposed["affectedRoots"] as? [String] == ["base", "extra"])
    #expect(try Data(contentsOf: lock) == previousLock)
    #expect(try Data(contentsOf: codex) == originalSkill)
    try fixture.success(upgrade + ["--apply"], directory: project)
    #expect(try String(contentsOf: codex, encoding: .utf8).contains("Upgraded scan contents"))
    #expect(try Data(contentsOf: claude) == Data(contentsOf: codex))

    try fm.removeItem(at: market.directory)
    try fm.removeItem(at: fixture.source)
    try fm.removeItem(at: updatedAuthor.source)
    let deps = try fixture.success(["marketplace", "deps"], directory: project)
    #expect(deps.stdout.contains("shared  locked 1.1.0"))
    try coldFixture.success(["install"])
    #expect(try Data(contentsOf: coldLock) == previousLock)
    #expect(
      try Data(contentsOf: cold.appendingPathComponent(".agents/skills/scan/SKILL.md"))
        == originalSkill)
    try fixture.success(["marketplace", "remove", "base", "--apply"], directory: project)
    #expect(!fm.fileExists(atPath: codex.path))
    #expect(fm.fileExists(atPath: claude.path))
    if fm.fileExists(atPath: nativeConfig) {
      #expect(!(try String(contentsOfFile: nativeConfig, encoding: .utf8).contains("relay")))
    }
    try fixture.success(["marketplace", "remove", "extra", "--apply"], directory: project)
    #expect(!fm.fileExists(atPath: claude.path))
    #expect(
      try fixture.success(["marketplace", "installed"], directory: project).stdout
        .contains("No marketplace packages installed."))
  }

  @Test func metadataOnlyRecordsTheReleaseUntilMembersAreSelected() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("toolkit", version: "1.0.0", members: ["scan"])
    let project = try market.consumer("metadata")
    let install = ["marketplace", "install", "toolkit", "--catalog", "team"]
    let skill = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    try fixture.success(install + ["--metadata-only", "--apply"], directory: project)
    let deps = try fixture.success(["marketplace", "deps"], directory: project)
    #expect(deps.stdout.contains("toolkit  locked 1.0.0"))
    #expect(!FileManager.default.fileExists(atPath: skill.path))
    try fixture.success(install + ["--agent", "codex", "--apply"], directory: project)
    #expect(FileManager.default.fileExists(atPath: skill.path))
  }

  @Test func exactMixedPackageKeepsItsExistingUpgradeAndPreviewContract() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("toolkit", version: "1.0.0", members: ["scan", "relay"])
    let project = try market.consumer("legacy")
    let install = [
      "marketplace", "install", "toolkit", "--catalog", "team", "--agent", "codex",
      "--package-version", "1.0.0",
    ]
    let preview = try fixture.success(install + ["--json"], directory: project).json()
    #expect(preview["schemaVersion"] as? Int == 2)
    #expect(preview["marketplaceChanges"] != nil)
    let components = try #require(preview["components"] as? [[String: Any]])
    let relay = try #require(components.first { $0["name"] as? String == "relay" })
    let native = try #require(relay["path"] as? String)
    try fixture.success(install + ["--apply"], directory: project)
    #expect(FileManager.default.fileExists(atPath: native))
    try market.publish("toolkit", version: "2.0.0", members: ["scan", "relay"])
    try fixture.success(["marketplace", "upgrade", "toolkit", "--apply"], directory: project)
    let installed = try fixture.success(["marketplace", "installed"], directory: project)
    #expect(installed.stdout.contains("toolkit  toolkit  2.0.0"))
    try market.publish("library", version: "1.0.0", members: ["scan"])
    try market.publish(
      "toolkit", version: "3.0.0", members: ["scan", "relay"], dependencies: ["library@1.0.0"])
    try fixture.success(["marketplace", "upgrade", "toolkit", "--apply"], directory: project)
    let deps = try fixture.success(["marketplace", "deps"], directory: project)
    #expect(deps.stdout.contains("toolkit  locked 3.0.0"))
    #expect(deps.stdout.contains("library  locked 1.0.0"))
    #expect(try String(contentsOfFile: native, encoding: .utf8).contains("relay"))
    try fixture.success(["marketplace", "remove", "toolkit", "--apply"], directory: project)
    let skill = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    #expect(!FileManager.default.fileExists(atPath: skill.path))
  }

  private func nodePackage(_ node: [String: Any]) -> String? {
    (node["id"] as? [String: Any])?["package"] as? String
  }
}

private struct MarketplaceFixture {
  let fixture: CLIFixture
  let directory: URL

  init(
    _ fixture: CLIFixture, catalog: URL? = nil, skillBody: String = "Original scan contents"
  ) throws {
    self.fixture = fixture
    directory = catalog ?? fixture.home.appendingPathComponent("catalog")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try fixture.success([
      "marketplace", "register", "team", "--scope", "user", "--directory",
      catalog?.path ?? "catalog",
    ])
    try fixture.writeManifest(
      """
      version: 1
      sources:
        local:
          path: \(fixture.source.path.debugDescription)
      components:
        - kind: skills
          source: local
          select: [scan]
          mode: copy
          agents: [codex]
        - kind: mcpServer
          name: relay
          agents: [codex]
          transport:
            kind: stdio
            executable: unpublished-fixture-relay
      """)
    try fixture.skill("scan", body: skillBody)
    try fixture.commit()
    try fixture.success(["update", "--apply"])
  }

  func publish(
    _ name: String, version: String, members: [String], dependencies: [String] = []
  ) throws {
    let report = try fixture.success(["components", "list", "--json"]).json()
    let components = try #require(report["components"] as? [[String: Any]])
    let selections = try members.flatMap { name -> [String] in
      let component = try #require(components.first { $0["name"] as? String == name })
      return ["--component", try #require(component["identity"] as? String)]
    }
    let archive = fixture.root.appendingPathComponent("\(name)-\(version).bundle").path
    try fixture.success(
      ["bundle", "export", archive, "--name", name, "--package-version", version]
        + selections + dependencies.flatMap { ["--dependency", $0] })
    let inspected = try fixture.success(["bundle", "inspect", archive])
    for dependency in dependencies {
      let requirement = dependency.replacingOccurrences(of: "@", with: "  ")
      #expect(inspected.stdout.contains("Requires " + requirement))
    }
    try fixture.success(["marketplace", "publish", archive, "--catalog", "team"])
  }

  func consumer(_ name: String) throws -> URL {
    let project = fixture.root.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    return project
  }
}

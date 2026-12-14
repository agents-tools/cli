import Foundation
import Testing

struct MarketplaceExecutableTests {
  @Test func codexPluginMarketplaceExportsChosenCategory() throws {
    let fixture = try CLIFixture()
    let project = fixture.root.appendingPathComponent("author")
    try fixture.success([
      "package", "bundle", "init", project.path, "--name", "team-tools", "--package-version",
      "1.0.0",
    ])
    let spec = project.appendingPathComponent("author-package.json")
    var document = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: spec)) as? [String: Any])
    var package = try #require(document["package"] as? [String: Any])
    package["author"] = "Example Team"
    package["description"] = "Shared project tools"
    document["package"] = package
    try JSONSerialization.data(withJSONObject: document).write(to: spec)

    let output = fixture.root.appendingPathComponent("distribution")
    let command = [
      "package", "bundle", "export-plugin", "--target", "codex", "--marketplace", "team",
    ]
    let missing = try fixture.run(command + ["--output", output.path], directory: project)
    #expect(missing.status != 0 && missing.stderr.contains("--category"))
    #expect(!FileManager.default.fileExists(atPath: output.path))
    try fixture.success(
      command + ["--category", "Productivity", "--output", output.path], directory: project)
    let listing = output.appendingPathComponent(".agents/plugins/marketplace.json")
    let catalog = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: listing)) as? [String: Any])
    let plugins = try #require(catalog["plugins"] as? [[String: Any]])
    #expect(plugins.first?["category"] as? String == "Productivity")
  }

  @Test func directoryPublicationUsesTheSelectedScopeBeforeWriting() throws {
    let fixture = try CLIFixture()
    let author = fixture.root.appendingPathComponent("author")
    try fixture.success([
      "package", "bundle", "init", author.path, "--name", "team-kit", "--package-version", "1.0.0",
    ])
    let archive = fixture.root.appendingPathComponent("team.agentsbundle")
    try fixture.success(["package", "bundle", "pack", "--output", archive.path], directory: author)
    let catalog = fixture.root.appendingPathComponent("catalog")
    try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: false)

    let rule = fixture.root.appendingPathComponent("source-policy.yaml")
    try Data("version: 1\nallow: [inline]\n".utf8).write(to: rule)
    try fixture.success(["policy", "source", "set", rule.path, "--scope", "project", "--apply"])
    let publish = ["package", "catalog", "publish", archive.path, "--directory", catalog.path]
    let denied = try fixture.run(publish + ["--scope", "project"])
    #expect(denied.status != 0 && denied.stderr.contains("project"))
    #expect(try FileManager.default.contentsOfDirectory(atPath: catalog.path).isEmpty)
    try fixture.success(publish + ["--scope", "user"])
    let release = catalog.appendingPathComponent("releases/team-kit/1.0.0/package.bundle")
    #expect(try Data(contentsOf: release) == Data(contentsOf: archive))
  }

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
      ["package", "resolve", "starter", "--json"] + source, directory: project
    ).json()
    let nodes = try #require(discovery["nodes"] as? [[String: Any]])
    let shared = try #require(nodes.first { nodePackage($0) == "shared" })
    #expect(shared["eligible"] as? String == "1.0.0")
    #expect(shared["latest"] as? String == "2.0.0")
    #expect(shared["locked"] == nil)
    #expect(!fm.fileExists(atPath: state.path))

    let ordinaryPreview = try fixture.success(
      ["package", "install", "starter", "--agent", "codex", "--json"] + source,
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
        "package", "install", "starter", "--agent", "codex", "--requirement", "9.0.0",
        "--apply",
      ]
        + source, directory: project)
    #expect(invalid.status != 0)
    #expect(!fm.fileExists(atPath: state.path))

    let add =
      ["package", "install", "starter", "--alias", "base"] + source + [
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
      ["package", "install", "extension", "--alias", "extra", "--apply"] + source + [
        "--agent", "claude-code", "--member", "shared/skills/scan",
      ], directory: project)
    #expect(fm.fileExists(atPath: claude.path))

    let installed = try fixture.success(["package", "list"], directory: project)
    #expect(installed.stdout.contains("base  starter  1.0.0"))
    #expect(installed.stdout.contains("extra  extension  1.0.0"))
    let why = try fixture.success(["package", "why", "shared"], directory: project)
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
      ["package", "catalog", "add", "team", "--directory", shadow.path], directory: project)
    let rebound = try fixture.run(add + ["--apply"], directory: project)
    #expect(rebound.status != 0)
    #expect(try Data(contentsOf: lock) == previousLock)
    try fixture.success(["package", "catalog", "remove", "team"], directory: project)

    let updatedAuthor = try CLIFixture()
    let updatedMarket = try MarketplaceFixture(
      updatedAuthor, catalog: market.directory, skillBody: "Upgraded scan contents")
    try updatedMarket.publish("shared", version: "1.1.0", members: ["scan"])
    let outdated = try fixture.success(["package", "outdated", "base"], directory: project)
    #expect(outdated.stdout.contains("locked 1.0.0  eligible 1.1.0  latest 2.0.0"))
    let upgrade = ["package", "upgrade", "base"]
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
    let deps = try fixture.success(["package", "deps"], directory: project)
    #expect(deps.stdout.contains("shared  locked 1.1.0"))
    try coldFixture.success(["install"])
    #expect(try Data(contentsOf: coldLock) == previousLock)
    #expect(
      try Data(contentsOf: cold.appendingPathComponent(".agents/skills/scan/SKILL.md"))
        == originalSkill)
    try fixture.success(["package", "remove", "base", "--apply"], directory: project)
    #expect(!fm.fileExists(atPath: codex.path))
    #expect(fm.fileExists(atPath: claude.path))
    if fm.fileExists(atPath: nativeConfig) {
      #expect(!(try String(contentsOfFile: nativeConfig, encoding: .utf8).contains("relay")))
    }
    try fixture.success(["package", "remove", "extra", "--apply"], directory: project)
    #expect(!fm.fileExists(atPath: claude.path))
    #expect(
      try fixture.success(["package", "list"], directory: project).stdout
        .contains("No marketplace packages installed."))
  }

  @Test func metadataOnlyRecordsTheReleaseUntilMembersAreSelected() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("toolkit", version: "1.0.0", members: ["scan"])
    let project = try market.consumer("metadata")
    let install = ["package", "install", "toolkit", "--catalog", "team"]
    let skill = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    try fixture.success(install + ["--metadata-only", "--apply"], directory: project)
    let deps = try fixture.success(["package", "deps"], directory: project)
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
      "package", "install", "toolkit", "--catalog", "team", "--agent", "codex",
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
    try fixture.success(["package", "upgrade", "toolkit", "--apply"], directory: project)
    let installed = try fixture.success(["package", "list"], directory: project)
    #expect(installed.stdout.contains("toolkit  toolkit  2.0.0"))
    try market.publish("library", version: "1.0.0", members: ["scan"])
    try market.publish(
      "toolkit", version: "3.0.0", members: ["scan", "relay"], dependencies: ["library@1.0.0"])
    try fixture.success(["package", "upgrade", "toolkit", "--apply"], directory: project)
    let deps = try fixture.success(["package", "deps"], directory: project)
    #expect(deps.stdout.contains("toolkit  locked 3.0.0"))
    #expect(deps.stdout.contains("library  locked 1.0.0"))
    #expect(try String(contentsOfFile: native, encoding: .utf8).contains("relay"))
    try fixture.success(["package", "remove", "toolkit", "--apply"], directory: project)
    let skill = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    #expect(!FileManager.default.fileExists(atPath: skill.path))
  }

  @Test func savesSelectedRecipientsThenDeploysOfflineFromTheLock() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("toolkit", version: "1.0.0", members: ["scan"])
    let project = try market.consumer("consumer")
    let install = [
      "package", "install", "toolkit", "--catalog", "team", "--agent", "codex", "--lock-only",
    ]
    let fm = FileManager.default
    let target = project.appendingPathComponent(".agents/skills/scan/SKILL.md")
    let lock = project.appendingPathComponent(".agent/agents.resolved")
    let preview = try fixture.success(install + ["--json"], directory: project).json()
    let digest = try #require(preview["pendingDigest"] as? String)
    #expect(digest.hasPrefix("sha256:") && digest.dropFirst(7).count == 64)
    #expect(!fm.fileExists(atPath: lock.path))
    try fixture.success(install + ["--apply"], directory: project)
    #expect(fm.fileExists(atPath: lock.path))
    #expect(!fm.fileExists(atPath: target.path))
    let pending = try fixture.run(["doctor", "--ci", "--json"], directory: project)
    #expect(pending.status != 0 && pending.stdout.contains("pending-deployment"))
    try fm.moveItem(
      at: market.directory, to: fixture.root.appendingPathComponent("catalog-offline"))
    try fixture.success(["package", "deploy", "--json"], directory: project)
    #expect(!fm.fileExists(atPath: target.path))
    try fixture.success(["package", "deploy", "--apply"], directory: project)
    #expect(try String(contentsOf: target, encoding: .utf8).contains("Original scan contents"))
    try fixture.success(["doctor", "--ci"], directory: project)
  }

  @Test func stagesUnmodifiedArchiveAndBindsCredentialsToUserCatalogs() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("starter", version: "1.0.0", members: ["scan"])
    let archive = fixture.root.appendingPathComponent("starter-1.0.0.bundle")
    let directory = try market.consumer("static-market")
    let stage = ["package", "catalog", "stage", archive.path, "--directory", directory.path]
    let first = try fixture.success(stage)
    let index = directory.appendingPathComponent("marketplace.json")
    #expect(first.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == index.path)
    let bytes = try Data(contentsOf: index)
    let metadata = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    let releases = try #require(metadata["releases"] as? [[String: Any]])
    #expect(releases.count == 1)
    let path = try #require(releases.first?["archivePath"] as? String)
    #expect(
      try Data(contentsOf: directory.appendingPathComponent(path)) == Data(contentsOf: archive))
    try fixture.success(stage)
    #expect(try Data(contentsOf: index) == bytes)

    let indexURL = "https://catalog.example.invalid/team/marketplace.json"
    let register = ["package", "catalog", "add", "private-team", "--index", indexURL]
    try fixture.success(register + ["--scope", "project"])
    let search = [
      "package", "catalog", "search", "--catalog", "private-team", "--token-env",
      "private-team=UNSET_TEST_TOKEN",
    ]
    let untrusted = try fixture.run(search)
    #expect(untrusted.status != 0 && untrusted.stderr.contains("marketplace registration"))
    try fixture.success(register + ["--scope", "user"])
    let missingToken = try fixture.run(search)
    #expect(missingToken.status != 0 && missingToken.stderr.contains("empty or unset"))
  }

  @Test func publishesOnlyTheReviewedAuthorProject() throws {
    let fixture = try CLIFixture()
    let project = fixture.root.appendingPathComponent("starter-project")
    let catalog = fixture.root.appendingPathComponent("private-market")
    try FileManager.default.createDirectory(at: catalog, withIntermediateDirectories: true)
    try fixture.success([
      "package", "bundle", "init", project.path, "--name", "starter", "--package-version", "1.0.0",
    ])
    let review = try fixture.success(["package", "bundle", "pack"], directory: project)
    let line = try #require(review.stdout.split(separator: "\n").first { $0.hasPrefix("Digest  ") })
    let digest = String(line.dropFirst("Digest  ".count))
    let publish = [
      "package", "bundle", "pack", "--publish-to", catalog.path, "--reviewed-digest", digest,
    ]
    try fixture.success(publish, directory: project)
    let skill = project.appendingPathComponent("skills/getting-started/SKILL.md")
    var bytes = try Data(contentsOf: skill)
    bytes.append(Data("\nChanged after review.\n".utf8))
    try bytes.write(to: skill)
    let stale = try fixture.run(publish, directory: project)
    #expect(stale.status != 0)
    #expect(
      !FileManager.default.fileExists(
        atPath: project.appendingPathComponent(".agent/agents.resolved").path))
    let verified = try fixture.success(
      ["package", "catalog", "verify", "--directory", catalog.path], directory: project)
    #expect(verified.stdout.contains(digest))
  }

  @Test func reviewedMarketplaceAndBundlePathsDispatchWithSelectedRecipients() throws {
    let fixture = try CLIFixture()
    let market = try MarketplaceFixture(fixture)
    try market.publish("toolkit", version: "1.0.0", members: ["scan"])
    let install = ["package", "install", "toolkit", "--catalog", "team", "--agent", "codex"]
    let archive = fixture.root.appendingPathComponent("toolkit-1.0.0.bundle").path

    let graph = try consumer("graph-lifecycle")
    try fixture.success(
      install + ["--requirement", "1.0.0", "--lock-only", "--json"], directory: graph)
    #expect(!FileManager.default.fileExists(atPath: graph.appendingPathComponent("events").path))

    try fixture.success(
      install + ["--requirement", "1.0.0", "--lock-only", "--apply"], directory: graph)
    let graphSkill = graph.appendingPathComponent(".agents/skills/scan/SKILL.md")
    #expect(!FileManager.default.fileExists(atPath: graphSkill.path))
    try fixture.success(["package", "lock", "--apply"], directory: graph)
    try fixture.success(["package", "deploy", "--apply"], directory: graph)
    #expect(FileManager.default.fileExists(atPath: graphSkill.path))
    #expect(
      !FileManager.default.fileExists(
        atPath: graph.appendingPathComponent(".claude/skills/scan/SKILL.md").path))
    try fixture.success(["package", "remove", "toolkit", "--apply"], directory: graph)
    #expect(!FileManager.default.fileExists(atPath: graphSkill.path))
    #expect(
      try events(graph) == [
        "pre-install", "post-install", "pre-update", "post-update",
        "pre-install", "post-install", "pre-uninstall", "post-uninstall",
      ])

    let leaf = try consumer("leaf-lifecycle")
    try fixture.success(install + ["--apply"], directory: leaf)
    try fixture.success(["package", "remove", "toolkit", "--apply"], directory: leaf)
    #expect(try events(leaf) == ["pre-install", "post-install", "pre-uninstall", "post-uninstall"])

    let bundle = try consumer("bundle-lifecycle")
    let importBundle = ["package", "bundle", "import", archive, "--agent", "claude-code"]
    try fixture.success(["package", "bundle", "inspect", archive], directory: bundle)
    try fixture.success(importBundle + ["--json"], directory: bundle)
    #expect(!FileManager.default.fileExists(atPath: bundle.appendingPathComponent("events").path))
    try fixture.success(importBundle + ["--apply"], directory: bundle)
    #expect(
      FileManager.default.fileExists(
        atPath: bundle.appendingPathComponent(".claude/skills/scan/SKILL.md").path))
    #expect(
      !FileManager.default.fileExists(
        atPath: bundle.appendingPathComponent(".agents/skills/scan/SKILL.md").path))
    #expect(try events(bundle) == ["pre-install", "post-install"])

    func consumer(_ name: String) throws -> URL {
      let project = try market.consumer(name)
      let state = project.appendingPathComponent(".agent")
      try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
      let entries = [
        "pre-install", "post-install", "pre-update", "post-update", "pre-uninstall",
        "post-uninstall",
      ].map { event in
        #"  \#(event): [{type: command, run: 'printf "%s\n" \#(event) >> events'}]"#
      }.joined(separator: "\n")
      try Data(("version: 1\nlifecycle:\n" + entries + "\n").utf8).write(
        to: state.appendingPathComponent("agents.yaml"))
      try fixture.grantLifecycleTrust(in: project)
      return project
    }

    func events(_ project: URL) throws -> [String] {
      try String(contentsOf: project.appendingPathComponent("events"), encoding: .utf8)
        .split(separator: "\n").map(String.init)
    }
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
      "package", "catalog", "add", "team", "--scope", "user", "--directory",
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
    let report = try fixture.success(["component", "list", "--json"]).json()
    let components = try #require(report["components"] as? [[String: Any]])
    let selections = try members.flatMap { name -> [String] in
      let component = try #require(components.first { $0["name"] as? String == name })
      return ["--component", try #require(component["identity"] as? String)]
    }
    let archive = fixture.root.appendingPathComponent("\(name)-\(version).bundle").path
    try fixture.success(
      ["package", "bundle", "export", archive, "--name", name, "--package-version", version]
        + selections + dependencies.flatMap { ["--dependency", $0] })
    let inspected = try fixture.success(["package", "bundle", "inspect", archive])
    for dependency in dependencies {
      let requirement = dependency.replacingOccurrences(of: "@", with: "  ")
      #expect(inspected.stdout.contains("Requires " + requirement))
    }
    try fixture.success(["package", "catalog", "publish", archive, "--catalog", "team"])
  }

  func consumer(_ name: String) throws -> URL {
    let project = fixture.root.appendingPathComponent(name)
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    return project
  }
}

extension MarketplaceExecutableTests {
  @Test func reconciliationDoesNotRequireACatalog() throws {
    let fixture = try CLIFixture()
    let report = try fixture.success(["package", "resolve", "--json"]).json()
    #expect((report["roots"] as? [Any])?.isEmpty == true)
    #expect(!FileManager.default.fileExists(atPath: fixture.state("").path))
  }

  @Test(arguments: [
    ["package", "catalog", "add", "team", "--directory", ".", "--ref", "main"],
    [
      "package", "catalog", "add", "team", "--index", "https://example.invalid/index.json",
      "--subpath", "catalog",
    ],
    ["package", "catalog", "add", "team"],
    ["package", "catalog", "verify", "--git", "x", "--directory", "x"],
    ["package", "catalog", "verify", "--index", "http://example.invalid/index.json"],
    ["package", "catalog", "search", "--ref", "main", "--directory", "."],
    ["package", "catalog", "search", "--directory", "https://example.invalid/catalog"],
    ["package", "catalog", "search"],
    ["package", "install", "tools", "--metadata-only"],
    ["package", "resolve", "tools"],
    ["package", "resolve", "--directory", "."],
    ["package", "catalog", "search", "--catalog", "team", "--directory", "."],
    ["package", "catalog", "publish", "team.bundle", "--git", "example.invalid/team"],
    ["package", "bundle", "pack", "--publish-to", "."],
    [
      "package", "install", "tools", "--catalog", "team", "--metadata-only", "--package-version",
      "1.0.0", "--requirement", "1.0.0",
    ],
    [
      "package", "install", "tools", "--catalog", "team", "--metadata-only", "--lock-only",
      "--binding", "key=KEY",
    ],
    ["package", "upgrade", "tools", "--lock-only", "--binding", "key=KEY"],
    ["package", "remove", "tools", "--lock-only", "--binding", "key=KEY"],
  ])
  func incompatiblePackageOptionsFailBeforeWriting(arguments: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(arguments)
    #expect(result.status == 64 && result.stdout.isEmpty, "\(arguments): \(result.stderr)")
    #expect(!FileManager.default.fileExists(atPath: fixture.state("").path))
  }
}

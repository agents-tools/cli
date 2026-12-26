import Foundation
import KagomeCore
import KagomeCredentials
import Testing

@testable import CLI

struct ExecutableTests {
  @Test(arguments: ["project", "user"], ["link", "copy"])
  func lifecycle(scope: String, mode: String) throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    try fixture.commit()
    let scopeArguments = ["--scope", scope]
    try fixture.success(
      [
        "skill", "add", fixture.source.path, "demo", "--agent", "codex", "--mode", mode,
        "--branch", "main", "--path", "skills",
      ] + scopeArguments)
    let list = try fixture.success(["skill", "list", "--json"] + scopeArguments).json()
    #expect(Set(list.keys) == ["schemaVersion", "kind", "scope", "skills"])
    #expect(list["schemaVersion"] as? Int == 1 && list["kind"] as? String == "installed")
    #expect(list["scope"] as? String == scope)
    let rows = try #require(list["skills"] as? [[String: Any]])
    let item = try #require(rows.first)
    #expect(rows.count == 1)
    #expect(Set(item.keys) == ["name", "agent", "path", "source", "installed", "status", "mode"])
    #expect(item["name"] as? String == "demo" && item["agent"] as? String == "codex")
    #expect(item["mode"] as? String == mode && item["installed"] as? Bool == true)
    let installed = URL(fileURLWithPath: try #require(item["path"] as? String))
    #expect(installed.path.hasPrefix(fixture.root.path))
    let humanList = try fixture.success(["skill", "list"] + scopeArguments).stdout
    let displayPath = scope == "user" ? "~/.codex/skills/demo" : ".agents/skills/demo"
    #expect(humanList.contains(displayPath))
    #expect(!humanList.contains(installed.path))
    let lock = try Data(contentsOf: fixture.state("facet.lock", scope: scope))
    let ledger = try JSONDecoder().decode(ResolvedLedger.self, from: lock)
    #expect(ledger.deployments.map(\.route) == ["agents/skill"])
    let declaration = try Data(contentsOf: fixture.state("facet.yaml", scope: scope))
    try FileManager.default.removeItem(at: installed)
    let missing = try fixture.success(["doctor", "--json"] + scopeArguments).json()
    let roots = try #require(missing["roots"] as? [[String: Any]])
    let checks = try #require(roots.first?["checks"] as? [[String: Any]])
    #expect(checks.contains { $0["id"] as? String == "missing" })
    try fixture.success(["install"] + scopeArguments)
    #expect(try Data(contentsOf: fixture.state("facet.lock", scope: scope)) == lock)
    let file = installed.appendingPathComponent("SKILL.md")
    let original = try Data(contentsOf: file)
    try fixture.skill(body: "Updated upstream content")
    try fixture.commit()
    let human = try fixture.success(["update"] + scopeArguments)
    #expect(human.stdout.contains("-Original content"))
    #expect(human.stdout.contains("+Updated upstream content"))
    let preview = try fixture.success(["update", "--json"] + scopeArguments).json()
    #expect(
      Set(preview.keys) == [
        "schemaVersion", "scope", "changed", "skills", "instructions", "lockMissing", "components",
      ])
    #expect(preview["schemaVersion"] as? Int == 1 && preview["changed"] as? Bool == true)
    let updates = try #require(preview["skills"] as? [[String: Any]])
    let update = try #require(updates.first)
    #expect(
      Set(update.keys) == [
        "name", "source", "changed", "oldRevision", "newRevision", "oldHash", "newHash", "files",
        "membership", "lockMissing",
      ])
    #expect(update["oldRevision"] as? String != update["newRevision"] as? String)
    let files = try #require(update["files"] as? [[String: Any]])
    let change = try #require(
      files.first { ($0["path"] as? String)?.hasSuffix("SKILL.md") == true })
    #expect(Set(change.keys) == ["path", "before", "after"])
    let before = try #require(change["before"] as? [String: Any])
    let after = try #require(change["after"] as? [String: Any])
    #expect(
      Set(before.keys) == ["kind", "base64", "executable"] && before["kind"] as? String == "file")
    #expect(Data(base64Encoded: try #require(before["base64"] as? String)) == original)
    #expect(try Data(contentsOf: file) == original)
    #expect(try Data(contentsOf: fixture.state("facet.lock", scope: scope)) == lock)
    #expect(try Data(contentsOf: fixture.state("facet.yaml", scope: scope)) == declaration)
    let applied = try fixture.success(["update", "--apply"] + scopeArguments)
    let diffIndex = try #require(applied.stdout.range(of: "+Updated upstream content")?.lowerBound)
    let appliedIndex = try #require(applied.stdout.range(of: "Updated ")?.lowerBound)
    #expect(diffIndex < appliedIndex)
    #expect(
      try Data(contentsOf: file) == Data(base64Encoded: try #require(after["base64"] as? String)))
    let clean = try fixture.success(["update", "--json"] + scopeArguments).json()
    #expect(clean["changed"] as? Bool == false)
    try fixture.success(["skill", "remove", "demo"] + scopeArguments)
    #expect(!FileManager.default.fileExists(atPath: installed.path))
    let empty = try fixture.success(["skill", "list", "--json"] + scopeArguments).json()
    #expect((empty["skills"] as? [Any])?.isEmpty == true)
  }

  @Test(arguments: [false, true])
  func userSkillsInstallInPrivateHostDirectories(useXDGConfigHome: Bool) throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    try fixture.commit()

    let xdgConfigHome = fixture.root.appendingPathComponent("config")
    let environment = useXDGConfigHome ? ["XDG_CONFIG_HOME": xdgConfigHome.path] : [:]
    let targets = [
      ("cursor", "~/.cursor/skills/demo"),
      ("gemini-cli", "~/.gemini/skills/demo"),
      (
        "opencode",
        useXDGConfigHome
          ? xdgConfigHome.appendingPathComponent("opencode/skills/demo").path
          : "~/.config/opencode/skills/demo"
      ),
    ]
    let scope = ["--scope", "user"]
    let recipients = targets.flatMap { agent, _ in ["--agent", agent] }
    try fixture.success(
      ["skill", "add", fixture.source.path, "demo", "--mode", "copy"] + scope + recipients,
      environment: environment)
    let shared = fixture.home.appendingPathComponent(".agents/skills")
    #expect(!FileManager.default.fileExists(atPath: shared.path))

    let list = try fixture.success(["skill", "list"] + scope, environment: environment).stdout
    let installed = try fixture.success(
      ["skill", "list", "--json"] + scope, environment: environment
    ).json()
    let rows = try #require(installed["skills"] as? [[String: Any]])
    #expect(rows.count == targets.count)
    let directories = try targets.map { agent, displayPath in
      let directory =
        displayPath.hasPrefix("~/")
        ? fixture.home.appendingPathComponent(String(displayPath.dropFirst(2)))
        : URL(fileURLWithPath: displayPath)
      let row = try #require(rows.first { $0["agent"] as? String == agent })
      #expect(row["path"] as? String == directory.path)
      #expect(row["installed"] as? Bool == true)
      #expect(list.contains(displayPath))
      #expect(
        try Data(contentsOf: directory.appendingPathComponent("SKILL.md"))
          == Data(contentsOf: fixture.source.appendingPathComponent("skills/demo/SKILL.md")))
      return directory
    }

    try fixture.success(
      ["skill", "remove", "demo"] + scope + recipients, environment: environment)
    for directory in directories {
      #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
    #expect(!FileManager.default.fileExists(atPath: shared.path))
    let empty = try fixture.success(
      ["skill", "list", "--json"] + scope, environment: environment
    ).json()
    #expect((empty["skills"] as? [Any])?.isEmpty == true)
  }

  @Test func sourceDiscoveryAndAllMembership() throws {
    let fixture = try CLIFixture()
    try fixture.skill("one")
    try fixture.skill("two")
    try fixture.commit()
    let available = try fixture.success(["skill", "add", fixture.source.path])
    #expect(available.stdout.contains("one") && available.stdout.contains("two"))
    #expect(available.stdout.contains("--all"))
    #expect(!FileManager.default.fileExists(atPath: fixture.state("facet.yaml").path))
    let list = try fixture.success([
      "skill", "list", fixture.source.path, "--full-depth", "--path", "skills", "--json",
    ]).json()
    #expect(Set(list.keys) == ["schemaVersion", "kind", "scope", "source", "skills"])
    #expect(list["kind"] as? String == "source")
    let skills = try #require(list["skills"] as? [[String: Any]])
    #expect(skills.compactMap { $0["name"] as? String } == ["one", "two"])
    #expect(Set(try #require(skills.first).keys) == ["name", "description", "path", "skillFile"])
    try fixture.success(["skill", "add", fixture.source.path, "--all", "--mode", "copy"])
    try fixture.skill("three")
    try fixture.commit()
    try fixture.success(["skill", "update", "--apply"])
    let expanded = try fixture.success(["skill", "list", "--json"]).json()
    #expect((expanded["skills"] as? [[String: Any]])?.count == 6)
    try fixture.success(["skill", "remove", "one", "--agent", "codex"])
    let filtered = try fixture.success(["skill", "list", "--agent", "codex", "--json"]).json()
    #expect((filtered["skills"] as? [[String: Any]])?.count == 2)
    try fixture.success(["skill", "remove", "one"])
    try fixture.success(["skill", "update", "--apply"])
    let remaining = try fixture.success(["skill", "list", "--json"]).json()
    #expect((remaining["skills"] as? [[String: Any]])?.count == 4)
  }

  @Test func namedUpdateAndDrift() throws {
    let fixture = try CLIFixture()
    try fixture.skill("one")
    try fixture.skill("two")
    try fixture.commit()
    try fixture.success([
      "skill", "add", fixture.source.path, "--all", "--mode", "copy", "--agent", "codex",
    ])
    let one = fixture.project.appendingPathComponent(".agents/skills/one/SKILL.md")
    let two = fixture.project.appendingPathComponent(".agents/skills/two/SKILL.md")
    let oldTwo = try Data(contentsOf: two)
    try Data("Local drift\n".utf8).write(to: one)
    try fixture.skill("one", body: "New one")
    try fixture.skill("two", body: "New two")
    try fixture.commit()
    let preview = try fixture.success(["skill", "update", "one"])
    #expect(preview.stdout.contains("-Local drift"))
    #expect(preview.stdout.contains("+New one"))
    #expect(!preview.stdout.contains("+New two"))
    try fixture.success(["skill", "update", "one", "--apply"])
    #expect(try Data(contentsOf: two) == oldTwo)
    #expect(try String(contentsOf: one, encoding: .utf8).contains("New one"))
  }

  @Test func doctorRootsAndReadOnlySchema() throws {
    let fixture = try CLIFixture()
    let report = try fixture.success([
      "doctor", "--root", fixture.project.path, fixture.source.path, "--json",
    ]).validatedJSON(schema: "doctor")
    #expect(Set(report.keys) == ["schemaVersion", "ok", "roots", "paths"])
    #expect(report["schemaVersion"] as? Int == 1 && report["ok"] as? Bool == true)
    let roots = try #require(report["roots"] as? [[String: Any]])
    #expect(roots.count == 2)
    for root in roots {
      #expect(Set(root.keys) == ["root", "scope", "ok", "checks", "paths"])
      #expect(root["scope"] as? String == "project")
      #expect((root["checks"] as? [Any])?.isEmpty == true)
    }
    #expect(!FileManager.default.fileExists(atPath: fixture.state("facet.yaml").path))
    #expect(
      !FileManager.default.fileExists(
        atPath: fixture.project.appendingPathComponent(".agents/.facet").path)
    )
    try fixture.skill()
    try fixture.commit()
    try fixture.success([
      "skill", "add", fixture.source.path, "--mode", "copy", "--agent", "codex",
    ])
    try fixture.skill(body: "Dirty working tree")
    let dirty = try fixture.success(["doctor", "--json"]).json()
    let dirtyRoots = try #require(dirty["roots"] as? [[String: Any]])
    let checks = try #require(dirtyRoots.first?["checks"] as? [[String: Any]])
    let check = try #require(checks.first)
    #expect(Set(check.keys) == ["kind", "id", "status", "message", "path"])
    #expect(check["id"] as? String == "uncommitted-source")
    #expect(check["status"] as? String == "warning" && dirty["ok"] as? Bool == true)
  }

  @Test func initializationAndEditableSource() throws {
    let fixture = try CLIFixture()
    try fixture.success(["skill", "init", "demo"], directory: fixture.source)
    try fixture.success([
      "skill", "add", fixture.source.path, "--mode", "edit", "--agent", "codex",
    ])
    let target = fixture.project.appendingPathComponent(".agents/skills/demo")
    #expect(try target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true)
    try fixture.success(["skill", "init"], directory: fixture.home)
    #expect(
      FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("SKILL.md").path))
    let existing = try fixture.run(["skill", "init"], directory: fixture.home)
    #expect(existing.status == 1 && existing.stderr.contains("already exists"))
  }

  @Test func doctorReportsTheCompleteResolvedPathTable() throws {
    let fixture = try CLIFixture()
    let xdg = fixture.root.appendingPathComponent("config")
    let override = fixture.root.appendingPathComponent("cache")
    let inputs = ["XDG_CONFIG_HOME": xdg.path, "KAGOME_CACHE_HOME": override.path]
    let json = try fixture.success(["doctor", "--json"], environment: inputs)
      .validatedJSON(schema: "doctor")
    let paths = try #require(json["paths"] as? [[String: String]])
    let config = xdg.appendingPathComponent("kagome")
    let data = fixture.home.appendingPathComponent(".local/share/kagome")
    let state = fixture.home.appendingPathComponent(".local/state/kagome")
    let authored = fixture.home.appendingPathComponent(".agents")
    let credentials = try CredentialPaths(environment: fixture.environment)
    var expected = [
      [
        "name": "credentials", "path": data.appendingPathComponent("credentials/cli").path,
        "source": "default",
      ],
      ["name": "app", "path": credentials.appRoot.path, "source": "default"],
    ]
    for (name, base, source, children) in [
      (
        "config", config, "xdg",
        [
          "facet.yaml", "facet.lock", "policy.yaml", "remotes.yaml", ".remotes.lock",
          "marketplaces.yaml", "kago.json", ".kago-config.lock",
        ]
      ),
      ("data", data, "default", ["deployed", "packages", "bin"]),
      (
        "state", state, "default",
        [
          "installed.json", "materializations.json", "cursor-host-plugins.json",
          "transaction.json", "transaction.new", "scope.lock", "git-refs.pending",
          "recovery", "lifecycle/receipts.json", "shims.json", ".shims.lock",
        ]
      ),
      ("cache", override, "override", ["git", "http", "bundles"]),
      ("authored", authored, "default", ["skills", "instructions"]),
    ] {
      expected.append(["name": name, "path": base.path, "source": source])
      expected += children.map {
        ["name": $0, "path": base.appendingPathComponent($0).path, "source": source]
      }
    }
    #expect(
      paths.filter { $0["name"] != "runtime" }.sorted { $0["name"]! < $1["name"]! }
        == expected.sorted { $0["name"]! < $1["name"]! })
    let runtime = paths.filter { $0["name"] == "runtime" }
    #expect(runtime.count == 1 && runtime.first?["source"] == "default")
    #expect(runtime.first?["path"]?.hasPrefix("/") == true)

    let human = try fixture.success(["doctor"], environment: inputs)
    for row in paths {
      let name = try #require(row["name"])
      let path = try #require(row["path"])
      let source = try #require(row["source"])
      #expect(human.stdout.contains("  \(name)  \(path)  (\(source))\n"))
    }
    #expect(!FileManager.default.fileExists(atPath: xdg.path))
    #expect(!FileManager.default.fileExists(atPath: override.path))
  }

  @Test func doctorReportsCanonicalAppCredentialsWithOverriddenHome() throws {
    let fixture = try CLIFixture()
    let report = try fixture.success(["doctor", "--scope", "user", "--json"])
      .validatedJSON(schema: "doctor")
    let paths = try #require(report["paths"] as? [[String: String]])
    let app = try #require(paths.first { $0["name"] == "app" })
    let credentials = try CredentialPaths(environment: fixture.environment)
    #expect(app["path"] == credentials.appRoot.path)
    #expect(
      app["path"] != fixture.home.appendingPathComponent(".local/share/kagome/credentials/app").path
    )
    let roots = try #require(report["roots"] as? [[String: Any]])
    #expect(roots.count == 1 && roots.first?["root"] as? String == fixture.home.path)
    #expect(roots.first?["paths"] == nil)
  }

  @Test func doctorReportsPathsForEachProjectAndResolvesThePrimaryOverlay() throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    try fixture.commit()
    let a = fixture.project.appendingPathComponent("project-a")
    let b = fixture.project.appendingPathComponent("project-b")
    try fixture.git(["worktree", "add", "-b", "secondary", a.path])
    let fm = FileManager.default
    try fm.createDirectory(at: b, withIntermediateDirectories: false)
    let arguments = ["doctor", "--root", "project-a", "project-b"]
    let report = try fixture.success(arguments + ["--json"]).validatedJSON(schema: "doctor")
    let roots = try #require(report["roots"] as? [[String: Any]])
    #expect(roots.map { $0["root"] as? String } == [a.path, b.path])
    let human = try fixture.success(arguments).stdout
    for (root, (project, overlayOwner)) in zip(
      roots, [(a, fixture.source.resolvingSymlinksInPath()), (b, b.resolvingSymlinksInPath())]
    ) {
      let expected = [
        ("facet.yaml", project.appendingPathComponent("facet.yaml").path),
        ("facet.lock", project.appendingPathComponent("facet.lock").path),
        ("facet.local.yaml", overlayOwner.appendingPathComponent("facet.local.yaml").path),
        ("policy.yaml", project.appendingPathComponent(".agents/policy.yaml").path),
        ("marketplaces.yaml", project.appendingPathComponent(".agents/marketplaces.yaml").path),
        ("state", project.appendingPathComponent(".agents/.facet").path),
        ("scope.lock", project.appendingPathComponent(".agents/.facet/scope.lock").path),
      ]
      let paths = try #require(root["paths"] as? [[String: String]])
      #expect(paths == expected.map { ["name": $0.0, "path": $0.1, "source": "default"] })
      let table = expected.map { "  \($0.0)  \($0.1)  (default)\n" }.joined()
      #expect(human.contains("\(project.lastPathComponent) (project)\n" + table))
      #expect(!fm.fileExists(atPath: project.appendingPathComponent(".agents").path))
    }
  }

  @Test(arguments: ["project", "user"])
  func doctorLeavesPendingRecoveryUnchanged(_ scope: String) throws {
    let fixture = try CLIFixture()
    let state = fixture.state("", scope: scope)
    let cache = fixture.state("cache/content", scope: scope)
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    let files = [
      fixture.state("transaction.new", scope: scope), fixture.state("facet.yaml", scope: scope),
      fixture.state("facet.lock", scope: scope), cache.appendingPathComponent("snapshot"),
    ]
    try fixture.writeUnstartedJournal(scope: scope)
    for (file, content) in zip(
      files.dropFirst(),
      [
        Data("incomplete declaration".utf8),
        Data("incomplete lock".utf8),
        Data([0, 255]),
      ])
    {
      try FileManager.default.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      try content.write(to: file)
    }
    let paths = try FileManager.default.subpathsOfDirectory(atPath: state.path).sorted()
    let before = try files.map { try Data(contentsOf: $0) }
    let remedy =
      scope == "user"
      ? "run 'facet install --scope user' to finish recovery"
      : "run 'facet install' in '\(fixture.project.path)' to finish recovery"
    for json in [false, true] {
      let result = try fixture.run(["doctor", "--scope", scope] + (json ? ["--json"] : []))
      #expect(result.status == 1 && result.stderr.isEmpty)
      if json {
        let report = try result.json()
        #expect(Set(report.keys) == ["schemaVersion", "ok", "roots", "paths"])
        #expect(report["ok"] as? Bool == false)
        let roots = try #require(report["roots"] as? [[String: Any]])
        #expect(roots.count == 1 && roots.first?["ok"] as? Bool == false)
        let checks = try #require(roots.first?["checks"] as? [[String: Any]])
        #expect(checks.count == 3)
        #expect(
          checks.compactMap { $0["kind"] as? String } == ["skills", "instructions", "components"])
        #expect(
          checks.compactMap { $0["id"] as? String } == [
            "pending-recovery", "pendingRecovery", "pending-recovery",
          ])
        for check in checks {
          #expect(Set(check.keys) == ["kind", "id", "status", "message", "path"])
          #expect(check["status"] as? String == "error")
          #expect((check["message"] as? String)?.contains(remedy) == true)
          #expect(check["path"] as? String == state.path)
        }
      } else {
        #expect(result.stdout.contains("skills error: Transaction recovery is pending"))
        #expect(result.stdout.contains("instructions error: Transaction recovery is pending"))
        #expect(result.stdout.contains(remedy))
        #expect(
          result.stdout.contains(scope == "user" ? "(~/.local/state/kagome)" : "(.agents/.facet)"))
      }
      #expect(try FileManager.default.subpathsOfDirectory(atPath: state.path).sorted() == paths)
      #expect(try files.map { try Data(contentsOf: $0) } == before)
    }
  }

  @Test func doctorNamesUserScopeRecoveryWhileAuditingProject() throws {
    let fixture = try CLIFixture()
    let state = fixture.state("", scope: "user")
    try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
    let journal = fixture.state("transaction.new", scope: "user")
    let journalBytes = try fixture.writeUnstartedJournal(scope: "user")
    let skill = fixture.home.appendingPathComponent(".codex/skills/demo/SKILL.md")
    try FileManager.default.createDirectory(
      at: skill.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("---\nname: demo\ndescription: Discoverable skill\n---\n\nBody\n".utf8)
      .write(to: skill)
    let message =
      "Transaction recovery is pending; run 'facet install --scope user' to finish recovery."
    let human = try fixture.run(["doctor", "--root", fixture.source.path])
    #expect(human.status == 1 && human.stderr.isEmpty)
    #expect(human.stdout.contains("\(fixture.source.path) (project)\n"))
    #expect(
      human.stdout.hasSuffix(
        "\n  instructions error: \(message) (~/.local/state/kagome)\n"
      ))
    let json = try fixture.run(["doctor", "--root", fixture.source.path, "--json"])
    #expect(json.status == 1 && json.stderr.isEmpty)
    let report = try json.json()
    #expect(report["ok"] as? Bool == false)
    let roots = try #require(report["roots"] as? [[String: Any]])
    let checks = try #require(roots.first?["checks"] as? [[String: String]])
    #expect(roots.first?["skillBudgets"] == nil)
    #expect(
      checks == [
        [
          "kind": "instructions", "id": "pendingRecovery", "status": "error",
          "message": message, "path": state.path,
        ]
      ])
    #expect(try Data(contentsOf: journal) == journalBytes)
  }

  @Test func previewDescribesEntryTypesAndDeletions() throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    let source = fixture.source.appendingPathComponent("skills/demo")
    try Data([0, 255]).write(to: source.appendingPathComponent("binary"))
    try FileManager.default.createSymbolicLink(
      atPath: source.appendingPathComponent("link").path, withDestinationPath: "SKILL.md")
    try Data("remove me".utf8).write(to: source.appendingPathComponent("obsolete"))
    try fixture.commit()
    try fixture.success([
      "skill", "add", fixture.source.path, "--mode", "copy", "--agent", "codex",
    ])
    let target = fixture.project.appendingPathComponent(".agents/skills/demo")
    try FileManager.default.createDirectory(
      at: target.appendingPathComponent("empty"), withIntermediateDirectories: true)
    try Data([0, 254]).write(to: source.appendingPathComponent("binary"))
    try FileManager.default.removeItem(at: source.appendingPathComponent("link"))
    try FileManager.default.createSymbolicLink(
      atPath: source.appendingPathComponent("link").path, withDestinationPath: "binary")
    try FileManager.default.removeItem(at: source.appendingPathComponent("obsolete"))
    try fixture.commit()
    let preview = try fixture.success(["skill", "update", "demo", "--json"]).json()
    let updates = try #require(preview["skills"] as? [[String: Any]])
    let files = try #require(updates.first?["files"] as? [[String: Any]])
    let byName = Dictionary(
      uniqueKeysWithValues: try files.map { file in
        let path = try #require(file["path"] as? String)
        return (URL(fileURLWithPath: path).lastPathComponent, file)
      })
    let before = try #require(byName["binary"]?["before"] as? [String: Any])
    let after = try #require(byName["binary"]?["after"] as? [String: Any])
    #expect(before["kind"] as? String == "file" && before["base64"] as? String == "AP8=")
    #expect(after["kind"] as? String == "file" && after["base64"] as? String == "AP4=")
    #expect(before["executable"] as? Bool == false && after["executable"] as? Bool == false)
    #expect(
      (byName["link"]?["after"] as? [String: String]) == [
        "kind": "symlink", "destination": "binary",
      ])
    #expect((byName["empty"]?["before"] as? [String: String]) == ["kind": "directory"])
    #expect(byName["empty"]?["after"] == nil && byName["obsolete"]?["after"] == nil)
    let apply = try fixture.success(["skill", "update", "demo", "--apply"])
    #expect(apply.stdout.contains("Binary file demo/binary differs"))
    #expect(
      apply.stdout.contains("link demo/link: SKILL.md -> binary")
        && apply.stdout.contains("directory demo/empty removed"))
    #expect(apply.stdout.contains("+++ /dev/null"))
    #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent("obsolete").path))
    #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent("empty").path))
  }

  @Test(arguments: [
    ["--help"], ["skill", "--help"], ["skill", "add", "--help"],
    ["skill", "list", "--help"], ["skill", "remove", "--help"],
    ["skill", "update", "--help"], ["skill", "init", "--help"],
    ["install", "--help"], ["update", "--help"], ["doctor", "--help"],
    [], ["skill"], ["help"], ["help", "skill", "add"],
  ])
  func help(_ arguments: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.success(arguments)
    #expect(result.stdout.contains("USAGE:"))
    let isRoot = arguments.isEmpty || arguments == ["--help"] || arguments == ["help"]
    #expect(result.stdout.contains("--version") == isRoot)
  }

  @Test(arguments: [
    ["--help", "--", "unknown"], ["skill", "--help", "--", "unknown"],
    ["skill", "-h", "--", "unknown"],
    ["instruction", "render", "--help", "--", "unknown"],
    ["instruction", "render", "-h", "--", "unknown"],
  ])
  func helpStopsCommandValidationAtTerminator(_ arguments: [String]) throws {
    let fixture = try CLIFixture()
    #expect(try fixture.success(arguments).stdout.contains("USAGE:"))
  }

  @Test(arguments: [
    ["skill", "--", "unknown"], ["instruction", "render", "--", "unknown"],
  ])
  func terminatedArgumentsAreNotCommands(_ arguments: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(arguments)
    #expect(result.status == 64 && result.stdout.isEmpty)
    #expect(result.stderr.contains("Unexpected argument 'unknown'"))
  }

  @Test(arguments: [
    ["help", "skill", "list", "--scope", "user"],
    ["help", "skill", "list", "--scope=user"],
    ["help", "instruction", "render", "chatgpt", "--scope", "user"],
  ])
  func helpOptionValuesAreNotCommands(_ arguments: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(arguments)
    #expect(result.status == 64 && result.stdout.isEmpty)
    #expect(result.stderr.contains("Unknown option '--scope'"))
  }

  @Test func commandsAcceptOptionsAndPositionals() throws {
    let fixture = try CLIFixture()
    try fixture.skill("unknown")
    try fixture.commit()
    let listing = try fixture.success([
      "skill", "list", "--json", "--path", "skills", fixture.source.path,
      "--scope=user", "--full-depth",
    ]).json()
    let skills = try #require(listing["skills"] as? [[String: Any]])
    #expect(skills.compactMap { $0["name"] as? String } == ["unknown"])
    try fixture.success([
      "skill", "add", "--scope", "user", "--agent", "codex", "--mode=copy",
      fixture.source.path, "unknown",
    ])
    #expect(
      FileManager.default.fileExists(
        atPath: fixture.home.appendingPathComponent(".codex/skills/unknown/SKILL.md").path))
  }

  @Test func rootHelpExamples() throws {
    let fixture = try CLIFixture()
    let result = try fixture.success(["--help"])
    #expect(
      result.stdout.contains(
        "OVERVIEW: Manage agent components from declared sources."))
    #expect(
      result.stdout.contains(
        """
        Examples:
          facet skill add github.com/owner/skills pdf-forms
          facet skill list
          facet instruction add <source> canonical-artifacts
          facet instruction render chatgpt <prompt> | pbcopy
          facet install
          facet update               Preview what re-resolving would change
          facet update --apply       Write the updates and the new lock
        """))
  }

  @Test(arguments: [
    (
      [
        ["skill", "add"], ["skill", "list"], ["skill", "remove"], ["skill", "update"],
        ["install"], ["update"], ["doctor"],
      ],
      "Select project or user scope. Default: project."
    ),
    (
      [["skill", "add"]],
      "Agent to install for: codex, claude-code, cursor, gemini-cli, opencode, or antigravity. Repeat for several. Default: the agents already recorded for this skill or source, else the declaration's agents, else codex and claude-code."
    ),
    (
      [["skill", "list"], ["skill", "remove"], ["doctor"]],
      "Limit to this agent: codex, claude-code, cursor, gemini-cli, opencode, or antigravity. Repeat for several. Default: all recipients."
    ),
    (
      [["skill", "add"]],
      "How to install: link (default), copy, or edit (a live link to a local source)."
    ),
    (
      [["skill", "add"], ["skill", "list"]],
      "Search this subdirectory of the source."
    ),
    ([["doctor"]], "Audit these project directories read-only. Repeat for several."),
    (
      [["skill", "add"]],
      "Skills to add. Omit to add the source's only skill, or to list the choices when it has several."
    ),
  ])
  func optionHelp(commands: [[String]], text: String) throws {
    let fixture = try CLIFixture()
    for command in commands {
      let result = try fixture.success(command + ["--help"])
      #expect(
        result.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ").contains(text))
    }
  }

  @Test func version() throws {
    let fixture = try CLIFixture()
    #expect(try fixture.success(["--version"]).stdout == "facet \(BuildInfo.version)\n")
  }

  @Test(arguments: [
    ["unknown"], ["skill", "unknown"], ["help", "unknown"], ["skill", "remove"],
    ["skill", "help", "unknown"], ["help", "skill", "unknown"],
    ["unknown", "--help"], ["--help", "unknown"], ["-h", "unknown"],
    ["skill", "unknown", "--help"], ["skill", "--help", "unknown"],
    ["skill", "unknown", "-h"], ["skill", "-h", "unknown"],
    ["--help", "-"], ["skill", "--help", "-"], ["skill", "-", "-h"],
    ["instruction", "unknown"], ["instruction", "unknown", "--help"],
    ["instruction", "--help", "unknown"],
    ["instruction", "render", "unknown"], ["instruction", "render", "unknown", "--help"],
    ["instruction", "render", "--help", "unknown"],
    ["instruction", "render", "unknown", "-h"], ["instruction", "render", "-h", "unknown"],
    ["instruction", "render", "-h", "-"], ["instruction", "render", "-", "--help"],
    ["instruction", "--help", "render", "unknown"],
    ["help", "unknown", "--help"], ["skill", "help", "unknown", "--help"],
    ["help", "instruction", "render", "unknown", "--help"],
    ["help", "skill", "list", "--scope=user", "unknown"],
    ["--version", "--help", "unknown"], ["skill", "--version", "--help", "unknown"],
    ["instruction", "render", "--version", "-h", "unknown"],
    ["install", "--agent", "codex"], ["install", "--mode", "copy"],
    ["skill", "add", ".", "--exact", "bad"], ["update", "--json", "--apply"],
    ["skill", "--version"], ["skill", "add", ".", "--version"],
    ["skill", "list", "--version"], ["skill", "remove", "demo", "--version"],
    ["skill", "update", "--version"], ["skill", "init", "--version"],
    ["install", "--version"], ["update", "--version"], ["doctor", "--version"],
    ["--version", "skill", "list"],
  ])
  func usageFailures(_ arguments: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(arguments)
    #expect(result.status == 64)
    #expect(result.stdout.isEmpty && result.stderr.hasPrefix("Error:"))
    #expect(result.stderr.split(separator: "\n").dropFirst().allSatisfy { $0.hasPrefix("  ") })
    #expect(result.stderr.hasSuffix("\n  Run 'facet --help' for usage.\n"))
    if arguments.contains("unknown") {
      #expect(result.stderr.contains("Unknown command 'unknown'"))
    } else if arguments.contains("-") {
      #expect(result.stderr.contains("Unknown command '-'"))
    }
  }

  @Test func operationFailureAndEnvironmentIsolation() throws {
    let fixture = try CLIFixture()
    #expect(fixture.environment["HOME"] == fixture.home.path)
    #expect(
      fixture.environment["CODEX_HOME"] == nil && fixture.environment["CLAUDE_CONFIG_DIR"] == nil)
    #expect(!fixture.environment.keys.contains { $0.hasPrefix("XDG_") })
    #expect(
      Set(fixture.environment.keys.filter { $0.hasPrefix("GIT_CONFIG_") }) == [
        "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_GLOBAL",
      ])
    let result = try fixture.run(["skill", "remove", "missing\nname"])
    #expect(result.status == 1 && result.stdout.isEmpty)
    #expect(result.stderr.split(separator: "\n").dropFirst().allSatisfy { $0.hasPrefix("  ") })
    #expect(result.stderr.hasSuffix("\n  Check the source, names, and paths.\n"))
  }
}

extension ExecutableTests {
  @Test func rootHelpShowsFiveCommandGroups() throws {
    let fixture = try CLIFixture()
    let help = try fixture.success(["--help"]).stdout
    let groups = [
      (
        "WORKSPACE",
        ["install", "update", "explain", "doctor", "audit", "manifest", "lifecycle"]
      ),
      ("COMPONENTS", ["skill", "instruction", "mcp", "plugin", "component"]),
      ("PACKAGES", ["package"]),
      ("MAINTENANCE & POLICY", ["cache", "policy"]),
      ("PROVIDER ACCOUNTS", ["credentials", "usage"]),
    ]
    for (heading, commands) in groups {
      let section = try #require(
        help.components(separatedBy: heading + " SUBCOMMANDS:\n").dropFirst().first)
      let rows = section.components(separatedBy: "\n\n")[0]
      let names = rows.split(separator: "\n").filter { !$0.hasPrefix("   ") }.compactMap {
        $0.split(whereSeparator: \.isWhitespace).first
      }
      #expect(names.map(String.init) == commands)
    }
  }

  @Test(arguments: [
    (
      ["package"],
      [
        "install", "upgrade", "remove", "list", "outdated", "resolve", "deps", "why", "lock",
        "deploy", "catalog", "bundle",
      ]
    ),
    (["package", "catalog"], ["add", "list", "remove", "search", "verify", "publish", "stage"]),
    (["package", "bundle"], ["init", "pack", "inspect", "import", "export", "export-plugin"]),
    (["policy", "source"], ["show", "set"]),
    (["component"], ["list", "add-group", "remove", "inventory", "import", "export-patch"]),
    (["credentials", "cli"], ["login", "list", "remove", "cooldown"]),
  ])
  func nestedCommandHelp(path: [String], commands: [String]) throws {
    let fixture = try CLIFixture()
    let help = try fixture.success(path + ["--help"]).stdout
    for command in commands {
      #expect(help.contains("\n  \(command) ") || help.contains("\n  \(command), "))
    }
  }

  @Test(arguments: [
    ["skills"], ["instructions"], ["components"], ["components", "add"], ["plugins"],
    ["marketplace"], ["bundle"], ["import"], ["export-patch"], ["policy", "show"],
    ["package", "registered"], ["package", "installed"], ["package", "catalog", "register"],
    ["package", "bundle", "plugin"], ["usage", "refresh"], ["usage", "unknown"],
  ])
  func oldAndUnknownPathsAreUsageErrors(path: [String]) throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(path + ["--help"])
    #expect(result.status == 64 && result.stdout.isEmpty)
  }
}

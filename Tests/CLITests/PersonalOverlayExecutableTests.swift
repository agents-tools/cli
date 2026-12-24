import Foundation
import Testing

struct PersonalOverlayExecutableTests {
  @Test func explainProfilesAndProvenanceInLinkedCheckout() throws {
    let f = try CLIFixture()
    try f.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, name: team, pluginId: team@work, agents: [cursor]}
      """)
    let linked = try f.linkedCheckout()
    try f.git([
      "-C", f.project.path, "remote", "add", "upstream", "https://example.com/team/one.git",
    ])
    try f.writeManifest(
      """
      version: 1
      profiles:
        work:
          when:
            - {has: [missing]}
            - {remote: ['**example.com/team/**'], not: {has: [skip]}}
          components:
            - {kind: plugin, name: team, pluginId: team@work, agents: [cursor], enabled: false}
            - {kind: plugin, name: mine, pluginId: mine@work, agents: [cursor], enabled: false}
            - {kind: plugin, name: shared, pluginId: shared@work, agents: [cursor]}
        away:
          when: {hasAll: [missing, .agent/agents.yaml]}
          components: []
        paused:
          when: {path: ['**']}
          components: []
      """, scope: "user")
    try f.writeOverlay(
      """
      disableProfiles: [paused]
      components:
        - {kind: plugin, name: mine, pluginId: mine@work, agents: [cursor]}
      """)
    let args = ["explain", "--root", "../linked"]
    let text = try f.success(args).stdout
    let report = try f.success(args + ["--json"]).validatedJSON(schema: "explain")
    let checkout = try #require(report["checkoutRoot"] as? String)
    let primary = try #require(report["primaryRoot"] as? String)
    #expect(
      URL(fileURLWithPath: checkout).resolvingSymlinksInPath().path
        == linked.resolvingSymlinksInPath().path)
    #expect(
      URL(fileURLWithPath: primary).resolvingSymlinksInPath().path
        == f.project.resolvingSymlinksInPath().path)
    for line in [
      "Checkout root: \(checkout)",
      "Primary root: \(primary)", "Mode: effective",
      "Repository manifest: present", "Local overlay: \(f.overlay.path) (active)",
      "Profile work: matched", "Clause 0: unmatched", "Clause 1: matched",
      "remote **example.com/team/**: matched", "via remote upstream", "not.has skip: unmatched",
      "Profile away: unmatched", "Profile paused: matched, disabled",
      "deferredToRepo", "overriddenByLocal", "profile:work", "Owners: repository",
      "Owners: personal", "Warning: Git does not ignore .agent/agents.local.yaml",
    ] {
      #expect(text.contains(line), "Missing \(line) in \(text)")
    }
    #expect(report["localOverlayPath"] as? String == f.overlay.path)
    let profiles = try #require(report["profiles"] as? [[String: Any]])
    let work = try #require(profiles.first { $0["name"] as? String == "work" })
    let clauses = try #require(work["clauses"] as? [[String: Any]])
    #expect(clauses.compactMap { $0["matched"] as? Bool } == [false, true])
    let reasons = try #require(clauses.last?["predicates"] as? [[String: Any]])
    #expect(reasons.first?["remoteName"] as? String == "upstream")
    #expect((reasons.first?["value"] as? String)?.contains("example.com/team/one") == true)
    #expect(reasons.last?["key"] as? String == "not.has")
    let components = try #require(report["components"] as? [[String: Any]])
    let team = try #require(components.first { $0["name"] as? String == "team" })
    #expect(team["owners"] as? [String] == ["repository"])
    #expect(team["provenance"] as? [String] == ["deferredToRepo", "profile:work", "repo"])
    let mine = try #require(components.first { $0["name"] as? String == "mine" })
    #expect(mine["provenance"] as? [String] == ["local", "overriddenByLocal", "profile:work"])
    let pure = try f.success(["explain", "--pure", "--json"], directory: linked)
      .validatedJSON(schema: "explain")
    #expect(pure["pure"] as? Bool == true)
    #expect(pure["localOverlayStatus"] as? String == "ignored")
    #expect((pure["profiles"] as? [Any])?.isEmpty == true)
    #expect((pure["components"] as? [[String: Any]])?.first?["provenance"] as? [String] == ["repo"])
    #expect(
      !FileManager.default.fileExists(atPath: linked.appendingPathComponent(".agent/cache").path))
    #expect(try f.run(["explain", "--root", "missing"]).status == 1)
  }

  @Test func conflictsPrintBeforeFailureAndDoctorChecksEachRoot() throws {
    let f = try CLIFixture()
    try f.initializeProject()
    try f.writeManifest(
      """
      version: 1
      profiles:
        one:
          when: {path: ['**']}
          components: [{kind: plugin, name: demo, pluginId: demo@work, agents: [cursor]}]
        two:
          when: {path: ['**']}
          components: [{kind: plugin, name: demo, pluginId: demo@work, agents: [cursor], enabled: false}]
      """, scope: "user")
    let explanation = try f.run(["explain", "--json"])
    #expect(explanation.status == 1 && explanation.stderr.isEmpty)
    let report = try explanation.validatedJSON(schema: "explain")
    let conflicts = try #require(report["conflicts"] as? [String])
    let message = try #require(conflicts.first)
    #expect(
      message.contains("demo") && message.contains("profile:one") && message.contains("profile:two")
    )
    let human = try f.run(["explain"])
    #expect(human.status == 1 && human.stdout.contains("Conflict: " + message))
    let args = ["doctor", "--root", f.source.path, "--root", ".", "--ci"]
    let result = try f.run(args + ["--json"])
    #expect(result.status == 1)
    let audit = try result.validatedJSON(schema: "doctor")
    let roots = try #require(audit["roots"] as? [[String: Any]])
    #expect(roots.compactMap { $0["ok"] as? Bool } == [true, false])
    let checks = try #require(roots.last?["checks"] as? [[String: Any]])
    #expect(
      checks.contains {
        $0["kind"] as? String == "overlay" && $0["status"] as? String == "error"
          && $0["message"] as? String == message
      })
    #expect(
      checks.contains {
        $0["status"] as? String == "warning"
          && $0["message"] as? String == "Git does not ignore .agent/agents.local.yaml"
      })
    let humanAudit = try f.run(["doctor"])
    #expect(humanAudit.status == 1 && humanAudit.stdout.contains("overlay error: " + message))
    let pure = try f.success(args + ["--pure", "--json"]).validatedJSON(schema: "doctor")
    let clean = try #require(pure["roots"] as? [[String: Any]])
    #expect(clean.count == 2 && clean.allSatisfy { ($0["checks"] as? [Any])?.isEmpty == true })
    try f.writeOverlay("disableProfiles: ['*']")
    let warnings = try f.success(["doctor", "--ci"])
    #expect(warnings.stdout.contains("overlay warning: Git does not ignore .agent/cache/"))
  }

  @Test func invalidLocalManifestIsReportedAndPureSkipsIt() throws {
    let f = try CLIFixture()
    try f.initializeProject()
    try f.writeOverlay("components: [")
    let explanation = try f.run(["explain", "--json"])
    #expect(explanation.status == 1)
    let report = try explanation.validatedJSON(schema: "explain")
    #expect(report["localOverlayStatus"] as? String == "invalid")
    #expect((report["conflicts"] as? [String])?.isEmpty == false)
    let doctor = try f.run(["doctor", "--ci", "--json"])
    #expect(doctor.status == 1)
    let audit = try doctor.validatedJSON(schema: "doctor")
    #expect(audit["ok"] as? Bool == false)
    try f.success(["doctor", "--ci", "--pure"])
    try f.success(["install", "--pure"])
  }

  @Test func overlayOnlyInstallAndPureRecovery() throws {
    let f = try CLIFixture()
    try f.initializeProject()
    try f.skill()
    try f.writeOverlay(
      """
      sources: {pack: {path: ../source}}
      components: [{kind: skills, source: pack, select: [demo], agents: [codex], mode: copy}]
      """)
    let target = f.project.appendingPathComponent(".agents/skills/demo/SKILL.md")
    let args = ["install", "--offline", "--json"]
    let pure = try f.success(args + ["--pure", "--dry-run"]).validatedJSON(schema: "install")
    #expect((pure["skills"] as? [Any])?.isEmpty == true)
    let preview = try f.success(args + ["--dry-run"]).validatedJSON(schema: "install")
    #expect((preview["skills"] as? [Any])?.count == 1)
    #expect(!FileManager.default.fileExists(atPath: target.path))
    try Data("partial journal".utf8).write(to: f.state("transaction.new"))
    let recovery = try f.run(args + ["--pure"])
    #expect(recovery.status == 0 && recovery.stderr.contains("Recovered interrupted transaction"))
    _ = try recovery.validatedJSON(schema: "install")
    #expect(!FileManager.default.fileExists(atPath: target.path))
    let applied = try f.success(args).validatedJSON(schema: "install")
    #expect((applied["skills"] as? [Any])?.count == 1)
    #expect(try String(contentsOf: target, encoding: .utf8).contains("Original content"))
    try f.success(["install", "--pure"])
    #expect(FileManager.default.fileExists(atPath: target.path))
    for file in ["agents.yaml", "agents.resolved"] {
      #expect(!FileManager.default.fileExists(atPath: f.state(file).path))
    }
    try f.success(["install", "--scope", "user", "--pure"])
  }

  @Test func offlineRefusesUnpinnedPersonalGitSource() throws {
    let f = try CLIFixture()
    try f.initializeProject()
    try f.skill()
    try f.commit()
    try f.writeOverlay(
      """
      sources: {pack: {url: "file://localhost\(f.source.path)"}}
      components: [{kind: skills, source: pack, select: [demo], agents: [codex], mode: copy}]
      """)
    for args in [["install", "--offline"], ["install", "--offline", "--dry-run"]] {
      let result = try f.run(args)
      #expect(result.status == 1)
      #expect(
        result.stderr.contains("Offline installation needs an existing compatible personal pin"))
    }
    try f.success(["install"])
  }

  @Test(arguments: [
    ["plugin", "add", "demo@work", "--agent", "claude-code", "--no-sync"],
    ["plugin", "remove", "demo"], ["skill", "add", ".", "demo"], ["skill", "remove", "demo"],
  ])
  func localRejectsUserScope(_ args: [String]) throws {
    let f = try CLIFixture()
    let result = try f.run(args + ["--scope", "user", "--local"])
    #expect(result.status == 64 && result.stderr.contains("--local"))
    #expect(!FileManager.default.fileExists(atPath: f.state("agents.yaml", scope: "user").path))
  }

  @Test func localSkillEditsPrimaryAndDeploysToLinkedCheckout() throws {
    let f = try CLIFixture()
    let linked = try f.linkedCheckout()
    try f.skill()
    try f.writeManifest("version: 1\nsources: {pack: {path: ../../source}}", scope: "user")
    let add = try f.success(
      ["skill", "add", "pack", "demo", "--local", "--agent", "codex", "--mode", "copy"],
      directory: linked)
    #expect(add.stdout.contains(f.overlay.path))
    #expect(try String(contentsOf: f.overlay, encoding: .utf8).contains("demo"))
    let target = linked.appendingPathComponent(".agents/skills/demo/SKILL.md")
    #expect(FileManager.default.fileExists(atPath: target.path))
    #expect(
      !FileManager.default.fileExists(
        atPath: f.project.appendingPathComponent(".agents/skills/demo").path))
    let removal = try f.success(["skill", "remove", "demo", "--local"], directory: linked)
    #expect(removal.stdout.contains(f.overlay.path))
    #expect(removal.stdout.contains("Removed demo"))
    #expect(!FileManager.default.fileExists(atPath: target.path))
    #expect(try !String(contentsOf: f.overlay, encoding: .utf8).contains("demo"))
    #expect(
      !FileManager.default.fileExists(
        atPath: linked.appendingPathComponent(".agent/agents.local.yaml").path))
  }

  @Test func localPluginMutationsAndOfflineSynchronization() throws {
    let f = try CLIFixture()
    let linked = try f.linkedCheckout()
    let add = [
      "plugin", "add", "demo@work", "--agent", "claude-code", "--marketplace", "org/repo",
      "--local", "--no-sync",
    ]
    let remove = ["plugin", "remove", "demo", "--local"]
    let preview = try f.success(add + ["--dry-run"], directory: linked)
    #expect(preview.stdout.contains(f.overlay.path))
    #expect(!FileManager.default.fileExists(atPath: f.overlay.path))
    let added = try f.success(add + ["--json"], directory: linked).validatedJSON(
      schema: "plugin-add")
    #expect(added["editedPath"] as? String == f.overlay.path)
    #expect(try String(contentsOf: f.overlay, encoding: .utf8).contains("demo@work"))
    #expect(
      !FileManager.default.fileExists(
        atPath: linked.appendingPathComponent(".agent/agents.local.yaml").path))
    let list = ["plugin", "list", "--declared-only", "--json"]
    let plugins = try f.success(list, directory: linked).validatedJSON(schema: "plugin-list")
    let declared = try #require(plugins["plugins"] as? [[String: Any]])
    #expect(declared.count == 1)
    #expect(declared.first?["claudeScope"] as? String == "local")
    let pure = try f.success(list + ["--pure"], directory: linked).validatedJSON(
      schema: "plugin-list")
    #expect((pure["plugins"] as? [Any])?.isEmpty == true)
    for (command, key, schema) in [
      (["plugin", "sync"], "results", "plugin-sync"),
      (["install", "--sync-plugins"], "plugins", "install"),
    ] {
      let args = command + ["--offline", "--json"]
      let previewFlag = schema == "install" ? ["--dry-run"] : []
      let applyFlag = schema == "install" ? [] : ["--apply"]
      for flags in [previewFlag, applyFlag] {
        let pure = try f.success(args + flags + ["--pure"], directory: linked).validatedJSON(
          schema: schema)
        #expect((pure[key] as? [Any])?.isEmpty == true)
      }
      let preview = try f.success(args + previewFlag, directory: linked).validatedJSON(
        schema: schema)
      let results = try #require(preview[key] as? [[String: Any]])
      let plan = try #require(results.first?["preview"] as? [String: Any])
      let status = try #require(plan["status"] as? [String: Any])
      #expect((status["diagnostic"] as? String)?.contains("Offline") == true)
      #expect((plan["commands"] as? [Any])?.isEmpty == true)
      let applied = try f.run(args + applyFlag, directory: linked)
      #expect(applied.status == 1)
      let report = try applied.validatedJSON(schema: schema)
      let attempts = try #require(report[key] as? [[String: Any]])
      #expect(attempts.first?["outcome"] as? String == "unsupported")
      #expect((attempts.first?["commandsRun"] as? [Any])?.isEmpty == true)
    }
    let plan = try f.success(remove + ["--dry-run", "--json"], directory: linked)
      .validatedJSON(schema: "plugin-remove")
    #expect(plan["editedPath"] as? String == f.overlay.path)
    #expect(try f.success(remove, directory: linked).stdout.contains(f.overlay.path))
    #expect(try !String(contentsOf: f.overlay, encoding: .utf8).contains("demo@work"))
  }
}

extension CLIFixture {
  fileprivate var overlay: URL {
    project.resolvingSymlinksInPath().appendingPathComponent(".agent/agents.local.yaml")
  }

  fileprivate func writeOverlay(_ body: String) throws {
    try FileManager.default.createDirectory(
      at: overlay.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("version: 1\n\(body)\n".utf8).write(to: overlay)
  }

  fileprivate func initializeProject() throws {
    try git(["-C", project.path, "init", "--initial-branch=main"])
  }

  fileprivate func linkedCheckout() throws -> URL {
    try initializeProject()
    try git(["-C", project.path, "add", "."])
    try git([
      "-C", project.path, "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
      "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "--allow-empty",
      "-m", "fixture",
    ])
    let linked = root.appendingPathComponent("linked")
    try git(["-C", project.path, "worktree", "add", "--detach", linked.path])
    return linked
  }
}

import Foundation
import Testing

struct PackageLifecycleExecutableTests {
  @Test func simulationTrustAndRevocationOfDeletedRoot() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      lifecycle:
        post-install:
          - type: command
            run: 'printf success > simulated'
          - type: command
            run: 'exit 7'
      """)
    let review = try fixture.success(["lifecycle", "trust", "--json"]).json()
    let rootID = try #require(review["rootID"] as? String)
    let approval = try lifecycleTrustArguments(review)
    let marker = fixture.project.appendingPathComponent("simulated")
    let simulation = try fixture.success(["lifecycle", "test", "--json"]).json()
    let actions = try #require(simulation["actions"] as? [[String: Any]])
    #expect(actions.count == 2)
    #expect(actions.allSatisfy { $0["withholding"] as? String == "projectUntrusted" })
    #expect(!FileManager.default.fileExists(atPath: marker.path))

    let grant = try fixture.run(["lifecycle", "trust", "--json"] + approval)
    try #require(grant.status == 0, "\(grant.stderr)")
    let executed = try fixture.run(["lifecycle", "test", "--execute", "--json"])
    #expect(executed.status == 1)
    let results = try #require(try executed.json()["results"] as? [[String: Any]])
    #expect(results.map { $0["status"] as? String } == ["commandSucceeded", "commandFailed"])
    #expect(results.last?["exitStatus"] as? Int == 7)
    #expect(try String(contentsOf: marker, encoding: .utf8) == "success")

    // A successful package operation reports a failing advisory action without failing itself.
    let installed = try fixture.run(["install", "--json"])
    try #require(installed.status == 0, "\(installed.stderr)")
    let lifecycle = try #require(try installed.json()["lifecycle"] as? [String: Any])
    let post = try #require(lifecycle["post"] as? [[String: Any]])
    #expect(post.map { $0["status"] as? String } == ["commandSucceeded", "commandFailed"])

    try FileManager.default.removeItem(at: fixture.project)
    let stored = try fixture.success(["lifecycle", "trusted", "--json"], directory: fixture.source)
    let roots = try #require(try stored.json()["roots"] as? [[String: Any]])
    #expect(roots.first?["rootID"] as? String == rootID)
    #expect(roots.first?["pathExists"] as? Bool == false)
    let revoke = try fixture.run(
      ["lifecycle", "untrust", "--root-id", rootID], directory: fixture.source)
    #expect(revoke.status == 0)
    let revoked = try fixture.success(
      ["lifecycle", "trusted", "--json"], directory: fixture.source)
    #expect((try revoked.json()["roots"] as? [[String: Any]])?.isEmpty == true)
  }

  @Test func trustRejectsAChangedDigestOrReceiptRevision() throws {
    let fixture = try CLIFixture()
    let manifest = "version: 1\nlifecycle: {pre-update: [{type: command, run: 'exit 0'}]}"
    try fixture.writeManifest(manifest)
    let approval = try lifecycleTrustArguments(
      fixture.success(["lifecycle", "trust", "--json"]).json())
    let unconfirmed = try fixture.run(["lifecycle", "trust", "--apply"])
    #expect(unconfirmed.status == 1)
    try fixture.writeManifest(manifest.replacingOccurrences(of: "exit 0", with: "exit 5"))
    let changed = try fixture.run(["lifecycle", "trust"] + approval)
    #expect(changed.status == 1)
    #expect(changed.stderr.contains("Review it again"))
    try fixture.writeManifest(manifest)
    try fixture.success(["lifecycle", "trust"] + approval)
    try fixture.success(["lifecycle", "untrust"])
    let revoked = try fixture.run(["lifecycle", "trust"] + approval)
    #expect(revoked.status == 1)
    #expect(revoked.stderr.contains("trust receipt changed"))
  }

  @Test(arguments: ["project", "user"])
  func scaffoldReviewsDocumentAndValidationReportsFields(scope: String) throws {
    let fixture = try CLIFixture()
    let scopeOption = ["--scope", scope]
    let initCommand = ["lifecycle", "init"] + scopeOption
    let manifest = fixture.state("agents.yaml", scope: scope)
    let initial = "version: 1\n# owned formatting"
    try fixture.writeManifest(initial, scope: scope)
    let before = try Data(contentsOf: manifest)
    let review = try fixture.success(initCommand + ["--json"]).json()
    #expect(review["saved"] as? Bool == false)
    #expect(try Data(contentsOf: manifest) == before)
    let digest = try #require(review["digest"] as? String)
    let apply = initCommand + ["--apply", "--reviewed-digest", digest]
    try fixture.writeManifest(initial + "\n# changed after review", scope: scope)
    let stale = try fixture.run(apply)
    #expect(stale.status == 1)
    #expect(stale.stderr.contains("differs from the reviewed scaffold"))
    try fixture.writeManifest(initial, scope: scope)
    try fixture.success(apply)
    let scaffold = try String(contentsOf: manifest, encoding: .utf8)
    #expect(scaffold.contains("# owned formatting"))
    #expect(scaffold.contains("pre-install"))
    let duplicate = try fixture.run(initCommand + ["--apply"])
    #expect(duplicate.status == 1)
    try fixture.writeManifest(
      "version: 1\nlifecycle: {pre-install: [{type: command, timeout: 301}]}",
      scope: scope)
    let invalid = try fixture.run(["lifecycle", "validate", "--json"] + scopeOption)
    #expect(invalid.status == 1)
    let diagnostics = try #require(try invalid.json()["diagnostics"] as? [[String: Any]])
    #expect(
      diagnostics.contains {
        $0["event"] as? String == "pre-install" && $0["index"] as? Int == 0
          && $0["field"] as? String == "timeout"
      })
    let existing = "version: 1\nlifecycle: {pre-install: [{type: command, run: 'exit 0'}]}"
    try fixture.writeManifest(existing, scope: scope)
    let replacement = try fixture.success(initCommand + ["--force", "--json"]).json()
    let replacementArguments = [
      "--force", "--apply",
      "--reviewed-digest", try #require(replacement["digest"] as? String),
      "--reviewed-original-digest", try #require(replacement["originalDigest"] as? String),
    ]
    try fixture.writeManifest(
      existing.replacingOccurrences(of: "exit 0", with: "exit 5"), scope: scope)
    let staleReplacement = try fixture.run(initCommand + replacementArguments)
    #expect(staleReplacement.status == 1)
    #expect((try String(contentsOf: manifest, encoding: .utf8)).contains("exit 5"))
    try fixture.writeManifest(existing, scope: scope)
    try fixture.success(initCommand + replacementArguments)
    #expect(!(try String(contentsOf: manifest, encoding: .utf8)).contains("exit 0"))
  }

  @Test func ordinaryCommandsDispatchTheirOwnEventsOnce() throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    try fixture.commit()
    try fixture.success(["skills", "add", fixture.source.path, "demo"])
    let manifest = fixture.state("agents.yaml")
    let contents = try String(contentsOf: manifest, encoding: .utf8)
    let events = [
      "pre-install", "post-install", "pre-update", "post-update", "pre-compile",
      "pre-uninstall", "post-uninstall",
    ]
    let entries = events.map { event in
      #"  \#(event): [{type: command, run: 'printf "%s\n" \#(event) >> events'}]"#
    }.joined(separator: "\n")
    try Data((contents + "\nlifecycle:\n" + entries + "\n").utf8).write(to: manifest)
    try fixture.grantLifecycleTrust()

    let log = fixture.project.appendingPathComponent("events")
    try fixture.success(["manifest", "dump", "--json"])
    for arguments in [
      ["update", "--json"], ["skills", "update", "--json"], ["instructions", "update", "--json"],
    ] {
      try fixture.success(arguments)
    }
    #expect(!FileManager.default.fileExists(atPath: log.path))
    try fixture.success(["install"])
    try fixture.success(["update", "--apply"])
    try fixture.success(["instructions", "update", "--apply"])
    try fixture.success(["skills", "remove", "demo", "--agent", "codex"])
    let dispatched = try String(contentsOf: log, encoding: .utf8)
    #expect(dispatched.split(separator: "\n").map(String.init) == events)
    #expect(
      !FileManager.default.fileExists(
        atPath: fixture.project.appendingPathComponent(".agents/skills/demo/SKILL.md").path))
    #expect(
      FileManager.default.fileExists(
        atPath: fixture.project.appendingPathComponent(".claude/skills/demo/SKILL.md").path))
  }

  @Test func projectAndUserInvocationsEachRunTheUserActionOnce() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      lifecycle:
        pre-install:
          - type: command
            run: 'printf "%s\\n" "$APM_NO_SCRIPTS" >> user-events'
      """, scope: "user")
    try fixture.writeManifest(
      "version: 1\nlifecycle: {pre-install: [{type: command, run: 'touch project-event'}]}")
    let userView = try fixture.success(["lifecycle", "list", "--scope", "user", "--json"]).json()
    let userActions = try #require(userView["actions"] as? [[String: Any]])
    #expect(userActions.map { $0["authority"] as? String } == ["user"])
    let projectView = try fixture.success(["lifecycle", "list", "--json"]).json()
    let projectActions = try #require(projectView["actions"] as? [[String: Any]])
    #expect(projectActions.map { $0["authority"] as? String } == ["user", "project"])
    #expect(projectActions.last?["withholding"] as? String == "projectUntrusted")

    try fixture.success(["install", "--scope", "user"])
    try fixture.success(["install"])
    for directory in [fixture.home, fixture.project] {
      let log = directory.appendingPathComponent("user-events")
      #expect(try String(contentsOf: log, encoding: .utf8) == "1\n")
    }
    #expect(
      !FileManager.default.fileExists(
        atPath: fixture.project.appendingPathComponent("project-event").path))
  }

  @Test func interruptedTestCleansUpAndReportsTheChild() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      lifecycle:
        post-install:
          - type: command
            run: 'kill -TERM "$PPID"; exec sleep 5'
          - type: command
            run: 'echo unexpected > next'
      """)
    try fixture.grantLifecycleTrust()
    let result = try fixture.run(["lifecycle", "test", "--execute", "--json"])
    #expect(result.status == 1)
    let report = try result.json()
    #expect(report["interrupted"] as? Bool == true)
    let results = try #require(report["results"] as? [[String: Any]])
    #expect(results.first?["status"] as? String == "commandCancelled")
    #expect(results.first?["processGroupCleanedUp"] as? Bool == true)
    #expect(results.last?["withholding"] as? String == "cancelled")
    #expect(
      !FileManager.default.fileExists(atPath: fixture.project.appendingPathComponent("next").path))
  }

  @Test func stalePackageReviewReportsPreExecutionAndSuppressesPost() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      lifecycle:
        pre-update:
          - type: command
            run: 'printf "pre\\n" >> events; printf "# changed by pre\\n" >> .agent/agents.yaml'
        post-update:
          - type: command
            run: 'printf "post\\n" >> events'
      """)
    try fixture.grantLifecycleTrust()
    let result = try fixture.run(["update", "--apply"])
    #expect(result.status == 1)
    #expect(result.stdout.contains("commandSucceeded"))
    #expect(result.stdout.contains("packageDidNotComplete"))
    #expect(
      try String(contentsOf: fixture.project.appendingPathComponent("events"), encoding: .utf8)
        == "pre\n")
    #expect(!FileManager.default.fileExists(atPath: fixture.state("agents.resolved").path))
  }
}

extension CLIFixture {
  func grantLifecycleTrust(in directory: URL? = nil) throws {
    let review = try success(["lifecycle", "trust", "--json"], directory: directory).json()
    try success(["lifecycle", "trust"] + lifecycleTrustArguments(review), directory: directory)
  }
}

private func lifecycleTrustArguments(_ review: [String: Any]) throws -> [String] {
  [
    "--apply",
    "--reviewed-digest", try #require(review["digest"] as? String),
    "--reviewed-root", try #require(review["rootID"] as? String),
    "--reviewed-revision", String(try #require(review["revision"] as? Int)),
  ]
}

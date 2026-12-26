import Foundation
import Testing

struct HostPluginMutationCLITests {
  @Test func helpDescribesMutationCommandsAndCleanup() throws {
    let fixture = try CLIFixture()
    let group = try fixture.success(["plugin", "--help"]).stdout
    #expect(group.contains("Inspect, declare, remove, and synchronize plugins in host mode."))
    for name in ["list", "add", "remove", "sync"] {
      #expect(group.contains("  \(name) "))
    }
    let add = try fixture.success(["plugin", "add", "--help"]).stdout
    for option in [
      "--source", "--path", "--agent", "--name", "--marketplace", "--claude-scope",
      "--disabled", "--scope", "--no-sync", "--dry-run", "--json",
    ] {
      #expect(add.contains(option))
    }
    #expect(words(add).contains("Declared source alias in facet.yaml, or '.'"))
    #expect(words(add).contains("this name is also the Cursor plugin ID"))

    let remove = words(try fixture.success(["plugin", "remove", "--help"]).stdout)
    for option in ["--agent", "--disable", "--uninstall", "--scope", "--dry-run", "--json"] {
      #expect(remove.contains(option))
    }
    #expect(remove.contains("Declared plugin name"))
    #expect(remove.contains("only unmanages the declaration and leaves host plugins unchanged"))
    #expect(remove.contains("--keep-data to Claude Code to preserve the plugin data directory"))
    #expect(
      remove.contains(
        "clear stored plugin options and secrets when uninstalling the last installation across scopes"
      ))
  }

  @Test func invalidArgumentCombinationsExit64BeforeWriting() throws {
    let fixture = try CLIFixture()
    let cases: [([String], String)] = [
      (["add", "--agent", "codex"], "marketplace plugin ID"),
      (["add", "--source", ".", "--agent", "codex"], "--source and --path"),
      (["add", "--path", "bundle", "--agent", "codex"], "--source and --path"),
      (
        ["add", "demo", "--source", ".", "--path", "bundle", "--agent", "codex"],
        "marketplace plugin ID"
      ),
      (["add", "demo"], "at least one --agent"),
      (["add", "demo", "--agent", "codex", "--agent", "codex"], "only once"),
      (["add", "demo", "--agent", "opencode"], "Invalid host plugin agent"),
      (["add", "demo", "--agent", "claude"], "Invalid host plugin agent"),
      (["add", "demo", "--agent", "codex", "--agent", "claude-code"], "exactly one --agent"),
      (
        ["add", "--source", ".", "--path", "bundle", "--agent", "codex", "--marketplace", "work"],
        "--marketplace requires a marketplace plugin ID"
      ),
      (["add", "demo", "--agent", "cursor", "--marketplace", "work"], "requires --agent codex"),
      (
        ["add", "demo", "--agent", "antigravity", "--marketplace", "work"], "requires --agent codex"
      ),
      (
        ["add", "demo", "--agent", "codex", "--claude-scope", "local"],
        "requires --agent claude-code"
      ),
      (
        ["add", "demo", "--agent", "claude-code", "--claude-scope", "global"],
        "Invalid Claude Code plugin scope"
      ),
      (["add", "demo", "--agent", "claude-code", "--claude-scope", "user"], "--scope project"),
      (
        ["add", "demo@work", "--agent", "claude-code", "--local", "--claude-scope", "project"],
        "--local requires --claude-scope local"
      ),
      (
        ["add", "demo", "--agent", "claude-code", "--scope", "user", "--claude-scope", "project"],
        "--scope user"
      ),
      (
        ["add", "demo", "--agent", "claude-code", "--scope", "user", "--claude-scope", "local"],
        "--scope user"
      ),
      (["remove", "demo", "--disable", "--uninstall"], "either --disable or --uninstall"),
      (["remove", "demo", "--agent", "cursor", "--agent", "cursor"], "only once"),
      (["remove", "demo", "--agent", "opencode"], "Invalid host plugin agent"),
    ]
    let before = try snapshot(fixture)
    for (arguments, message) in cases {
      let result = try fixture.run(["plugin"] + arguments)
      #expect(result.status == 64, "\(arguments): \(result.stderr)")
      #expect(result.stdout.isEmpty)
      #expect(result.stderr.contains(message), "\(arguments): \(result.stderr)")
    }
    #expect(try snapshot(fixture) == before)
  }

  @Test func addPreviewReportsPlanWithoutWritingOrRunningCommands() throws {
    let fixture = try CLIFixture()
    try shim("codex", body: "exit 2", fixture: fixture)
    let before = try snapshot(fixture)
    let arguments = ["plugin", "add", "github@curated", "--agent", "codex", "--dry-run"]
    let report = try fixture.success(arguments + ["--json"], environment: shims(fixture)).json()
    #expect(
      Set(report.keys) == [
        "schemaVersion", "kind", "scope", "applied", "synced", "ok", "declarationAction",
        "declaration", "results",
      ])
    #expect(report["schemaVersion"] as? Int == 1 && report["kind"] as? String == "pluginAdd")
    #expect(
      report["scope"] as? String == "project" && report["declarationAction"] as? String == "added")
    #expect(report["applied"] as? Bool == false && report["synced"] as? Bool == true)
    #expect(report["ok"] as? Bool == true)
    let declaration = try #require(report["declaration"] as? [String: Any])
    #expect(Set(declaration.keys) == ["name", "kind", "mode", "pluginId", "agents", "enabled"])
    #expect(
      declaration["name"] as? String == "github" && declaration["kind"] as? String == "plugin")
    #expect(declaration["mode"] as? String == "host")
    #expect(declaration["pluginId"] as? String == "github@curated")
    #expect(
      declaration["agents"] as? [String] == ["codex"] && declaration["enabled"] as? Bool == true)
    let result = try firstResult(report)
    #expect(Set(result.keys) == ["preview", "status", "commandsRun"])
    #expect(result["commandsRun"] as? [[String]] == [])
    let preview = try #require(result["preview"] as? [String: Any])
    #expect(
      preview["commands"] as? [[String]] == [
        ["codex", "plugin", "add", "github@curated", "--json"]
      ])

    let declarationOnly = try fixture.success(arguments + ["--no-sync", "--json"]).json()
    #expect(
      declarationOnly["applied"] as? Bool == false && declarationOnly["synced"] as? Bool == false)
    #expect(try results(declarationOnly).isEmpty)
    let human = try fixture.success(arguments, environment: shims(fixture)).stdout
    #expect(human.contains("Would declare 'github' in facet.yaml."))
    #expect(human.contains("Preview only. Remove --dry-run to apply."))
    #expect(try snapshot(fixture) == before)
  }

  @Test func noSyncIsIdempotentAndRejectsConflictingDeclarations() throws {
    let fixture = try CLIFixture()
    try shim("claude", body: "exit 2", fixture: fixture)
    let arguments = [
      "plugin", "add", "review@work", "--agent", "claude-code", "--claude-scope", "local",
      "--no-sync", "--marketplace", "https://example.invalid/team/plugins.git",
    ]
    let human = try fixture.success(arguments, environment: shims(fixture)).stdout
    #expect(
      human
        == "Declared 'review' in facet.yaml. Run 'facet plugin sync --apply' to synchronize host state.\n"
    )
    let before = try snapshot(fixture)
    let report = try fixture.success(arguments + ["--json"], environment: shims(fixture)).json()
    #expect(report["declarationAction"] as? String == "unchanged")
    #expect(report["applied"] as? Bool == true && report["synced"] as? Bool == false)
    #expect(report["ok"] as? Bool == true)
    #expect(try results(report).isEmpty)
    let declaration = try #require(report["declaration"] as? [String: Any])
    #expect(declaration["claudeScope"] as? String == "local")
    #expect(declaration["marketplace"] as? String == "https://example.invalid/team/plugins.git")
    let namedConflict = try fixture.run(arguments + ["--disabled", "--json"])
    #expect(namedConflict.status == 1 && namedConflict.stdout.isEmpty)
    #expect(namedConflict.stderr.contains("already declared with different settings"))
    let identityConflict = try fixture.run(arguments + ["--name", "second"])
    #expect(identityConflict.status == 1)
    #expect(identityConflict.stderr.contains("conflicts with existing declaration 'review'"))
    #expect(try snapshot(fixture) == before)

    let removed = try fixture.success(["plugin", "remove", "review@work"]).stdout
    #expect(
      removed
        == "Removed declaration 'review' from facet.yaml; host plugin unchanged. Pass --disable or --uninstall when removing to also update host state.\n"
    )
  }

  @Test(arguments: [false, true])
  func bundleDerivesNameAndSupportsPartialUnmanage(_ json: Bool) throws {
    let fixture = try CLIFixture()
    let bundle = fixture.home.appendingPathComponent(".config/kagome/bundles/review")
    try write(#"{"name":"review"}"#, to: bundle.appendingPathComponent("plugin.json"))
    try write(
      #"{"name":"review"}"#, to: bundle.appendingPathComponent(".cursor-plugin/plugin.json"))
    let report = try fixture.success([
      "plugin", "add", "--source", ".", "--path", "bundles/review", "--agent", "cursor",
      "--agent", "antigravity", "--scope", "user", "--no-sync", "--json",
    ]).json()
    #expect(
      report["declarationAction"] as? String == "added" && report["scope"] as? String == "user")
    let declaration = try #require(report["declaration"] as? [String: Any])
    #expect(
      Set(declaration.keys) == ["name", "kind", "mode", "source", "path", "agents", "enabled"])
    #expect(
      declaration["name"] as? String == "review" && declaration["kind"] as? String == "plugin")
    #expect(declaration["mode"] as? String == "host")
    #expect(
      declaration["source"] as? String == "." && declaration["path"] as? String == "bundles/review")
    #expect(declaration["agents"] as? [String] == ["cursor", "antigravity"])

    let arguments = ["plugin", "remove", "review", "--scope", "user", "--agent", "antigravity"]
    let before = try snapshot(fixture)
    let preview = try fixture.success(arguments + ["--dry-run", "--json"]).json()
    #expect(preview["applied"] as? Bool == false && preview["ok"] as? Bool == true)
    #expect(preview["declarationAction"] as? String == "updated")
    #expect(try snapshot(fixture) == before)
    let applied = try fixture.success(arguments + (json ? ["--json"] : []))
    if json {
      let removed = try applied.json()
      #expect(
        Set(removed.keys) == [
          "schemaVersion", "kind", "scope", "applied", "cleanup", "ok", "declarationAction",
          "declaration", "removedAgents", "remainingDeclaration", "results",
        ])
      #expect(
        removed["schemaVersion"] as? Int == 1 && removed["kind"] as? String == "pluginRemove")
      #expect(removed["scope"] as? String == "user" && removed["applied"] as? Bool == true)
      #expect(
        removed["ok"] as? Bool == true && removed["declarationAction"] as? String == "updated")
      #expect(removed["cleanup"] as? String == "unmanage")
      #expect(try results(removed).isEmpty)
      #expect(removed["removedAgents"] as? [String] == ["antigravity"])
      let original = try #require(removed["declaration"] as? [String: Any])
      let remaining = try #require(removed["remainingDeclaration"] as? [String: Any])
      #expect(original["agents"] as? [String] == ["cursor", "antigravity"])
      #expect(remaining["agents"] as? [String] == ["cursor"])
    } else {
      #expect(
        applied.stdout
          == "Removed antigravity from declaration 'review' in facet.yaml; host plugin unchanged. Pass --disable or --uninstall when removing to also update host state.\n"
      )
    }
    let final = try fixture.success(["plugin", "remove", "review", "--scope", "user", "--json"])
      .json()
    #expect(
      final["declarationAction"] as? String == "removed" && final["remainingDeclaration"] == nil)
    #expect(try fixture.declaration(scope: "user").components.isEmpty)
    #expect(FileManager.default.fileExists(atPath: bundle.path))
  }

  @Test func rootBundleUsesSourceAliasOrRequiresExplicitName() throws {
    let fixture = try CLIFixture()
    try write(#"{"name":"review"}"#, to: fixture.source.appendingPathComponent("plugin.json"))
    try write(#"{"name":"review"}"#, to: fixture.project.appendingPathComponent("plugin.json"))
    try fixture.writeManifest("version: 1\nsources: {pack: {path: ../source}}")
    let arguments = [
      "plugin", "add", "--path", ".", "--agent", "antigravity", "--dry-run", "--json",
    ]
    let report = try fixture.success(arguments + ["--source", "pack"]).json()
    let declaration = try #require(report["declaration"] as? [String: Any])
    #expect(declaration["name"] as? String == "pack")
    let missing = try fixture.run(arguments + ["--source", "."])
    #expect(missing.status == 1 && missing.stdout.isEmpty)
    #expect(missing.stderr.contains("Specify --name"))
    let explicit = try fixture.success(arguments + ["--source", ".", "--name", "root"]).json()
    #expect((explicit["declaration"] as? [String: Any])?["name"] as? String == "root")
  }

  @Test func addSynchronizationFailureKeepsDeclarationAndPrintsRetry() throws {
    let fixture = try CLIFixture()
    try shim("claude", body: "echo 'Authentication required' >&2\nexit 1", fixture: fixture)
    let arguments = ["plugin", "add", "review@work", "--agent", "claude-code"]
    let failure = try fixture.run(arguments + ["--json"], environment: shims(fixture))
    #expect(failure.status == 1 && failure.stderr.isEmpty)
    let report = try failure.json()
    #expect(report["ok"] as? Bool == false && report["declarationAction"] as? String == "added")
    #expect(try firstResult(report)["outcome"] as? String == "authRequired")
    #expect(try fixture.declaration().components.count == 1)
    let human = try fixture.run(arguments, environment: shims(fixture))
    #expect(human.status == 1 && human.stderr.isEmpty)
    #expect(human.stdout.contains("claude-code review (review@work) [project]: authRequired"))
    #expect(
      human.stdout.contains(
        "Declared 'review' in facet.yaml; host synchronization failed. Retry with 'facet plugin sync --apply' or undo with 'facet plugin remove review'."
      ))

    let name = "-team's review"
    let user = try fixture.run(
      arguments + ["--scope", "user", "--name=\(name)"], environment: shims(fixture))
    #expect(user.status == 1)
    #expect(user.stdout.contains("facet plugin sync --apply --scope user"))
    #expect(user.stdout.contains(#"facet plugin remove --scope user -- '-team'\''s review'"#))
    try fixture.success(["plugin", "remove", "--scope", "user", "--", name])
  }

  @Test func codexMarketplaceAddsAndUninstallsWithReadback() throws {
    let fixture = try CLIFixture()
    let settings = fixture.home.appendingPathComponent(".codex/config.toml")
    let unrelated = "# Keep this comment.\nmodel = \"keep\"\n"
    try write(unrelated, to: settings)
    try shim(
      "codex",
      body: #"""
        cache="$HOME/.codex/plugins/cache/curated/github/1"
        case "$*" in
          "plugin add github@curated --json")
            /bin/mkdir -p "$cache/.codex-plugin"
            printf '%s\n' '{"name":"github"}' > "$cache/.codex-plugin/plugin.json"
            printf '\n%s\n' '[plugins."github@curated"]' 'enabled = true' >> "$HOME/.codex/config.toml"
            ;;
          "plugin remove github@curated --json") /bin/rm -r "$cache" ;;
          *) exit 2 ;;
        esac
        """#, fixture: fixture)
    let add = try fixture.success(
      [
        "plugin", "add", "github@curated", "--agent", "codex", "--disabled", "--scope", "user",
        "--json",
      ],
      environment: shims(fixture)
    ).json()
    #expect(try firstResult(add)["outcome"] as? String == "installed")
    #expect(try String(contentsOf: settings, encoding: .utf8).contains("enabled = false"))
    let remove = ["plugin", "remove", "github@curated", "--uninstall", "--scope", "user", "--json"]
    let before = try snapshot(fixture)
    let preview = try fixture.success(remove + ["--dry-run"], environment: shims(fixture)).json()
    #expect(preview["applied"] as? Bool == false && preview["cleanup"] as? String == "uninstall")
    #expect(try firstResult(preview)["outcome"] == nil)
    #expect(try snapshot(fixture) == before)
    let removed = try fixture.success(remove, environment: shims(fixture)).json()
    let result = try firstResult(removed)
    #expect(result["outcome"] as? String == "uninstalled")
    #expect(
      result["commandsRun"] as? [[String]] == [
        ["codex", "plugin", "remove", "github@curated", "--json"]
      ])
    #expect((result["status"] as? [String: Any])?["desiredEnabled"] == nil)
    #expect(
      try String(contentsOf: settings, encoding: .utf8).trimmingCharacters(in: .newlines)
        == unrelated.trimmingCharacters(in: .newlines))
    #expect(try fixture.declaration(scope: "user").components.isEmpty)
  }

  @Test(arguments: ["success", "concurrent edit", "host failure"])
  func claudeUninstallPreservesDataAndReportsFailedCleanup(_ scenario: String) throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      "version: 1\ncomponents:\n  - {kind: plugin, mode: host, name: review, pluginId: review@work, agents: [claude-code], claudeScope: project}"
    )
    let manifest = fixture.state("facet.yaml")
    let original = try Data(contentsOf: manifest)
    let config = fixture.project.appendingPathComponent(".claude/settings.json")
    let plugins = fixture.home.appendingPathComponent(".claude/plugins")
    let install = plugins.appendingPathComponent("cache/review")
    let data = plugins.appendingPathComponent("data/review/private-data")
    try write("keep", to: data)
    try write(
      #"{"name":"review"}"#, to: install.appendingPathComponent(".claude-plugin/plugin.json"))
    let originalSettings = #"{"enabledPlugins":{"review@work":true},"unrelated":true}"#
    try write(originalSettings, to: config)
    let rows = [
      "plugins": [
        "review@work": [
          ["scope": "project", "projectPath": fixture.project.path, "installPath": install.path]
        ]
      ]
    ]
    try JSONSerialization.data(withJSONObject: rows).write(
      to: plugins.appendingPathComponent("installed_plugins.json"))
    let edit =
      scenario == "concurrent edit" ? "printf '\\n# Concurrent edit\\n' >> facet.yaml" : ""
    let cleanup = """
      printf '%s\\n' '{"plugins":{}}' > "$HOME/.claude/plugins/installed_plugins.json"
      printf '%s\\n' '{"unrelated":true}' > .claude/settings.json
      \(edit)
      """
    let command = scenario == "host failure" ? "exit 2" : cleanup
    try shim(
      "claude",
      body: #"""
        test "$*" = "plugin uninstall --keep-data review@work --scope project" || exit 2
        \#(command)
        """#, fixture: fixture)
    let args = ["plugin", "remove", "review", "--uninstall"]
    let before = try snapshot(fixture)
    let preview = try fixture.success(args + ["--dry-run"], environment: shims(fixture)).stdout
    #expect(preview.contains("claude plugin uninstall --keep-data review@work --scope project"))
    #expect(preview.contains("clear stored options and secrets"))
    #expect(try snapshot(fixture) == before)
    let applied = try fixture.run(
      args + (scenario == "success" ? ["--json"] : []), environment: shims(fixture))
    #expect(applied.stderr.isEmpty)
    if scenario == "host failure" {
      #expect(applied.status == 1)
      #expect(applied.stdout.contains("claude-code review (review@work) [project]: failed"))
      #expect(
        applied.stdout.contains(
          "facet.yaml was not changed. Rerun the same 'facet plugin remove' command to retry."))
      #expect(try Data(contentsOf: manifest) == original)
      #expect(try String(contentsOf: config, encoding: .utf8) == originalSettings)
      #expect(try String(contentsOf: data, encoding: .utf8) == "keep")
      return
    }
    if scenario == "concurrent edit" {
      #expect(applied.status == 1)
      #expect(
        applied.stdout.contains("claude-code review (review@work) [project]: uninstalled (current)")
      )
      #expect(applied.stdout.contains("facet.yaml changed concurrently"))
      #expect(
        applied.stdout.contains(
          "facet.yaml was not changed. Rerun the same 'facet plugin remove' command to retry."))
      #expect(try Data(contentsOf: manifest) == original + Data("\n# Concurrent edit\n".utf8))
      try fixture.success(args, environment: shims(fixture))
    } else {
      #expect(applied.status == 0)
      let result = try firstResult(applied.json())
      #expect(result["outcome"] as? String == "uninstalled")
      #expect((result["status"] as? [String: Any])?["installed"] as? Bool == false)
    }
    #expect(try String(contentsOf: data, encoding: .utf8) == "keep")
    #expect(try String(contentsOf: config, encoding: .utf8) == "{\"unrelated\":true}\n")
    #expect(try fixture.declaration().components.isEmpty)
  }

  @Test func cursorProjectDisableAndUninstallPreserveUnrelatedSettings() throws {
    let fixture = try CLIFixture()
    let settings = fixture.project.appendingPathComponent(".cursor/settings.json")
    let original = """
      {
        // Keep this heading.
        "plugins": {"work/review":{"enabled":true}, "work/keep":{"enabled":true}},
        "unrelated": ["keep"],
      }
      """
    try write(original, to: settings)
    let args = ["plugin", "add", "review@work", "--agent", "cursor", "--no-sync"]
    try fixture.success(args)
    let disabled = try fixture.success(["plugin", "remove", "review", "--disable", "--json"]).json()
    let status = try #require(try firstResult(disabled)["status"] as? [String: Any])
    #expect(disabled["cleanup"] as? String == "disable")
    #expect(try firstResult(disabled)["outcome"] as? String == "disabled")
    #expect(
      status["desiredEnabled"] as? Bool == false && status["explicitEnabled"] as? Bool == false)
    #expect(
      try String(contentsOf: settings, encoding: .utf8)
        == original.replacingOccurrences(
          of: #""work/review":{"enabled":true}"#, with: #""work/review":{"enabled":false}"#))
    try fixture.success(args)
    let uninstall = ["plugin", "remove", "review", "--uninstall"]
    let beforePreview = try snapshot(fixture)
    let preview = try fixture.success(uninstall + ["--dry-run"]).stdout
    #expect(preview.contains("  .cursor/settings.json plugins.work/review remove\n"))
    #expect(!preview.contains("(unset) → (unset)"))
    let previewReport = try fixture.success(uninstall + ["--dry-run", "--json"]).json()
    let plan = try #require(try firstResult(previewReport)["preview"] as? [String: Any])
    let changes = try #require(plan["configurationChanges"] as? [[String: Any]])
    try #require(changes.count == 1)
    #expect(changes[0]["key"] as? [String] == ["plugins", "work/review"])
    #expect(changes[0]["before"] == nil && changes[0]["after"] is NSNull)
    #expect(try snapshot(fixture) == beforePreview)
    let removed = try fixture.success(uninstall + ["--json"]).json()
    #expect(try firstResult(removed)["outcome"] as? String == "uninstalled")
    let after = try String(contentsOf: settings, encoding: .utf8)
    #expect(!after.contains("work/review"))
    #expect(
      after.contains("Keep this heading.") && after.contains("unrelated")
        && after.contains("work/keep"))

    let before = try snapshot(fixture)
    let unmanaged = try fixture.run(["plugin", "remove", "keep@work", "--uninstall", "--json"])
    #expect(unmanaged.status == 1 && unmanaged.stdout.isEmpty)
    #expect(unmanaged.stderr.contains("does not modify unmanaged host plugins"))
    #expect(try snapshot(fixture) == before)
  }

  @Test func cursorUserDisablesVerifiedCopy() throws {
    let fixture = try CLIFixture()
    let source = fixture.home.appendingPathComponent(".config/kagome/bundle")
    let copy = fixture.home.appendingPathComponent(".cursor/plugins/local/review")
    let receipt = fixture.state("cursor-host-plugins.json", scope: "user")
    try write(
      #"{"name":"review"}"#, to: source.appendingPathComponent(".cursor-plugin/plugin.json"))
    try fixture.success([
      "plugin", "add", "--source", ".", "--path", "bundle", "--name", "review", "--agent", "cursor",
      "--scope", "user",
    ])
    #expect(FileManager.default.fileExists(atPath: copy.path))
    #expect(FileManager.default.fileExists(atPath: receipt.path))
    let disabled = try fixture.success([
      "plugin", "remove", "review", "--scope", "user", "--disable", "--json",
    ]).json()
    #expect(try firstResult(disabled)["outcome"] as? String == "disabled")
    #expect(!FileManager.default.fileExists(atPath: copy.path))
    #expect(!FileManager.default.fileExists(atPath: receipt.path))
    #expect(FileManager.default.fileExists(atPath: source.path))
  }

  @Test func cursorUserMissingSourceGuidanceOnlyUnmanagesUserDeclaration() throws {
    let fixture = try CLIFixture()
    let name = "review's $(pick)"
    let source = fixture.home.appendingPathComponent(".config/kagome/bundle")
    let copy = fixture.home.appendingPathComponent(".cursor/plugins/local/review")
    let manifest = source.appendingPathComponent(".cursor-plugin/plugin.json")
    try write(#"{"name":"review"}"#, to: manifest)
    try fixture.success([
      "plugin", "add", "--source", ".", "--path", "bundle", "--name", name, "--agent", "cursor",
      "--scope", "user",
    ])
    try fixture.success([
      "plugin", "add", "review@work", "--name", name, "--agent", "cursor", "--no-sync",
    ])
    let projectManifest = fixture.state("facet.yaml")
    let projectBefore = try Data(contentsOf: projectManifest)
    let moved = fixture.root.appendingPathComponent("moved")
    try FileManager.default.moveItem(at: source, to: moved)
    let before = try snapshot(fixture)
    let uninstall = ["plugin", "remove", name, "--scope", "user", "--uninstall", "--dry-run"]
    let refused = try fixture.run(uninstall + ["--json"])
    #expect(refused.status == 1 && refused.stderr.isEmpty)
    let report = try refused.json()
    #expect(report["ok"] as? Bool == false && report["applied"] as? Bool == false)
    let refusal = try firstResult(report)
    #expect(refusal["outcome"] == nil && refusal["commandsRun"] as? [[String]] == [])
    let status = try #require(refusal["status"] as? [String: Any])
    #expect(status["drift"] as? String == "unsupported")
    let diagnostic = try #require(status["diagnostic"] as? String)
    #expect(diagnostic.contains("Restore the declared source"))
    #expect(diagnostic.contains("clean up ~/.cursor/plugins/local/review manually"))
    let command = try #require(diagnostic.components(separatedBy: "\n").last)
    try #require(command == #"facet plugin remove --scope user 'review'\''s $(pick)'"#)
    let human = try fixture.run(uninstall)
    #expect(human.status == 1 && human.stdout.contains(command))
    #expect(try snapshot(fixture) == before)

    let unmanage = try fixture.process(
      URL(fileURLWithPath: "/bin/sh"), ["-c", command], directory: fixture.project,
      overrides: ["PATH": try fixture.executable().deletingLastPathComponent().path])
    #expect(unmanage.status == 0 && unmanage.stderr.isEmpty)
    #expect(try fixture.declaration(scope: "user").components.isEmpty)
    #expect(try Data(contentsOf: projectManifest) == projectBefore)
    #expect(FileManager.default.fileExists(atPath: copy.path))
  }

  @Test func cursorUserUninstallRefusesUnownedCopyAndOffersQuotedUnmanage() throws {
    let fixture = try CLIFixture()
    let name = "-review's tools"
    let source = fixture.home.appendingPathComponent(
      ".config/kagome/bundle/.cursor-plugin/plugin.json")
    let file = fixture.home.appendingPathComponent(".cursor/plugins/local/review/unowned")
    try write(#"{"name":"review"}"#, to: source)
    try fixture.success([
      "plugin", "add", "--source", ".", "--path", "bundle", "--name=\(name)", "--agent", "cursor",
      "--scope", "user", "--no-sync",
    ])
    try write("untouched", to: file)
    let manifest = fixture.state("facet.yaml", scope: "user")
    let before = try Data(contentsOf: manifest)
    let uninstall = ["plugin", "remove", "--scope", "user", "--uninstall", "--", name]
    let refused = try fixture.run(
      ["plugin", "remove", "--scope", "user", "--uninstall", "--json", "--", name])
    #expect(refused.status == 1 && refused.stderr.isEmpty)
    let report = try refused.json()
    #expect(report["ok"] as? Bool == false && report["declarationAction"] as? String == "unchanged")
    let result = try firstResult(report)
    #expect(result["outcome"] as? String == "unsupported")
    let diagnostic = try #require(result["diagnostic"] as? String)
    #expect(diagnostic.contains("A different Cursor plugin"))
    let command = #"facet plugin remove --scope user -- '-review'\''s tools'"#
    #expect(diagnostic.hasSuffix("\n" + command))
    #expect(!diagnostic.contains(".cursor/plugins/local") && !diagnostic.contains("manually"))
    let human = try fixture.run(uninstall)
    #expect(human.status == 1 && human.stdout.contains(command))
    #expect(!human.stdout.contains(".cursor/plugins/local"))
    #expect(try Data(contentsOf: manifest) == before)
    #expect(try String(contentsOf: file, encoding: .utf8) == "untouched")
  }

  @Test func antigravityProjectMaterializesAndRemovesExternalBundle() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest("version: 1\nsources: {pack: {path: ../source}}")
    let source = fixture.source.appendingPathComponent("review/plugin.json")
    let copy = fixture.project.appendingPathComponent(".agents/local-plugins/review")
    let registry = fixture.project.appendingPathComponent(".agents/plugins.json")
    try write(#"{"name":"review"}"#, to: source)
    try shim("agy", body: "exit 2", fixture: fixture)
    let add = try fixture.success(
      [
        "plugin", "add", "--source", "pack", "--path", "review", "--agent", "antigravity", "--json",
      ], environment: shims(fixture)
    ).json()
    #expect(try firstResult(add)["outcome"] as? String == "installed")
    let materialized = copy.appendingPathComponent("plugin.json")
    #expect(try Data(contentsOf: materialized) == Data(contentsOf: source))
    let permissions = try FileManager.default.attributesOfItem(atPath: materialized.path)
    #expect(permissions[.posixPermissions] as? Int == 0o444)
    #expect(try String(contentsOf: registry, encoding: .utf8).contains(".agents/local-plugins"))

    let args = ["plugin", "remove", "review", "--uninstall", "--json"]
    let before = try snapshot(fixture)
    let preview = try fixture.success(args + ["--dry-run"], environment: shims(fixture)).json()
    let plan = try #require(try firstResult(preview)["preview"] as? [String: Any])
    let files = try #require(plan["fileChanges"] as? [[String: String]])
    #expect(files == [["action": "remove", "destination": copy.resolvingSymlinksInPath().path]])
    #expect(try snapshot(fixture) == before)
    let removed = try fixture.success(args, environment: shims(fixture)).json()
    #expect(try firstResult(removed)["outcome"] as? String == "uninstalled")
    #expect(!FileManager.default.fileExists(atPath: copy.path))
    #expect(!(try String(contentsOf: registry, encoding: .utf8)).contains(".agents/local-plugins"))
    #expect(FileManager.default.fileExists(atPath: source.path))
    #expect(
      !FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("calls").path))
  }

  @Test func antigravityProjectCannotEnableGloballyDisabledPlugin() throws {
    let fixture = try CLIFixture()
    try write(
      #"{"name":"review"}"#,
      to: fixture.home.appendingPathComponent(".gemini/config/plugins/review/plugin.json"))
    try write(
      #"{"plugins":{"review":{"enabled":false}}}"#,
      to: fixture.home.appendingPathComponent(".gemini/config/config.json"))
    try write(
      #"{"name":"review"}"#, to: fixture.project.appendingPathComponent("review/plugin.json"))
    try shim("agy", body: "exit 2", fixture: fixture)
    let before = try snapshot(fixture)
    let result = try fixture.run(
      [
        "plugin", "add", "--source", ".", "--path", "review", "--agent", "antigravity", "--no-sync",
        "--json",
      ],
      environment: shims(fixture))
    #expect(result.status == 1 && result.stdout.isEmpty)
    #expect(result.stderr.contains("cannot re-enable a globally disabled Antigravity plugin"))
    #expect(try snapshot(fixture) == before)
  }

  private func firstResult(_ report: [String: Any]) throws -> [String: Any] {
    try #require(results(report).first)
  }

  private func results(_ report: [String: Any]) throws -> [[String: Any]] {
    try #require(report["results"] as? [[String: Any]])
  }

  private func words(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  private func shims(_ fixture: CLIFixture) -> [String: String] {
    ["PATH": fixture.root.path]
  }

  private func shim(_ name: String, body: String, fixture: CLIFixture) throws {
    let file = fixture.root.appendingPathComponent(name)
    try write(
      """
      #!/bin/sh
      set -e
      printf '%s %s\\n' '\(name)' "$*" >> "$HOME/calls"
      \(body)
      """, to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
  }

  private func snapshot(_ fixture: CLIFixture) throws -> [String: Data] {
    let manager = FileManager.default
    // CLIFixture writes stdout and stderr itself for each invocation.
    let paths = try manager.subpathsOfDirectory(atPath: fixture.root.path)
      .filter { $0 != "stdout" && $0 != "stderr" }
    return try Dictionary(
      uniqueKeysWithValues: paths.map { path in
        let url = fixture.root.appendingPathComponent(path)
        let isDirectory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        return (path, isDirectory ? Data([0]) : Data([1]) + (try Data(contentsOf: url)))
      })
  }

  private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }
}

extension HostPluginMutationCLITests {
  @Test func geminiUserExtensionUsesHostModeThroughout() throws {
    let fixture = try CLIFixture()
    let source = fixture.home.appendingPathComponent(".config/kagome/tools/gemini-extension.json")
    let destination = fixture.home.appendingPathComponent(
      ".gemini/extensions/tools/gemini-extension.json")
    try write(#"{"name":"tools","version":"1.0.0"}"#, to: source)
    let options = ["--agent", "gemini-cli", "--scope", "user", "--json"]
    let add = try fixture.success(
      ["plugin", "add", "--source", ".", "--path", "tools"] + options
    ).json()
    let declaration = try #require(add["declaration"] as? [String: Any])
    #expect(declaration["kind"] as? String == "plugin")
    #expect(declaration["mode"] as? String == "host")
    #expect(declaration["agents"] as? [String] == ["gemini-cli"])
    #expect(try firstResult(add)["outcome"] as? String == "installed")
    #expect(try Data(contentsOf: destination) == Data(contentsOf: source))
    let dump = try fixture.success(["manifest", "--scope", "user", "--json"]).json()
    let yaml = try #require(dump["declaration"] as? [String: Any])
    let component = try #require((yaml["components"] as? [[String: Any]])?.first)
    #expect(component["kind"] as? String == "plugin" && component["mode"] as? String == "host")
    let list = try fixture.success(["plugin", "list", "--declared-only"] + options).json()
    let items = try #require(list["plugins"] as? [[String: Any]])
    #expect(items.count == 1)
    #expect(
      items.first?["kind"] as? String == "plugin" && items.first?["mode"] as? String == "host")
    #expect(items.first?["agent"] as? String == "gemini-cli")
    #expect(items.first?["drift"] as? String == "current")
    let sync = try fixture.success(["plugin", "sync", "--apply"] + options).json()
    #expect(try firstResult(sync)["commandsRun"] as? [[String]] == [])
    #expect(try firstResult(sync)["outcome"] as? String == "unchanged")
    let removal = try fixture.success(["plugin", "remove", "tools", "--uninstall"] + options).json()
    #expect(removal["removedAgents"] as? [String] == ["gemini-cli"])
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    #expect(try fixture.declaration(scope: "user").components.isEmpty)
  }

  @Test(arguments: [false, true])
  func installSynchronizesOnlyVendorPluginsAfterStaticCommit(json: Bool) throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, mode: host, name: tools, pluginId: tools@work, agents: [cursor]}
        - {kind: plugin, name: docs, pluginId: docs@work, agents: [codex]}
      """)
    try shim(
      "codex",
      body: """
        test -s .cursor/settings.json
        test -s .agents/.facet/installed.json
        test ! -e .agents/.facet/transaction.json
        echo committed > "$HOME/observed"
        exit 9
        """, fixture: fixture)
    let environment = shims(fixture)
    try fixture.success(["update", "--apply"], environment: environment)
    let settings = fixture.project.appendingPathComponent(".cursor/settings.json")
    let expected = try Data(contentsOf: settings)
    try FileManager.default.removeItem(at: settings)
    let before = try snapshot(fixture)
    let arguments = ["install", "--sync-plugins"] + (json ? ["--json"] : [])
    let preview = try fixture.success(arguments + ["--dry-run"], environment: environment)
    let command = ["codex", "plugin", "add", "docs@work", "--json"]
    if json {
      let report = try preview.json()
      #expect(report["dryRun"] as? Bool == true)
      let plugins = try #require(report["plugins"] as? [[String: Any]])
      #expect(plugins.count == 1)
      let plan = try #require(plugins.first?["preview"] as? [String: Any])
      #expect(plan["commands"] as? [[String]] == [command])
      #expect(
        plugins.first?["commandsRun"] as? [[String]] == [] && plugins.first?["outcome"] == nil)
    } else {
      #expect(preview.stdout.contains("Command " + command.joined(separator: " ")))
      #expect(preview.stdout.contains("Preview only"))
    }
    #expect(try snapshot(fixture) == before)
    let plain = try fixture.success(["install", "--json"], environment: environment).json()
    #expect(plain["plugins"] == nil)
    #expect(try Data(contentsOf: settings) == expected)
    #expect(
      !FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("calls").path))
    try FileManager.default.removeItem(at: settings)
    let result = try fixture.run(arguments, environment: environment)
    #expect(result.status == 1 && result.stderr.isEmpty)
    #expect(try Data(contentsOf: settings) == expected)
    #expect(
      try String(contentsOf: fixture.home.appendingPathComponent("observed"), encoding: .utf8)
        == "committed\n")
    if json {
      let report = try result.json()
      #expect(report["dryRun"] == nil && report["components"] != nil)
      let plugins = try #require(report["plugins"] as? [[String: Any]])
      #expect(plugins.count == 1)
      #expect(plugins.first?["commandsRun"] as? [[String]] == [command])
      #expect(plugins.first?["outcome"] as? String == "failed")
      let status = try #require(plugins.first?["status"] as? [String: Any])
      #expect(status["agent"] as? String == "codex")
    } else {
      #expect(result.stdout.contains("codex docs (docs@work) [project]: failed"))
      #expect(
        result.stdout.contains(
          "Static installation succeeded. Vendor plugin synchronization failed."))
    }
  }

  @Test func failedStaticInstallationSkipsVendorCommands() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, name: docs, pluginId: docs@work, agents: [codex]}
      """)
    try shim("codex", body: "exit 9", fixture: fixture)
    try write("invalid lock", to: fixture.state("facet.lock"))
    let result = try fixture.run(["install", "--sync-plugins"], environment: shims(fixture))
    #expect(result.status == 1)
    #expect(!result.stdout.contains("Static installation succeeded"))
    #expect(
      !FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("calls").path))
  }
}

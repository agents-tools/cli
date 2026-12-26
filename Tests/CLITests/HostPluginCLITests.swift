import Foundation
import Testing

struct HostPluginCLITests {
  @Test func emptyListUsesVersionedReportAndLeavesStateAbsent() throws {
    let fixture = try CLIFixture()
    let report = try fixture.success(["plugin", "list", "--json"]).json()
    #expect(Set(report.keys) == ["schemaVersion", "kind", "scope", "plugins"])
    #expect(report["schemaVersion"] as? Int == 1)
    #expect(report["kind"] as? String == "plugins")
    #expect(report["scope"] as? String == "project")
    #expect((report["plugins"] as? [Any])?.isEmpty == true)
    let human = try fixture.success(["plugin", "list"]).stdout
    #expect(human == "No host plugins found.\n")
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.project.path).isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.home.path).isEmpty)
  }

  @Test func listShowsObservedStateAndFiltersDeclarationsAndAgents() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, mode: host, name: missing, pluginId: docs@work, agents: [codex]}
        - {kind: plugin, mode: host, name: review, pluginId: review@work, agents: [claude-code], claudeScope: local}
      """, scope: "user")
    let config = fixture.home.appendingPathComponent(".codex/config.toml")
    try write(#"[plugins."other@work"]"# + "\nenabled = false\n", to: config)
    let bundle = fixture.home.appendingPathComponent(".codex/plugins/cache/work/other/1")
    try write(
      #"{"name":"other"}"#, to: bundle.appendingPathComponent(".codex-plugin/plugin.json"))
    let args = ["plugin", "list", "--scope", "user"]
    let report = try fixture.success(args + ["--json"]).json()
    let plugins = try #require(report["plugins"] as? [[String: Any]])
    #expect(report["scope"] as? String == "user")
    #expect(plugins.count == 3)
    let byName = Dictionary(grouping: plugins, by: { $0["name"] as? String })
    let missing = try #require(byName["missing"]?.first)
    #expect(missing["drift"] as? String == "missing")
    #expect(missing["desiredEnabled"] as? Bool == true)
    #expect(missing["installed"] as? Bool == false)
    #expect(missing["pluginId"] as? String == "docs@work")
    #expect(missing["agent"] as? String == "codex" && missing["scope"] as? String == "user")
    #expect(byName["review"]?.first?["claudeScope"] as? String == "local")
    let unmanaged = try #require(byName["other"]?.first)
    #expect(unmanaged["desiredEnabled"] == nil)
    #expect(unmanaged["drift"] as? String == "current")
    #expect(unmanaged["installed"] as? Bool == true)
    #expect(unmanaged["explicitEnabled"] as? Bool == false)
    #expect(unmanaged["effectiveEnabled"] as? Bool == false)
    let locations = try #require(unmanaged["locations"] as? [String])
    #expect(locations.count == 1)
    let location = try #require(locations.first)
    #expect(location.hasPrefix("/"))
    #expect(
      URL(fileURLWithPath: location).resolvingSymlinksInPath().path
        == bundle.resolvingSymlinksInPath().path)

    let declared = try fixture.success(args + ["--declared-only", "--json"]).json()
    let declaredPlugins = try #require(declared["plugins"] as? [[String: Any]])
    #expect(Set(declaredPlugins.compactMap { $0["name"] as? String }) == ["missing", "review"])
    let filtered = try fixture.success(args + ["--agent", "codex", "--json"]).json()
    let filteredPlugins = try #require(filtered["plugins"] as? [[String: Any]])
    #expect(filteredPlugins.count == 2)
    #expect(filteredPlugins.allSatisfy { $0["agent"] as? String == "codex" })
    let human = try fixture.success(args).stdout
    #expect(human.contains("codex other (other@work) [user]: current, installed, disabled"))
    #expect(human.contains("~/.codex/plugins/cache/work/other/1"))
  }

  @Test func listAndSyncPreviewRunNoVendorCommandsOrSettingsEdits() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, mode: host, name: github, pluginId: github@curated, agents: [codex]}
        - {kind: plugin, mode: host, name: review, pluginId: review@work, agents: [claude-code]}
        - {kind: plugin, mode: host, name: local, source: ".", path: bundles/local, agents: [antigravity]}
      """)
    try write(
      #"{"name":"local"}"#, to: fixture.project.appendingPathComponent("bundles/local/plugin.json"))
    for executable in ["codex", "claude", "agy"] {
      try shim(executable, body: "exit 9", fixture: fixture)
    }
    let environment = ["PATH": fixture.root.path]
    try fixture.success(["plugin", "list", "--json"], environment: environment)
    let args = ["plugin", "sync", "--agent", "codex", "--agent", "antigravity"]
    let report = try fixture.success(args + ["--json"], environment: environment)
      .validatedJSON(schema: "plugin-sync")
    #expect(Set(report.keys) == ["schemaVersion", "kind", "scope", "applied", "ok", "results"])
    #expect(report["schemaVersion"] as? Int == 1)
    #expect(report["kind"] as? String == "pluginSync")
    #expect(report["scope"] as? String == "project")
    #expect(report["applied"] as? Bool == false && report["ok"] as? Bool == true)
    let results = try #require(report["results"] as? [[String: Any]])
    #expect(results.count == 2)
    #expect(
      results.allSatisfy {
        $0["outcome"] == nil && ($0["commandsRun"] as? [Any])?.isEmpty == true
      })
    let codex = try #require(results.first?["preview"] as? [String: Any])
    let initial = try #require(codex["status"] as? [String: Any])
    let observed = try #require(results.first?["status"] as? [String: Any])
    #expect(initial["drift"] as? String == "missing")
    #expect(observed["drift"] as? String == "missing" && observed["agent"] as? String == "codex")
    #expect(
      codex["commands"] as? [[String]] == [["codex", "plugin", "add", "github@curated", "--json"]])
    let changes = try #require(codex["configurationChanges"] as? [[String: Any]])
    let change = try #require(changes.first)
    #expect(
      change["file"] as? String == fixture.project.appendingPathComponent(".codex/config.toml").path
    )
    #expect(change["key"] as? [String] == ["plugins", "github@curated", "enabled"])
    #expect(change["before"] == nil && change["after"] as? Bool == true)
    let agy = try #require(results.last?["preview"] as? [String: Any])
    let registration = try #require((agy["configurationChanges"] as? [[String: Any]])?.first)
    #expect(registration["key"] as? [String] == ["entries"])
    #expect(registration["after"] as? String == "bundles/local")
    let human = try fixture.success(args, environment: environment).stdout
    #expect(human.contains("codex plugin add github@curated --json"))
    #expect(human.contains(".codex/config.toml plugins.github@curated.enabled"))
    #expect(human.contains(".agents/plugins.json entries append bundles/local"))
    #expect(human.contains("Preview only. Run again with --apply to synchronize host plugins."))
    #expect(
      !FileManager.default.fileExists(atPath: fixture.home.appendingPathComponent("calls").path))
    for path in [".codex", ".agents"] {
      #expect(
        !FileManager.default.fileExists(atPath: fixture.project.appendingPathComponent(path).path))
    }
  }

  @Test func appliedSyncInstallsAndTogglesWithReadback() throws {
    let fixture = try CLIFixture()
    let manifest = """
      version: 1
      components:
        - {kind: plugin, mode: host, name: github, pluginId: github@curated, agents: [codex], enabled: false}
        - {kind: plugin, mode: host, name: review, pluginId: review@work, agents: [claude-code], enabled: false}
        - {kind: plugin, mode: host, name: notes, pluginId: notes, agents: [antigravity], enabled: false}
      """
    try fixture.writeManifest(manifest, scope: "user")
    try shim(
      "codex",
      body: #"""
        test "$*" = "plugin add github@curated --json" || exit 2
        cache="$HOME/.codex/plugins/cache/curated/github/1"
        /bin/mkdir -p "$cache/.codex-plugin"
        printf '%s\n' '{"name":"github"}' > "$cache/.codex-plugin/plugin.json"
        /bin/cat > "$HOME/.codex/config.toml" <<'EOF'
        # Preserve this host setting.
        model = "keep"
        [plugins."github@curated"]
        enabled = true
        [mcp_servers.custom]
        command = "keep"
        EOF
        """#, fixture: fixture)
    try shim(
      "claude",
      body: #"""
        case "$*" in
          "plugin install review@work --scope user")
            bundle="$HOME/.claude/plugins/cache/review"
            /bin/mkdir -p "$bundle"
            printf '{"plugins":{"review@work":[{"scope":"user","installPath":"%s"}]}}\n' "$bundle" \
              > "$HOME/.claude/plugins/installed_plugins.json"
            ;;
          "plugin disable review@work --scope user" | "plugin enable review@work --scope user")
            enabled=false
            if test "$2" = enable; then enabled=true; fi
            printf '{"enabledPlugins":{"review@work":%s}}\n' "$enabled" \
              > "$HOME/.claude/settings.json"
            ;;
          *) exit 2 ;;
        esac
        """#, fixture: fixture)
    try shim(
      "agy",
      body: #"""
        case "$*" in
          "plugin install notes")
            /bin/mkdir -p "$HOME/.gemini/config/plugins/notes"
            printf '%s\n' '{"name":"notes"}' > "$HOME/.gemini/config/plugins/notes/plugin.json"
            ;;
          "plugin disable notes" | "plugin enable notes")
            enabled=false
            if test "$2" = enable; then enabled=true; fi
            printf '{"plugins":{"notes":{"enabled":%s}}}\n' "$enabled" > "$HOME/.gemini/config/config.json"
            ;;
          *) exit 2 ;;
        esac
        """#, fixture: fixture)

    let environment = ["PATH": fixture.root.path]
    let args = ["plugin", "sync", "--scope", "user", "--apply"]
    let report = try fixture.success(args + ["--json"], environment: environment).json()
    #expect(report["scope"] as? String == "user")
    #expect(report["applied"] as? Bool == true && report["ok"] as? Bool == true)
    let results = try #require(report["results"] as? [[String: Any]])
    #expect(results.map { $0["outcome"] as? String } == ["installed", "installed", "installed"])
    #expect(
      results.compactMap { $0["commandsRun"] as? [[String]] } == [
        [["codex", "plugin", "add", "github@curated", "--json"]],
        [
          ["claude", "plugin", "install", "review@work", "--scope", "user"],
          ["claude", "plugin", "disable", "review@work", "--scope", "user"],
        ],
        [["agy", "plugin", "install", "notes"], ["agy", "plugin", "disable", "notes"]],
      ])
    let statuses = results.compactMap { $0["status"] as? [String: Any] }
    #expect(statuses.count == 3)
    #expect(
      statuses.allSatisfy {
        $0["drift"] as? String == "current" && $0["installed"] as? Bool == true
          && $0["explicitEnabled"] as? Bool == false && $0["effectiveEnabled"] as? Bool == false
      })
    let config = fixture.home.appendingPathComponent(".codex/config.toml")
    let bytes = try String(contentsOf: config, encoding: .utf8)
    #expect(bytes.contains("enabled = false"))
    #expect(bytes.contains("# Preserve this host setting."))
    #expect(bytes.contains("model = \"keep\"") && bytes.contains("command = \"keep\""))

    try fixture.writeManifest(
      manifest.replacingOccurrences(of: "enabled: false", with: "enabled: true"), scope: "user")
    let human = try fixture.success(args, environment: environment).stdout
    #expect(human.contains("codex github (github@curated) [user]: enabled (current)"))
    #expect(human.contains("claude-code review (review@work) [user]: enabled (current)"))
    #expect(human.contains("antigravity notes [user]: enabled (current)"))
    #expect(
      try String(contentsOf: config, encoding: .utf8)
        == bytes.replacingOccurrences(
          of: "enabled = false", with: "enabled = true"))
    let repeated = try fixture.success(args + ["--json"], environment: environment).json()
    let unchanged = try #require(repeated["results"] as? [[String: Any]])
    #expect(unchanged.map { $0["outcome"] as? String } == ["unchanged", "unchanged", "unchanged"])
    let calls = try String(
      contentsOf: fixture.home.appendingPathComponent("calls"), encoding: .utf8)
    #expect(
      calls.split(separator: "\n").map(String.init) == [
        "codex plugin add github@curated --json",
        "claude plugin install review@work --scope user",
        "claude plugin disable review@work --scope user",
        "agy plugin install notes",
        "agy plugin disable notes",
        "claude plugin enable review@work --scope user",
        "agy plugin enable notes",
      ])
  }

  @Test func failedApplyReturnsAllOutcomesAndExitOne() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, mode: host, name: github, pluginId: github@curated, agents: [codex]}
        - {kind: plugin, mode: host, name: review, pluginId: review@work, agents: [claude-code]}
        - {kind: plugin, mode: host, name: notes, pluginId: notes, agents: [cursor]}
      """, scope: "user")
    try shim("codex", body: "exit 1", fixture: fixture)
    try shim("claude", body: "echo 'Authentication required' >&2\nexit 1", fixture: fixture)
    let environment = ["PATH": fixture.root.path]
    let args = ["plugin", "sync", "--scope", "user", "--json"]
    let preview = try fixture.success(args, environment: environment).json()
    #expect(preview["ok"] as? Bool == true)
    let calls = fixture.home.appendingPathComponent("calls")
    #expect(!FileManager.default.fileExists(atPath: calls.path))
    let failure = try fixture.run(args + ["--apply"], environment: environment)
    #expect(failure.status == 1 && failure.stderr.isEmpty)
    let report = try failure.validatedJSON(schema: "plugin-sync")
    #expect(report["applied"] as? Bool == true && report["ok"] as? Bool == false)
    let results = try #require(report["results"] as? [[String: Any]])
    #expect(
      results.map { $0["outcome"] as? String } == ["failed", "authRequired", "unsupported"])
    #expect(
      results.last?["diagnostic"] as? String
        == "Cursor installs marketplace plugins itself; declare a local bundle, or use project scope."
    )
    #expect(
      results.map { $0["commandsRun"] as? [[String]] } == [
        [["codex", "plugin", "add", "github@curated", "--json"]],
        [["claude", "plugin", "install", "review@work", "--scope", "user"]],
        [],
      ])
    let invocations = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
    #expect(
      Set(invocations) == [
        "codex plugin add github@curated --json", "claude plugin install review@work --scope user",
      ])

    for (agent, outcome) in [
      ("codex", "failed"), ("claude-code", "authRequired"), ("cursor", "unsupported"),
    ] {
      let failure = try fixture.run(args + ["--apply", "--agent", agent], environment: environment)
      #expect(failure.status == 1 && failure.stderr.isEmpty)
      let filtered = try failure.json()
      let rows = try #require(filtered["results"] as? [[String: Any]])
      #expect(rows.map { $0["outcome"] as? String } == [outcome])
    }
  }

  @Test func antigravityUserBundleRefreshesAndClearsDoctorDrift() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      sources: {pack: {path: ./pack}}
      components:
        - {kind: plugin, mode: host, name: review, source: pack, path: review, agents: [antigravity]}
      """, scope: "user")
    let bundle = fixture.project.appendingPathComponent("pack/review")
    try write(#"{"name":"review"}"#, to: bundle.appendingPathComponent("plugin.json"))
    let source = bundle.appendingPathComponent("helper")
    let installed = fixture.home.appendingPathComponent(".gemini/config/plugins/review/helper")
    try write("original", to: source)
    try shim(
      "agy",
      body: #"""
        test "$1" = plugin && test -f "$3/plugin.json" || exit 2
        case "$2" in
          validate) ;;
          install)
            destination="$HOME/.gemini/config/plugins/review"
            /bin/mkdir -p "$destination"
            /bin/cp -R "$3/." "$destination/"
            ;;
          *) exit 2 ;;
        esac
        """#, fixture: fixture)
    let environment = ["PATH": fixture.root.path]
    let args = ["plugin", "sync", "--scope", "user"]
    let apply = args + ["--apply"]
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("antigravity review [user]: installed (current)"))
    #expect(try String(contentsOf: installed, encoding: .utf8) == "original")

    try write("revised", to: source)
    let list = ["plugin", "list", "--scope", "user", "--declared-only"]
    #expect(
      try fixture.success(list).stdout
        .contains("antigravity review [user]: outdated, installed, enabled"))
    let listed = try #require(
      try fixture.success(list + ["--json"]).json()["plugins"] as? [[String: Any]])
    #expect(listed.first?["drift"] as? String == "content")

    func doctorIDs() throws -> [String] {
      let audit = try fixture.run(["doctor", "--scope", "user", "--agent", "antigravity", "--json"])
      let checks = try #require(doctorRoot(audit.json())["checks"] as? [[String: Any]])
      return checks.compactMap { $0["id"] as? String }
    }
    #expect(try doctorIDs().contains("host-plugin-content"))
    let preview = try fixture.success(args, environment: environment).stdout
    #expect(preview.contains("antigravity review [user]: outdated"))
    #expect(preview.contains("  Command agy plugin validate "))
    #expect(preview.contains("  Command agy plugin install "))
    #expect(preview.contains(previewFooter))
    #expect(try String(contentsOf: installed, encoding: .utf8) == "original")
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("antigravity review [user]: updated (current)"))
    #expect(try String(contentsOf: installed, encoding: .utf8) == "revised")
    #expect(try !doctorIDs().contains("host-plugin-content"))

    try write("third revision", to: source)
    let refreshed = try fixture.success(apply + ["--json"], environment: environment).json()
    #expect(refreshed["ok"] as? Bool == true)
    let results = try #require(refreshed["results"] as? [[String: Any]])
    #expect(results.first?["outcome"] as? String == "updated")
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("antigravity review [user]: unchanged (current)"))

    try write("fourth revision", to: source)
    try shim("agy", body: #"test "$2" = validate"#, fixture: fixture)
    let failure = try fixture.run(apply, environment: environment)
    #expect(failure.status == 1)
    #expect(failure.stdout.contains("antigravity review [user]: failed (outdated)"))
  }

  @Test func appliedFilePluginOmitsInternalFormatFromHumanOutput() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      sources: {pack: {path: ../source}}
      components:
        - {kind: plugin, mode: host, name: review, source: pack, path: review, agents: [antigravity]}
      """)
    try write(
      #"{"name":"review"}"#, to: fixture.source.appendingPathComponent("review/plugin.json"))

    let result = try fixture.success(["update", "--apply"])
    #expect(result.stdout.contains("Applied plugin review in .agents/local-plugins/review.\n"))
    #expect(!result.stdout.contains("(agents/"))
  }

  @Test(arguments: ["antigravity", "cursor"])
  func localBundlesPreviewAndApplyFilesWithoutHostCommands(_ agent: String) throws {
    let fixture = try CLIFixture()
    let cursor = agent == "cursor"
    let scope = cursor ? "user" : "project"
    let bundle =
      cursor
      ? fixture.home.appendingPathComponent(".config/kagome/bundle")
      : fixture.source.appendingPathComponent("review")
    let destination =
      cursor
      ? fixture.home.appendingPathComponent(".cursor/plugins/local/review")
      : fixture.project.appendingPathComponent(".agents/local-plugins/review")
    let manifest = """
      version: 1
      sources: {pack: {path: ../source}}
      components:
        - {kind: plugin, mode: host, name: review, source: \(cursor ? "." : "pack"), path: \(cursor ? "bundle" : "review"), agents: [\(agent)], enabled: true}
      """
    try fixture.writeManifest(manifest, scope: scope)
    try write(
      #"{"name":"review"}"#,
      to: bundle.appendingPathComponent(cursor ? ".cursor-plugin/plugin.json" : "plugin.json"))
    let helper = bundle.appendingPathComponent("helper")
    let deployed = destination.appendingPathComponent("helper")
    try write("original", to: helper)
    let args = ["plugin", "sync", "--scope", scope]
    let environment = ["PATH": fixture.root.path]
    let label = "\(agent) review [\(scope)]"
    let destinationLabel =
      cursor ? "~/.cursor/plugins/local/review" : ".agents/local-plugins/review"
    func checkPreview(action: String) throws {
      let report = try fixture.success(args + ["--json"], environment: environment).json()
      let results = try #require(report["results"] as? [[String: Any]])
      let preview = try #require(results.first?["preview"] as? [String: Any])
      #expect(preview["commands"] as? [[String]] == [])
      if cursor {
        #expect((preview["configurationChanges"] as? [[String: Any]])?.isEmpty == true)
      }
      let files = try #require(preview["fileChanges"] as? [[String: String]])
      let output = try fixture.success(args, environment: environment).stdout
      #expect(output.contains(previewFooter))
      var expected = ["action": action, "destination": destination.path]
      if action == "copy" {
        #expect(files.count == 1)
        let file = try #require(files.first)
        let source = try #require(file["source"])
        #expect(
          URL(fileURLWithPath: source).resolvingSymlinksInPath().path
            == bundle.resolvingSymlinksInPath().path)
        expected["source"] = source
        let sourceLabel = cursor ? "~/.config/kagome/bundle" : bundle.standardizedFileURL.path
        #expect(output.contains("  Copy \(sourceLabel) → \(destinationLabel)\n"))
      } else {
        #expect(output.contains("  Remove \(destinationLabel)\n"))
      }
      #expect(files == [expected])
    }

    try checkPreview(action: "copy")
    #expect(!FileManager.default.fileExists(atPath: destination.path))
    let apply = args + ["--apply"]
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("\(label): installed (current)"))
    #expect(try String(contentsOf: deployed, encoding: .utf8) == "original")
    try write("revised", to: helper)
    try checkPreview(action: "copy")
    #expect(try String(contentsOf: deployed, encoding: .utf8) == "original")
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("\(label): updated (current)"))
    #expect(try String(contentsOf: deployed, encoding: .utf8) == "revised")

    try fixture.writeManifest(
      manifest.replacingOccurrences(of: "enabled: true", with: "enabled: false"), scope: scope)
    if cursor { try checkPreview(action: "remove") }
    #expect(FileManager.default.fileExists(atPath: destination.path))
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("\(label): disabled (current)"))
    #expect(FileManager.default.fileExists(atPath: destination.path) != cursor)
    #expect(
      try fixture.success(apply, environment: environment).stdout
        .contains("\(label): unchanged (current)"))
    #expect(try !fixture.success(args, environment: environment).stdout.contains(previewFooter))
  }

  @Test func codexAndClaudeRefreshLocalBundlesOnContentDrift() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      sources: {pack: {path: ./pack}}
      components:
        - {kind: plugin, mode: host, name: review, source: pack, path: review, agents: [codex, claude-code]}
      """, scope: "user")
    let pack = fixture.project.appendingPathComponent("pack")
    let bundle = pack.appendingPathComponent("review")
    let claude = ".claude-plugin/plugin.json"
    let codex = ".codex-plugin/plugin.json"
    let catalog = #"{"name":"work","plugins":[{"name":"review","source":"./review"}]}"#
    try write(catalog, to: pack.appendingPathComponent(".agents/plugins/marketplace.json"))
    try write(catalog, to: pack.appendingPathComponent(".claude-plugin/marketplace.json"))
    try write(
      """
      [marketplaces.work]
      source_type = "local"
      source = "\(pack.path)"
      [plugins."review@work"]
      enabled = true
      """, to: fixture.home.appendingPathComponent(".codex/config.toml"))
    try write(
      #"{"work":{"source":{"source":"directory","path":"\#(pack.path)"}}}"#,
      to: fixture.home.appendingPathComponent(".claude/plugins/known_marketplaces.json"))
    let claudeCache = fixture.home.appendingPathComponent(".claude/plugins/cache/work/review/1")
    let codexCache = fixture.home.appendingPathComponent(".codex/plugins/cache/work/review/1")
    try write(
      #"{"plugins":{"review@work":[{"scope":"user","installPath":"\#(claudeCache.path)"}]}}"#,
      to: fixture.home.appendingPathComponent(".claude/plugins/installed_plugins.json"))
    for file in [
      bundle.appendingPathComponent(claude), bundle.appendingPathComponent(codex),
      claudeCache.appendingPathComponent(claude), claudeCache.appendingPathComponent(codex),
      codexCache.appendingPathComponent(claude), codexCache.appendingPathComponent(codex),
    ] {
      try write(#"{"name":"review","version":"1"}"#, to: file)
    }
    try shim(
      "codex",
      body: #"""
        test "$*" = "plugin add review@work --json" || exit 2
        /bin/cp -R "\#(bundle.path)/." "$HOME/.codex/plugins/cache/work/review/1/"
        """#, fixture: fixture)
    try shim(
      "claude",
      body: #"""
        test "$*" = "plugin update review@work --scope user" || exit 2
        /bin/cp -R "\#(bundle.path)/." "$HOME/.claude/plugins/cache/work/review/1/"
        """#, fixture: fixture)
    let environment = ["PATH": fixture.root.path]
    let args = ["plugin", "sync", "--scope", "user"]
    let apply = args + ["--apply"]
    let current = try fixture.success(args, environment: environment).stdout
    #expect(current.contains("codex review (review@work) [user]: current"))
    #expect(current.contains("claude-code review (review@work) [user]: current"))
    #expect(!current.contains("Command "))
    try write("same-version edit", to: bundle.appendingPathComponent("helper"))
    let preview = try fixture.success(args, environment: environment).stdout
    #expect(preview.contains("codex review (review@work) [user]: outdated"))
    #expect(preview.contains("claude-code review (review@work) [user]: outdated"))
    #expect(preview.contains("Command codex plugin add review@work --json"))
    #expect(preview.contains("Command claude plugin update review@work --scope user"))
    let first = try fixture.success(apply, environment: environment).stdout
    #expect(first.contains("codex review (review@work) [user]: updated (current)"))
    #expect(first.contains("claude-code review (review@work) [user]: updated (current)"))
    #expect(
      try String(contentsOf: codexCache.appendingPathComponent("helper"), encoding: .utf8)
        == "same-version edit")

    try write(#"{"name":"review","version":"2"}"#, to: bundle.appendingPathComponent(claude))
    let claudeOnly = args + ["--agent", "claude-code"]
    let outdated = try fixture.success(claudeOnly, environment: environment).stdout
    #expect(outdated.contains("claude-code review (review@work) [user]: outdated"))
    #expect(outdated.contains("Command claude plugin update review@work --scope user"))
    let second = try fixture.success(claudeOnly + ["--apply"], environment: environment).stdout
    #expect(second.contains("claude-code review (review@work) [user]: updated (current)"))
    let calls = try String(
      contentsOf: fixture.home.appendingPathComponent("calls"), encoding: .utf8)
    #expect(
      calls
        == "codex plugin add review@work --json\nclaude plugin update review@work --scope user\nclaude plugin update review@work --scope user\n"
    )
  }

  @Test func cursorProjectCatalogPreservesJSONCAndTranslatesPluginID() throws {
    let fixture = try CLIFixture()
    let settings = fixture.project.appendingPathComponent(".cursor/settings.json")
    let original = #"""
      {
        // Keep the project heading.
        "plugins": {
          "curated/review": {
            "enabled": true, // Keep the toggle note.
          },
        },
        "unrelated": ["keep",],
      }
      """# + "\n"
    try write(original, to: settings)
    try fixture.writeManifest(
      """
      version: 1
      components:
        - {kind: plugin, mode: host, name: review, pluginId: review@curated, agents: [cursor], enabled: false}
      """)
    let args = ["plugin", "sync"]
    let preview = try fixture.success(args).stdout
    #expect(preview.contains(".cursor/settings.json plugins.curated/review.enabled true → false"))
    #expect(preview.contains(previewFooter))
    #expect(try String(contentsOf: settings, encoding: .utf8) == original)
    #expect(try fixture.success(args + ["--apply"]).stdout.contains("disabled (current)"))
    #expect(
      try String(contentsOf: settings, encoding: .utf8)
        == original.replacingOccurrences(of: "true", with: "false"))
    #expect(try fixture.success(args + ["--apply"]).stdout.contains("unchanged (current)"))
  }

  @Test func cursorProjectGitSettingsReportStringAndRemovalEdits() throws {
    let fixture = try CLIFixture()
    try write(#"{"name":"review"}"#, to: fixture.source.appendingPathComponent("plugin.json"))
    try write(
      #"{"name":"review"}"#, to: fixture.source.appendingPathComponent("nested/plugin.json"))
    try fixture.commit()
    let sha = try fixture.git(["rev-parse", "HEAD"]).stdout.trimmingCharacters(in: .newlines)
    let environment = [
      "GIT_CONFIG_COUNT": "1",
      "GIT_CONFIG_KEY_0": "url.\(fixture.source.absoluteString).insteadOf",
      "GIT_CONFIG_VALUE_0": "https://example.invalid/team/plugins.git",
    ]
    let settings = fixture.project.appendingPathComponent(".cursor/settings.json")
    try write(
      #"{"plugins":{"review":{"enabled":true,"gitUrl":"https://github.com/team/old","gitRef":"release"}}}"#,
      to: settings)
    let manifest = """
      version: 1
      sources: {remote: {url: https://example.invalid/team/plugins.git, requirement: {branch: main}}}
      components:
        - {kind: plugin, mode: host, name: review, source: remote, path: nested, agents: [cursor]}
      """
    try fixture.writeManifest(manifest)
    let args = ["plugin", "sync"]
    let report = try fixture.success(args + ["--json"], environment: environment).json()
    let results = try #require(report["results"] as? [[String: Any]])
    let preview = try #require(results.first?["preview"] as? [String: Any])
    let changes = try #require(preview["configurationChanges"] as? [[String: Any]])
    let byKey = Dictionary(grouping: changes) { ($0["key"] as? [String])?.last }
    #expect(byKey["gitUrl"]?.first?["before"] as? String == "https://github.com/team/old")
    #expect(
      byKey["gitUrl"]?.first?["after"] as? String == "https://example.invalid/team/plugins.git")
    #expect(byKey["gitRef"]?.first?["before"] as? String == "release")
    #expect(byKey["gitRef"]?.first?["after"] as? String == sha)
    #expect(byKey["gitPath"]?.first?["after"] as? String == "nested")
    let human = try fixture.success(args, environment: environment).stdout
    #expect(human.contains(#"plugins.review.gitRef "release" → "\#(sha)""#))
    #expect(
      human.contains(
        #"plugins.review.gitUrl "https://github.com/team/old" → "https://example.invalid/team/plugins.git""#
      ))
    #expect(human.contains(previewFooter))
    #expect(
      try fixture.success(args + ["--apply"], environment: environment).stdout.contains(
        "enabled (current)"))
    try fixture.writeManifest(manifest.replacingOccurrences(of: "path: nested", with: "path: '.'"))
    let removal = try fixture.success(args + ["--json"], environment: environment).json()
    let rows = try #require(removal["results"] as? [[String: Any]])
    let plan = try #require(rows.first?["preview"] as? [String: Any])
    let edits = try #require(plan["configurationChanges"] as? [[String: Any]])
    #expect(edits.first?["key"] as? [String] == ["plugins", "review", "gitPath"])
    #expect(edits.first?["after"] is NSNull)
    try fixture.success(args + ["--apply"], environment: environment)
    let document = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: settings))
        as? [String: Any])
    let plugins = try #require(document["plugins"] as? [String: [String: Any]])
    #expect(plugins["review"]?["gitUrl"] as? String == "https://example.invalid/team/plugins.git")
    #expect(plugins["review"]?["gitRef"] as? String == sha && plugins["review"]?["gitPath"] == nil)
  }

  private let previewFooter = "Preview only. Run again with --apply to synchronize host plugins.\n"

  @Test func doctorOmitsSkillBudgetsForEmptyRoot() throws {
    let fixture = try CLIFixture()
    let report = try fixture.success(["doctor", "--json"]).validatedJSON(schema: "doctor")
    let root = try doctorRoot(report)
    #expect(Set(root.keys) == ["root", "scope", "ok", "checks", "paths"])
    #expect((root["checks"] as? [Any])?.isEmpty == true)
    let human = try fixture.success(["doctor"]).stdout
    #expect(human.contains("\n. (project)\n"))
    #expect(human.hasSuffix("\n  No problems found.\n"))
  }

  @Test func doctorReportsSharedUserSkillsForScanningHosts() throws {
    let fixture = try CLIFixture()
    try fixture.skill()
    try fixture.commit()
    try fixture.success([
      "skill", "add", fixture.source.path, "demo", "--scope", "user", "--agent", "codex",
      "--mode", "copy",
    ])
    let shared = fixture.home.appendingPathComponent(".agents/skills")
    let link = shared.appendingPathComponent("demo")
    let copy = shared.appendingPathComponent("copied")
    let dangling = shared.appendingPathComponent(".dangling")
    let codexSkill = fixture.home.appendingPathComponent(".codex/skills/demo")
    let configHome = fixture.root.appendingPathComponent("config")
    let openCodeSkills = configHome.appendingPathComponent("opencode/skills")
    let missingSkill = openCodeSkills.appendingPathComponent("missing")
    let environment = ["XDG_CONFIG_HOME": configHome.path]
    let copiedBody = "---\nname: copied\ndescription: Shared copy\n---\n\nBody\n"
    try write(copiedBody, to: copy.appendingPathComponent("SKILL.md"))
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: codexSkill)
    try FileManager.default.createSymbolicLink(at: dangling, withDestinationURL: missingSkill)

    let privateSkills = [
      fixture.home.appendingPathComponent(".cursor/skills"),
      fixture.home.appendingPathComponent(".gemini/skills"),
      openCodeSkills,
    ]
    for directory in privateSkills {
      try write(
        "---\nname: private\ndescription: Private skill\n---\n\nBody\n",
        to: directory.appendingPathComponent("private/SKILL.md"))
    }

    let args = ["doctor", "--scope", "user", "--ci", "--json"]
    let expectedPaths = Set([link.path, copy.path, dangling.path])
    let sharedBytes = "demoFixture skill".utf8.count + "copiedShared copy".utf8.count
    for (agent, hasPrivateFixture) in [
      ("codex", false), ("cursor", true), ("gemini-cli", true), ("opencode", true),
      ("antigravity", false),
    ] {
      let report = try fixture.success(args + ["--agent", agent], environment: environment).json()
      let root = try doctorRoot(report)
      #expect(report["ok"] as? Bool == true && root["ok"] as? Bool == true)
      let checks = try #require(root["checks"] as? [[String: Any]])
      let warnings = checks.filter { $0["id"] as? String == "shared-user-skill" }
      #expect(warnings.count == expectedPaths.count)
      #expect(Set(warnings.compactMap { $0["path"] as? String }) == expectedPaths)
      #expect(
        warnings.allSatisfy {
          $0["kind"] as? String == "governance" && $0["status"] as? String == "warning"
        })
      let budgets = try #require(root["skillBudgets"] as? [[String: Any]])
      #expect(budgets.count == 1)
      let budget = try #require(budgets.first)
      #expect(budget["agent"] as? String == agent)
      #expect(budget["skills"] as? Int == (hasPrivateFixture ? 3 : 2))
      #expect(
        budget["utf8Bytes"] as? Int
          == sharedBytes + (hasPrivateFixture ? "privatePrivate skill".utf8.count : 0))
    }

    let filtered = try fixture.success(args + ["--agent", "claude-code"], environment: environment)
      .json()
    let filteredRoot = try doctorRoot(filtered)
    #expect(filtered["ok"] as? Bool == true && filteredRoot["ok"] as? Bool == true)
    let filteredChecks = try #require(filteredRoot["checks"] as? [[String: Any]])
    #expect(!filteredChecks.contains { $0["id"] as? String == "shared-user-skill" })
    #expect(filteredRoot["skillBudgets"] == nil)
    #expect(
      try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == codexSkill.path)
    #expect(
      try FileManager.default.destinationOfSymbolicLink(atPath: dangling.path)
        == missingSkill.path)
    let copyFile = copy.appendingPathComponent("SKILL.md")
    #expect(try String(contentsOf: copyFile, encoding: .utf8) == copiedBody)
  }

  @Test func doctorFiltersSkillCollisionsAndBudgetWarningsByAgent() throws {
    let fixture = try CLIFixture()
    let plugin = fixture.home.appendingPathComponent(".claude/plugins/cache/work/tools")
    let standalone = fixture.project.appendingPathComponent(".claude/skills/review/SKILL.md")
    try write(
      "---\nname: review\ndescription: Révision\n---\n\nBody\n",
      to: standalone)
    try write(
      #"{"name":"tools"}"#,
      to: plugin.appendingPathComponent(".claude-plugin/plugin.json"))
    try write(
      "---\nname: review\ndescription: Plugin\n---\n\nBody\n",
      to: plugin.appendingPathComponent("skills/review/SKILL.md"))
    try write(
      """
      {"plugins":{"tools@work":[{"scope":"user","installPath":"\(plugin.path)"}]}}
      """, to: fixture.home.appendingPathComponent(".claude/plugins/installed_plugins.json"))

    let codexPlugin = fixture.home.appendingPathComponent(".codex/plugins/cache/curated/pack/1.0.0")
    try write(
      "---\nname: review\ndescription: Standalone\n---\n\nBody\n",
      to: fixture.home.appendingPathComponent(".codex/skills/review/SKILL.md"))
    try write(
      #"{"name":"pack"}"#,
      to: codexPlugin.appendingPathComponent(".codex-plugin/plugin.json"))
    try write(
      "---\nname: review\ndescription: Plugin\n---\n\nBody\n",
      to: codexPlugin.appendingPathComponent("skills/review/SKILL.md"))
    try write(
      "[plugins.\"pack@curated\"]\nenabled = true\n",
      to: fixture.home.appendingPathComponent(".codex/config.toml"))

    let args = ["doctor", "--ci", "--json"]
    let environment = ["SLASH_COMMAND_TOOL_CHAR_BUDGET": "4"]
    let report = try fixture.success(args + ["--agent", "claude-code"], environment: environment)
      .json()
    let root = try doctorRoot(report)
    #expect(report["ok"] as? Bool == true && root["ok"] as? Bool == true)
    let checks = try #require(root["checks"] as? [[String: Any]])
    #expect(Set(checks.compactMap { $0["id"] as? String }) == ["skill-listing-budget"])
    #expect(
      checks.allSatisfy {
        $0["kind"] as? String == "governance" && $0["status"] as? String == "warning"
      })
    let budgets = try #require(root["skillBudgets"] as? [[String: Any]])
    #expect(budgets.count == 1)
    let budget = try #require(budgets.first)
    #expect(Set(budget.keys) == ["agent", "skills", "utf8Bytes", "advisoryThreshold", "estimate"])
    #expect(budget["agent"] as? String == "claude-code")
    let expectedClaudeBytes =
      "reviewRévision".utf8.count + "tools:reviewPlugin".utf8.count
    #expect(budget["skills"] as? Int == 2 && budget["utf8Bytes"] as? Int == expectedClaudeBytes)
    #expect(budget["advisoryThreshold"] as? Int == 4)
    #expect((budget["estimate"] as? String)?.contains("UTF-8 bytes") == true)

    let codexReport = try fixture.success(args + ["--agent", "codex"], environment: environment)
      .json()
    let codexRoot = try doctorRoot(codexReport)
    let codexChecks = try #require(codexRoot["checks"] as? [[String: Any]])
    #expect(
      Set(codexChecks.compactMap { $0["id"] as? String }) == ["plugin-skill-divergentTarget"])
    #expect(
      codexChecks.allSatisfy {
        $0["kind"] as? String == "governance" && $0["status"] as? String == "warning"
      })

    let filtered = try fixture.success(
      args + ["--agent", "antigravity"], environment: environment
    ).json()
    let filteredRoot = try doctorRoot(filtered)
    #expect((filteredRoot["checks"] as? [Any])?.isEmpty == true)
    #expect(filteredRoot["skillBudgets"] == nil)
  }

  @Test func doctorContinuesPolicyAuditWhenGovernanceDiscoveryFails() throws {
    let fixture = try CLIFixture()
    let skills = fixture.home.appendingPathComponent(".codex/skills")
    try FileManager.default.createDirectory(at: skills, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: skills.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: skills.path)
    }
    let result = try fixture.run(
      ["doctor", "--ci", "--json", "--require-organization-policy", "--agent", "codex"])
    #expect(result.status == 1 && result.stderr.isEmpty)
    let report = try result.json()
    #expect(report["ok"] as? Bool == false)
    let root = try doctorRoot(report)
    #expect(root["ok"] as? Bool == false && root["skillBudgets"] == nil)
    let checks = try #require(root["checks"] as? [[String: Any]])
    let policy = try #require(
      checks.first {
        $0["kind"] as? String == "sourcePolicy"
          && $0["id"] as? String == "missingOrganizationPolicy"
      })
    #expect(policy["status"] as? String == "error")
    let governance = try #require(
      checks.first {
        $0["kind"] as? String == "governance" && $0["id"] as? String == "governance-unavailable"
      })
    #expect(governance["status"] as? String == "warning")
  }

  private func doctorRoot(_ report: [String: Any]) throws -> [String: Any] {
    try #require((report["roots"] as? [[String: Any]])?.first)
  }

  private func shim(_ name: String, body: String, fixture: CLIFixture) throws {
    let file = fixture.root.appendingPathComponent(name)
    try write(
      #"""
      #!/bin/sh
      printf '%s %s\n' '\#(name)' "$*" >> "$HOME/calls"
      \#(body)

      """#, to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
  }

  private func write(_ text: String, to file: URL) throws {
    try FileManager.default.createDirectory(
      at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: file)
  }
}

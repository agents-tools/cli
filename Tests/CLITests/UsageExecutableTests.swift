import AgentsCredentials
import AgentsUsage
import ArgumentParser
import Foundation
import Testing

@testable import CLI

struct UsageExecutableTests {
  @Test func appRefreshIsUnavailableBeforeReadingCredentialStorage() throws {
    let fixture = try CLIFixture()
    let result = try fixture.run(
      ["usage", "--domain", "app", "--latest", "--json"],
      environment: ["AGENTS_CREDENTIALS_DIR": "invalid-relative-root"])
    #expect(result.status == 1 && result.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
    #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 1)
    #expect(error["message"] as? String == "Live refresh is unavailable for app credentials.")
  }

  @Test func cachedReportSkipsSessions() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let projects = fixture.credentials.appendingPathComponent(
      "profiles/claude/work/.claude/projects")
    try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: false)
    let line =
      #"{"type":"assistant","message":{"id":"private-sentinel","usage":{"input_tokens":38,"output_tokens":4}}}"#
    try Data(line.utf8).write(to: projects.appendingPathComponent("one.jsonl"))
    let flags = ["--profile", "work", "--domain", "cli", "--json"]
    let scan = try fixture.success(["usage", "show", "claude"] + flags)
    #expect(!scan.stdout.contains("private-sentinel"))
    let rows = try #require(try scan.json()["profiles"] as? [[String: Any]])
    let metrics = try #require(rows.first?["localUsage"] as? [String: Any])
    #expect(metrics["totalTokens"] as? Int == 42)
    let date = try #require(metrics["lastActivityAt"] as? String)
    #expect(ISO8601DateFormatter().date(from: date) != nil)
    let cached = try fixture.success(["usage", "--cached"] + flags)
    #expect(!cached.stdout.contains("localUsage"))
    #expect(
      !FileManager.default.fileExists(
        atPath: fixture.credentials.appendingPathComponent("usage-snapshots.json").path))
    let implicit = try fixture.success(["usage", "claude"] + flags)
    #expect(try implicit.json()["kind"] as? String == "usage")
    #expect(implicit.stdout.contains("totalTokens"))
    #expect(!implicit.stdout.contains("refresh"))
    #expect(try fixture.success(["usage"]).stdout.contains("claude  work"))
    for arguments in [
      ["claude", "--latest"], ["--domain", "app", "--latest"],
      ["codex", "--profile", "unknown", "--latest"],
    ] {
      let unsupported = try fixture.run(["usage"] + arguments)
      #expect(unsupported.status == 1 && unsupported.stderr.contains("Live refresh is unavailable"))
    }
    #expect(try fixture.run(["usage", "refresh", "claude", "work"]).status == 64)
  }

  @Test func boundedIngestionAndOfficialRefresh() throws {
    let fixture = try CLIFixture()
    try fixture.provider(
      "agy",
      script: #"""
        case "$*" in
          'acp --login') \#(providerAuthenticationScript(.agy)) ;;
          'usage --json') echo '{"quota":{"gemini-weekly":{"remaining_fraction":0.25}},"email":"private-sentinel"}' ;;
          *) exit 99 ;;
        esac
        """#)
    try #require(try fixture.cli(["login", "agy", "work"]).status == 0)
    func ingest(_ value: String) throws -> CLIResult {
      let input = fixture.root.appendingPathComponent("input")
      try Data(value.utf8).write(to: input)
      let handle = try FileHandle(forReadingFrom: input)
      defer { try? handle.close() }
      return try fixture.run(
        ["usage", "ingest", "agy", "work", "--domain", "cli", "--json"], input: handle)
    }
    let status =
      #"{"token":"private-sentinel","quota":{"gemini-weekly":{"remaining_fraction":0.55,"reset_in_seconds":500}}}"#
    let padded =
      status + String(repeating: " ", count: UsageOperations.inputLimit - status.utf8.count)
    let result = try ingest(padded)
    try #require(result.status == 0, "\(result.stderr)")
    #expect(try result.json()["domain"] as? String == "cli")
    let state = fixture.credentials.appendingPathComponent("usage-snapshots.json")
    let before = try Data(contentsOf: state)
    #expect(!String(decoding: before, as: UTF8.self).contains("private-sentinel"))
    for value in [padded + " ", "private-sentinel"] {
      let failure = try ingest(value)
      #expect(failure.status == 1 && failure.stdout.isEmpty)
      #expect(!failure.stderr.contains("private-sentinel"))
    }
    let show = ["usage", "show", "agy", "--domain", "cli", "--cached"]
    let text = try fixture.success(show)
    #expect(text.stdout.contains("55.0%") && text.stdout.contains("fresh"))
    let report = try fixture.success(show + ["--json"])
    let rows = try #require(try report.json()["profiles"] as? [[String: Any]])
    let quota = try #require(rows.first?["quota"] as? [[String: Any]])
    for field in ["observedAt", "resetsAt"] {
      let stamp = try #require(quota.first?[field] as? String)
      #expect(ISO8601DateFormatter().date(from: stamp) != nil)
    }
    #expect(try Data(contentsOf: state) == before)
    for path in [["usage", "agy"], ["usage", "show", "agy"]] {
      let latest = try fixture.success(
        path + ["--latest", "--domain", "cli", "--profile", "work", "--json"],
        environment: fixture.providerEnvironment)
      #expect(latest.stdout.contains("succeeded") && !latest.stdout.contains("private-sentinel"))
      #expect(latest.stderr.isEmpty)
    }
    try fixture.writeGlobalConfig(".gemini/config/sentinel", "global Antigravity config")
    let gitconfig = try fixture.writeGlobalConfig(".gitconfig", "# global Git config")
    try fixture.writeGlobalConfig(".agents/skills/sentinel", "global skills")
    var environment = fixture.providerEnvironment
    environment["AGENTS_CREDENTIALS_DIR"] = fixture.credentials.path
    let exec = ["credentials", "cli", "exec", "agy", "work", "--json", "--", "/bin/sh", "-ec"]
    let latest = [
      try fixture.executable().path, "usage", "agy", "--latest", "--domain", "cli",
      "--profile", "work", "--json",
    ]
    let shared = try fixture.success(
      exec + [
        #"""
        test "$GEMINI_HOME" = "$HOME/.gemini"
        test -L "$GEMINI_HOME/config"
        test "$(cat "$GEMINI_HOME/config/sentinel")" = 'global Antigravity config'
        test -L "$HOME/.gitconfig"
        test "$(cat "$HOME/.gitconfig")" = '# global Git config'
        test ! -L "$HOME/.agents"
        test -L "$HOME/.agents/skills"
        test "$(cat "$HOME/.agents/skills/sentinel")" = 'global skills'
        exec "$@"
        """#, "test",
      ] + latest, environment: environment)
    let sharedRows = try #require(try shared.json()["profiles"] as? [[String: Any]])
    let sharedRefresh = try #require(sharedRows.first?["refresh"] as? [String: Any])
    #expect(sharedRefresh["status"] as? String == "succeeded")

    let beforeRejectedRefresh = try Data(contentsOf: state)
    // Introduce the foreign link after outer admission so the nested command must reject it.
    let rejected = try fixture.run(
      exec + [
        #"""
        ln -s "$1" "$HOME/.gitignore_global"
        shift
        exec "$@"
        """#, "test", gitconfig.path,
      ] + latest, environment: environment)
    #expect(rejected.status == 1 && rejected.stderr.isEmpty)
    let rejectedRows = try #require(try rejected.json()["profiles"] as? [[String: Any]])
    let rejectedRefresh = try #require(rejectedRows.first?["refresh"] as? [String: String])
    #expect(rejectedRefresh["status"] == "failed")
    #expect(try Data(contentsOf: state) == beforeRejectedRefresh)

    let refreshed = try fixture.success(show + ["--json"])
    #expect(refreshed.stdout.contains("agyUsage") && !refreshed.stdout.contains("private-sentinel"))
    #expect(try fixture.cli(["remove", "agy", "work", "--yes"]).status == 0)
    #expect(try fixture.cli(["login", "agy", "work"]).status == 0)
    #expect(try !fixture.success(show + ["--json"]).stdout.contains("agyUsage"))
  }

  @Test func latestReportsMixedResultsAndPreservesSuccessfulWrites() throws {
    let fixture = try CLIFixture()
    try fixture.provider(
      "agy",
      script: #"""
        case "$*" in
          'acp --login') \#(providerAuthenticationScript(.agy)) ;;
          'usage --json')
            touch "$GEMINI_HOME/refresh-ran"
            case "$GEMINI_HOME" in
              */failed/.gemini)
                echo 'private-sentinel' >&2
                echo '{"error":"private-sentinel"}'
                exit 1 ;;
              *) echo '{"quota":{"gemini-weekly":{"remaining_fraction":0.25}},"email":"private-sentinel"}' ;;
            esac ;;
          *) exit 99 ;;
        esac
        """#)
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    for (provider, profile) in [("agy", "failed"), ("agy", "healthy"), ("claude", "offline")] {
      try #require(try fixture.cli(["login", provider, profile]).status == 0)
    }
    let input = fixture.root.appendingPathComponent("cached-usage.json")
    try Data(#"{"quota":{"gemini-weekly":{"remaining_fraction":0.55}}}"#.utf8).write(to: input)
    let handle = try FileHandle(forReadingFrom: input)
    defer { try? handle.close() }
    let ingest = try fixture.run(
      ["usage", "ingest", "agy", "failed", "--domain", "cli"], input: handle)
    #expect(ingest.status == 0)

    let healthyMarker = fixture.credentials.appendingPathComponent(
      "profiles/agy/healthy/.gemini/refresh-ran")
    let conflicting = try fixture.run(
      ["usage", "--latest", "--cached", "--json"], environment: fixture.providerEnvironment)
    #expect(conflicting.status == 64 && conflicting.stdout.isEmpty)
    #expect(!FileManager.default.fileExists(atPath: healthyMarker.path))

    let latest = try fixture.run(
      ["usage", "--latest", "--json"], environment: fixture.providerEnvironment)
    #expect(latest.status == 1 && latest.stderr.isEmpty)
    #expect(
      !latest.stdout.contains("private-sentinel") && !latest.stdout.contains("registrationID"))
    let report = try latest.json()
    #expect(report["schemaVersion"] as? Int == 1 && report["kind"] as? String == "usage")
    let rows = try #require(report["profiles"] as? [[String: Any]])
    for (name, status, percent) in [
      ("failed", "failed", 55), ("healthy", "succeeded", 25), ("offline", "unavailable", nil),
    ] as [(String, String, Int?)] {
      let row = try #require(
        rows.first { $0["domain"] as? String == "cli" && $0["profile"] as? String == name })
      let refresh = try #require(row["refresh"] as? [String: String])
      #expect(refresh["status"] == status)
      #expect(refresh["error"] == (status == "failed" ? "Live quota refresh failed." : nil))
      let quota = try #require(row["quota"] as? [[String: Any]])
      if let percent {
        let actual = try #require(quota.first?["remainingPercent"] as? Double)
        #expect(abs(actual - Double(percent)) < 0.00001)
      } else {
        #expect(quota.isEmpty)
      }
    }
    #expect(FileManager.default.fileExists(atPath: healthyMarker.path))
    let cached = try fixture.success([
      "usage", "agy", "--domain", "cli", "--profile", "healthy", "--cached",
    ])
    #expect(cached.stdout.contains("25.0%"))
    let human = try fixture.run(
      ["usage", "agy", "--domain", "cli", "--profile", "failed", "--latest"],
      environment: fixture.providerEnvironment)
    #expect(
      human.status == 1 && human.stdout.contains("Live quota refresh failed.")
        && human.stdout.contains("55.0%"))
    #expect(!human.stdout.contains("private-sentinel") && human.stderr.isEmpty)
  }

  @Test func sameNameRowsAndAmbiguousIngest() throws {
    let rows = try ["cli", "app"].map { domain in
      let record = """
        {"domain":"\(domain)","provider":"agy","profile":"work","registrationID":"\(UUID())",
         "capabilities":{"localSessions":false,"statusLineIngest":true,"officialRefresh":false},"quota":[]}
        """
      return try JSONDecoder().decode(ProfileUsageReport.self, from: Data(record.utf8))
    }
    let report = UsageReport(rows)
    #expect(report.profiles.map(\.domain) == ["cli", "app"])
    let json = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
    #expect(!json.contains("registrationID"))
    for domain in [nil, "cli", "app"] as [String?] {
      let args = ["usage", "ingest", "agy", "work"] + (domain.map { ["--domain", $0] } ?? [])
      let command = try #require(try Agents.parseAsRoot(args) as? UsageCommand.Ingest)
      do {
        try command.ingest(from: .nullDevice) { provider, profile, selection, _ in
          #expect(provider == .agy && profile == "work")
          #expect(selection?.rawValue == domain)
          if selection == nil { throw UsageError.ambiguousProfile }
        }
        #expect(domain != nil)
      } catch {
        let failure = AccountFailure(error)
        #expect(domain == nil && failure.code == 64 && failure.message.contains("--domain"))
      }
    }
  }

  @Test func codexRefreshSanitizesProviderErrors() throws {
    let fixture = try CLIFixture()
    try fixture.provider(
      "codex",
      script: #"""
        for arg; do last="$arg"; done
        if test "$last" = login; then \#(providerAuthenticationScript(.codex)); exit 0; fi
        read -r request
        echo '{"id":1,"error":{"message":"token_expired private-sentinel"}}'
        """#)
    try #require(try fixture.cli(["login", "codex", "work"]).status == 0)
    let failure = try fixture.run(
      ["usage", "codex", "--profile", "work", "--latest", "--json"],
      environment: fixture.providerEnvironment)
    #expect(failure.status == 1 && failure.stderr.isEmpty)
    #expect(
      failure.stdout.contains("Live quota refresh failed.")
        && !failure.stdout.contains("private-sentinel"))
  }
}

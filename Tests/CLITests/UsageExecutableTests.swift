import AgentsCredentials
import AgentsUsage
import ArgumentParser
import Foundation
import Testing

@testable import CLI

struct UsageExecutableTests {
  @Test func cachedReportSkipsSessions() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: #"echo auth > "$CLAUDE_CONFIG_DIR/auth""#)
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
    #expect(try fixture.run(["usage", "claude", "--domain", "cli"]).status == 64)
    let unsupported = try fixture.run(["usage", "refresh", "claude", "work"])
    #expect(unsupported.status == 1 && unsupported.stderr.contains("not supported"))
  }

  @Test func boundedIngestionAndOfficialRefresh() throws {
    let fixture = try CLIFixture()
    try fixture.provider(
      "agy",
      script: #"""
        case "$*" in
          'acp --login') echo auth > "$GEMINI_HOME/auth" ;;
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
    try fixture.success(
      ["usage", "refresh", "agy", "work", "--json"], environment: fixture.providerEnvironment)
    let refreshed = try fixture.success(show + ["--json"])
    #expect(refreshed.stdout.contains("agyUsage") && !refreshed.stdout.contains("private-sentinel"))
    #expect(try fixture.cli(["remove", "agy", "work", "--yes"]).status == 0)
    #expect(try fixture.cli(["login", "agy", "work"]).status == 0)
    #expect(try !fixture.success(show + ["--json"]).stdout.contains("agyUsage"))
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
        if test "$last" = login; then echo auth > "$CODEX_HOME/auth"; exit 0; fi
        read -r request
        echo '{"id":1,"error":{"message":"token_expired private-sentinel"}}'
        """#)
    try #require(try fixture.cli(["login", "codex", "work"]).status == 0)
    let failure = try fixture.run(
      ["usage", "refresh", "codex", "work", "--json"],
      environment: fixture.providerEnvironment)
    #expect(failure.status == 1 && failure.stdout.isEmpty)
    #expect(failure.stderr.contains("expired") && !failure.stderr.contains("private-sentinel"))
  }
}

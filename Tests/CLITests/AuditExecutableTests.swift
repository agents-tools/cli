import Foundation
import Testing

struct AuditExecutableTests {
  @Test func scanReportsAndExitCodes() throws {
    let cli = try CLIFixture()
    let file = cli.project.appendingPathComponent("team notes.md")
    let scan = ["audit", "--file", file.lastPathComponent]
    let prompt = "fixture prompt text"

    try Data(prompt.utf8).write(to: file)
    let clean = try cli.success(scan)
    #expect(clean.stdout.contains("1 scanned, 0 skipped, 0 incomplete"))

    try Data((prompt + "\u{200B}").utf8).write(to: file)
    let warning = try cli.run(scan + ["--format", "json"])
    #expect(warning.status == 2)
    #expect(warning.stderr.isEmpty)
    let json = try warning.json()
    #expect(json["passesCI"] as? Bool == true)
    #expect(json["ciExitCode"] as? Int == 0)
    let findings = try #require(json["findings"] as? [[String: Any]])
    #expect(findings.map { $0["reason"] as? String } == ["zeroWidthCharacter"])
    #expect(!warning.stdout.contains(prompt))
    try cli.success(scan + ["--ci"])

    try Data((prompt + "\u{202E}").utf8).write(to: file)
    let critical = try cli.run(scan + ["--ci", "--format", "sarif"])
    #expect(critical.status == 1)
    #expect(critical.stderr.isEmpty)
    #expect(!critical.stdout.contains(prompt))
    let sarif = try critical.json()
    #expect(sarif["version"] as? String == "2.1.0")
    let runs = try #require(sarif["runs"] as? [[String: Any]])
    let run = try #require(runs.first)
    #expect(run["columnKind"] as? String == "utf16CodeUnits")
    let results = try #require(run["results"] as? [[String: Any]])
    let finding = try #require(results.first)
    #expect(finding["level"] as? String == "error")
    #expect(finding["ruleId"] as? String == "bidiControl")
    let locations = try #require(finding["locations"] as? [[String: Any]])
    let physical = try #require(locations.first?["physicalLocation"] as? [String: Any])
    let artifact = try #require(physical["artifactLocation"] as? [String: Any])
    #expect(artifact["uri"] as? String == "team%20notes.md")
    let region = try #require(physical["region"] as? [String: Int])
    #expect(region == ["startLine": 1, "startColumn": prompt.utf16.count + 1])
  }

  @Test func scopeDiscoveryReportsFilteredAndIncompleteCoverage() throws {
    let cli = try CLIFixture()
    let directory = cli.project.appendingPathComponent(".claude/commands")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try Data("Inspect\u{202E}\n".utf8).write(to: directory.appendingPathComponent("review.md"))

    let codex = try cli.success(["audit", "--agent", "codex"])
    #expect(codex.stdout.contains("0 scanned, 0 skipped, 0 incomplete"))
    let claude = try cli.run(["audit", "--agent", "claude-code", "--ci"])
    #expect(claude.status == 1)
    #expect(claude.stdout.contains(".claude/commands/review.md"))
    let homeDirectory = cli.home.appendingPathComponent(".claude")
    try FileManager.default.createDirectory(at: homeDirectory, withIntermediateDirectories: true)
    try Data("Review project changes.\n".utf8).write(
      to: homeDirectory.appendingPathComponent("CLAUDE.md"))
    let user = try cli.success(["audit", "--scope", "user", "--agent", "claude-code"])
    #expect(user.stdout.contains("1 scanned, 0 skipped, 0 incomplete"))

    let skipped = try cli.success(["audit", "--file", "image.png"])
    #expect(skipped.stdout.contains("0 scanned, 1 skipped, 0 incomplete"))
    let missing = try cli.run(["audit", "--file", "missing.md", "--ci"])
    #expect(missing.status == 1)
    #expect(missing.stdout.contains("0 scanned, 0 skipped, 1 incomplete"))
    #expect(missing.stdout.contains("missing.md"))
    #expect(missing.stdout.contains("could not be read"))
    #expect(!FileManager.default.fileExists(atPath: cli.state("agents.resolved").path))
    #expect(!FileManager.default.fileExists(atPath: cli.state(".agents.lock").path))
  }

  @Test func stripOnlyWritesWithExplicitApply() throws {
    let cli = try CLIFixture()
    let file = cli.project.appendingPathComponent("prompt.md")
    let scan = ["audit", "--file", file.lastPathComponent]
    let strip = scan + ["--strip"]
    let before = Data("\u{FEFF}prompt text\u{202E}\r\n".utf8)
    let after = Data("\u{FEFF}prompt text\r\n".utf8)
    try before.write(to: file)

    let preview = try cli.success(strip)
    #expect(preview.stdout.contains("U+202E"))
    #expect(preview.stdout.contains("--apply"))
    #expect(!preview.stdout.contains("prompt text"))
    #expect(try Data(contentsOf: file) == before)

    let link = cli.project.appendingPathComponent("linked.md")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
    let refused = try cli.run(["audit", "--file", link.lastPathComponent, "--strip", "--apply"])
    #expect(refused.status == 1)
    #expect(refused.stdout.isEmpty)
    #expect(refused.stderr.contains("cannot be stripped"))
    #expect(try Data(contentsOf: file) == before)

    for invalid in [
      scan + ["--apply"], ["audit", "--strip", "--apply"],
      strip + ["--ci", "--apply"], strip + ["--format", "json", "--apply"],
      strip + ["--agent", "codex", "--apply"],
    ] {
      let result = try cli.run(invalid)
      #expect(result.status == 64)
      #expect(result.stdout.isEmpty)
      #expect(try Data(contentsOf: file) == before)
    }

    let applied = try cli.success(strip + ["--apply"])
    #expect(applied.stdout.contains("Applied"))
    #expect(!applied.stdout.contains("prompt text"))
    #expect(try Data(contentsOf: file) == after)
    try cli.success(scan)
  }
}

import Foundation
import Testing

struct SourceCredentialExecutableTests {
  @Test func scopedInspection() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      sources:
        demo: {url: 'https://packages.example.invalid:8443/team/agents.git'}
      """)
    try fixture.writeManifest(
      """
      version: 1
      sources:
        demo: {path: '\(fixture.source.path)'}
      """, scope: "user")

    let sourceResult = try fixture.run([
      "doctor", "--source", "demo@tag:release/v1", "--json",
    ])
    #expect(sourceResult.status == 1)
    let source = try sourceResult.json()
    #expect(source["schemaVersion"] as? Int == 1)
    #expect(source["scope"] as? String == "project")
    #expect(source["provider"] == nil)
    #expect(source["effectiveHost"] as? String == "packages.example.invalid:8443")
    #expect(source["transport"] as? String == "https")
    #expect(source["availability"] as? String == "unconfigured")
    #expect(source["credentialSource"] == nil && source["validation"] == nil)

    let policy = fixture.state("policy.yaml")
    try FileManager.default.createDirectory(
      at: policy.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("version: 1\nallow: [local]\n".utf8).write(to: policy)
    let denied = try fixture.run(["doctor", "--source", "demo", "--json"])
    #expect(denied.status == 1 && denied.stdout.isEmpty)
    #expect(denied.stderr.contains("Could not inspect source credentials."))

    let user = try fixture.success([
      "doctor", "--source", "demo", "--scope", "user", "--validate", "--json",
    ]).json()
    #expect(user["scope"] as? String == "user")
    #expect(user["transport"] as? String == "local")
    #expect(user["validation"] as? String == "indeterminate")

    let hostResult = try fixture.run([
      "doctor", "--host", "packages.example.invalid:8443", "--json",
    ])
    #expect(hostResult.status == 1)
    let host = try hostResult.json()
    #expect(host["effectiveHost"] as? String == "packages.example.invalid:8443")
    #expect(host["availability"] as? String == "unconfigured")
    #expect(host["scope"] == nil && host["provider"] == nil && host["validation"] == nil)

    let provider = try fixture.run(["doctor", "--host", "GitHub.COM:443"])
    #expect(provider.status == 1)
    #expect(provider.stdout.contains("Provider  github\n"))
  }

  @Test func modeConflictsAndRetiredCommands() throws {
    let fixture = try CLIFixture()
    for arguments in [
      ["doctor", "--validate"],
      ["doctor", "--host", "github.com", "--source", "demo"],
      ["doctor", "--host", "github.com", "--validate"],
      ["doctor", "--host", "github.com", "--scope", "project"],
      ["doctor", "--host", "github.com/fixture"],
      ["doctor", "--host", "packages.example.invalid:"],
      ["doctor", "--host", "packages.example.invalid:99999999999999999999999"],
      ["doctor", "--source", "demo", "--agent", "codex"],
      ["doctor", "--source", "demo", "--root", "."],
      ["doctor", "--host", "github.com", "--ci"],
      ["doctor", "--host", "github.com", "--require-organization-policy"],
      ["auth", "--help"], ["auth", "check"], ["auth", "export", "--source", "demo"],
    ] {
      let invalid = try fixture.run(arguments)
      #expect(invalid.status == 64 && invalid.stdout.isEmpty, "\(arguments)")
    }
  }

  @Test(arguments: [false, true])
  func misplacedRootValueDoesNotExposeSourceSelector(json: Bool) throws {
    let fixture = try CLIFixture()
    let secret = "private-sentinel"
    let result = try fixture.run(
      ["--root", "install", "--source", "https://\(secret)@example.invalid/team.git", "doctor"]
        + (json ? ["--json"] : []))

    #expect(result.status == 64 && result.stdout.isEmpty)
    #expect(!result.stderr.contains(secret))
    if json {
      let error = try #require(
        JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
      #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 64)
    } else {
      #expect(result.stderr.contains("Invalid source credential arguments."))
    }
  }

  @Test func secretBearingSelectorsAndAuthoritiesAreRedacted() throws {
    let fixture = try CLIFixture()
    let secret = "private-sentinel"
    let source = "https://\(secret)@example.invalid/team.git"
    for (arguments, code) in [
      (["doctor", "--source", source], 1),
      (["doctor", "--source=\(source)", "--unknown", secret], 64),
      (["doctor", "--host", "\(secret)@example.invalid"], 64),
      (["--host", "\(secret)@example.invalid", "doctor"], 64),
      (["--", "doctor", "--host=example.invalid/\(secret)"], 64),
      (["doctor", "--", "--source", source], 64),
    ] {
      for format in [[], ["--json"]] {
        let result = try fixture.run(arguments + format)
        #expect(result.status == code, "\(arguments)")
        #expect(!result.stdout.contains(secret) && !result.stderr.contains(secret))
        if code == 64 { #expect(result.stdout.isEmpty) }
      }
    }
  }
}

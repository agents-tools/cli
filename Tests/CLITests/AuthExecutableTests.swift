import Foundation
import Testing

struct AuthExecutableTests {
  @Test func scopedInspectionAndPipeOnlyExport() throws {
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
      "auth", "check", "--source", "demo@tag:release/v1", "--json",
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

    try Data("version: 1\nallow: [local]\n".utf8).write(to: fixture.state("source-policy.yaml"))
    let denied = try fixture.run(["auth", "check", "--source", "demo", "--json"])
    #expect(denied.status == 1 && denied.stdout.isEmpty)
    #expect(denied.stderr.contains("project source policy: notAllowed"))

    let user = try fixture.success([
      "auth", "check", "--source", "demo", "--scope", "user", "--validate", "--json",
    ]).json()
    #expect(user["scope"] as? String == "user")
    #expect(user["transport"] as? String == "local")
    #expect(user["validation"] as? String == "indeterminate")

    let hostResult = try fixture.run([
      "auth", "check", "--host", "packages.example.invalid:8443", "--json",
    ])
    #expect(hostResult.status == 1)
    let host = try hostResult.json()
    #expect(host["effectiveHost"] as? String == "packages.example.invalid:8443")
    #expect(host["availability"] as? String == "unconfigured")
    #expect(host["scope"] == nil && host["provider"] == nil && host["validation"] == nil)

    let provider = try fixture.run(["auth", "check", "--host", "GitHub.COM:443"])
    #expect(provider.status == 1)
    #expect(provider.stdout.contains("Provider  github\n"))

    for arguments in [
      ["check"], ["check", "--host", "github.com", "--source", "demo"],
      ["check", "--host", "github.com", "--validate"], ["check", "--host", "github.com/fixture"],
      ["check", "--host", "packages.example.invalid:"],
      ["check", "--host", "packages.example.invalid:99999999999999999999999"],
      ["export", "--source", "demo", "--json"],
    ] {
      let invalid = try fixture.run(["auth"] + arguments)
      #expect(invalid.status == 64 && invalid.stdout.isEmpty)
    }

    let export = try fixture.run(["auth", "export", "--scope", "user", "--source", "demo"])
    #expect(export.status == 1 && export.stdout.isEmpty)
    #expect(export.stderr.contains("pipe-backed stdout"))
  }
}

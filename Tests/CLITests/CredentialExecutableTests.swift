import Foundation
import KagomeCredentials
import Testing

@testable import CLI

func providerAuthenticationScript(_ provider: ProviderID) -> String {
  switch provider {
  case .codex:
    #"umask 077; printf '%s' '{"tokens":{"access_token":"private-sentinel"}}' > "$CODEX_HOME/auth.json""#
  case .claude:
    #"umask 077; printf '%s' '{"claudeAiOauth":{"accessToken":"private-sentinel"}}' > "$CLAUDE_CONFIG_DIR/.credentials.json""#
  case .agy:
    #"umask 077; mkdir -p "$GEMINI_HOME/antigravity-cli"; printf '%s' '{"access_token":"private-sentinel"}' > "$GEMINI_HOME/antigravity-cli/antigravity-oauth-token""#
  }
}

extension CLIFixture {
  var credentials: URL { home.appendingPathComponent(".local/share/kagome/credentials/cli") }

  var providerEnvironment: [String: String] {
    [
      "PATH": source.path + ":/usr/bin:/bin", "OPENAI_API_KEY": "private-sentinel",
      "ANTHROPIC_API_KEY": "private-sentinel", "GOOGLE_API_KEY": "private-sentinel",
    ]
  }

  func provider(_ name: String, script: String) throws {
    let path = source.appendingPathComponent(name)
    try Data(("#!/bin/sh\nset -eu\n" + script + "\n").utf8).write(to: path)
    try #require(chmod(path.path, 0o700) == 0)
  }

  func cli(_ arguments: [String]) throws -> CLIResult {
    try run(["credentials", "cli"] + arguments, environment: providerEnvironment)
  }

  @discardableResult
  func writeGlobalConfig(_ path: String, _ contents: String) throws -> URL {
    let target = home.appendingPathComponent(path)
    try FileManager.default.createDirectory(
      at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(contents.utf8).write(to: target)
    return target
  }
}

struct CredentialExecutableTests {
  @Test(arguments: ["codex", "claude", "agy"])
  func loginListAndRemove(provider: String) throws {
    let fixture = try CLIFixture()
    let key: String
    let login: String
    let folder: String
    let secret: String
    switch provider {
    case "codex":
      key = "CODEX_HOME"
      login = "login"
      folder = ".codex"
      secret = "OPENAI_API_KEY"
    case "claude":
      key = "CLAUDE_CONFIG_DIR"
      login = ""
      folder = ".claude"
      secret = "ANTHROPIC_API_KEY"
    default:
      key = "GEMINI_HOME"
      login = "acp --login"
      folder = ".gemini"
      secret = "GOOGLE_API_KEY"
    }
    let id = try #require(ProviderID(rawValue: provider))
    let root = fixture.credentials
    let account = root.appendingPathComponent("profiles/\(provider)/work")
    let directory = account.appendingPathComponent(folder)
    let checkOverrides =
      id == .codex
      ? #"""
      test "$1" = -c
      test "$2" = 'cli_auth_credentials_store="file"'
      test "$3" = -c
      test "$4" = "sqlite_home=\"$CODEX_HOME\""
      test "$5" = -c
      test "$6" = "log_dir=\"$CODEX_HOME/log\""
      shift 6
      if test "$1" = doctor; then test "$*" = 'doctor --source child --json'; fi
      """# : ""
    try fixture.provider(
      provider,
      script: """
        test "$\(key)" = "\(directory.path)"
        if printenv \(secret) >/dev/null; then exit 6; fi
        \(checkOverrides)
        if test "$*" = '\(login)'; then
          \(providerAuthenticationScript(id))
          echo 'Login completed'
          exit 0
        fi
        for arg; do last="$arg"; done
        printf '%s' "$last"
        """)
    let result = try fixture.cli(["login", provider, "work", "--json"])
    try #require(result.status == 0, "\(result.stderr)")
    #expect(result.stderr == "Login completed\n")
    #expect(try result.json()["action"] as? String == "login")
    let state = root.appendingPathComponent("state.json")
    let before = try Data(contentsOf: state)
    #expect(!String(decoding: before, as: UTF8.self).contains("private-sentinel"))
    let report = try fixture.success(
      ["credentials", "cli", "list", provider, "--json"],
      environment: fixture.providerEnvironment)
    let object = try report.validatedJSON(schema: "credentials")
    #expect(object["app"] == nil && object["schemaVersion"] as? Int == 1)
    #expect(!report.stdout.contains("private-sentinel") && !report.stdout.contains("fingerprint"))
    #expect(!report.stdout.contains("registrationID"))
    let section = try #require(object["cli"] as? [String: Any])
    let row = try #require((section["profiles"] as? [[String: Any]])?.first)
    #expect(row["available"] as? Bool == true && row["lastUsedAt"] == nil)
    #expect(row["activeLease"] as? Bool == false)
    #expect(row["leaseMode"] as? String == "idle" && row["activeSessionCount"] as? Int == 0)
    let loggedIn = try #require(row["lastLoginAt"] as? String)
    #expect(ISO8601DateFormatter().date(from: loggedIn) != nil)
    #expect(try Data(contentsOf: state) == before)
    #expect(try fixture.cli(["remove", provider, "work"]).status == 64)
    let removal = provider == "codex" ? "logout" : "remove"
    #expect(try fixture.cli([removal, provider, "work", "--yes"]).status == 0)
    #expect(!FileManager.default.fileExists(atPath: account.path))
  }

  @Test func doctorReportsShadowingAndForeignLinksWithoutChangingThem() throws {
    let fixture = try CLIFixture()
    try fixture.provider("codex", script: providerAuthenticationScript(.codex))
    try #require(try fixture.cli(["login", "codex", "work"]).status == 0)
    let global = try fixture.writeGlobalConfig(".codex/config.toml", #"model = "global""#)
    let sentinel = try fixture.writeGlobalConfig("sentinel.md", "external sentinel")
    let directory = fixture.credentials.appendingPathComponent("profiles/codex/work/.codex")
    let local = directory.appendingPathComponent("config.toml")
    let foreign = directory.appendingPathComponent("AGENTS.md")
    let state = fixture.credentials.appendingPathComponent("state.json")
    let before = try Data(contentsOf: state)
    let localContent = #"model = "local""#
    try Data(localContent.utf8).write(to: local)
    try #require(chmod(local.path, 0o600) == 0)
    let files = FileManager.default
    try files.createSymbolicLink(atPath: foreign.path, withDestinationPath: sentinel.path)

    let checks = try overlayChecks(fixture, provider: "codex", exitStatus: 1)
    #expect(
      checks.contains {
        $0["item"] == "codex-work overlay .codex/config.toml" && $0["status"] == "warning"
          && $0["message"]?.contains("Move it aside while the profile is idle") == true
          && $0["message"]?.contains("without logging in again") == true
      })
    #expect(
      checks.contains {
        $0["item"] == "codex-work overlay .codex/AGENTS.md" && $0["status"] == "error"
          && $0["message"]?.contains("Unexpected symlink") == true
      })
    #expect(try files.destinationOfSymbolicLink(atPath: foreign.path) == sentinel.path)
    #expect(
      try files.attributesOfItem(atPath: local.path)[.type] as? FileAttributeType == .typeRegular)
    #expect(try String(contentsOf: local, encoding: .utf8) == localContent)
    #expect(try Data(contentsOf: state) == before)

    try #require(try fixture.cli(["remove", "codex", "work", "--yes"]).status == 0)
    #expect(!files.fileExists(atPath: directory.deletingLastPathComponent().path))
    #expect(try String(contentsOf: global, encoding: .utf8) == #"model = "global""#)
    #expect(try String(contentsOf: sentinel, encoding: .utf8) == "external sentinel")
  }

  @Test func claudeSkipsGlobalSettingsThatBecomeIneligible() throws {
    let fixture = try CLIFixture()
    let global = try fixture.writeGlobalConfig(".claude/settings.json", "{}")
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let local = fixture.credentials.appendingPathComponent(
      "profiles/claude/work/.claude/settings.json")
    let files = FileManager.default
    let expectedTarget = try files.destinationOfSymbolicLink(atPath: local.path)
    let settings = #"{"env":{"ANTHROPIC_AUTH_TOKEN":"private-sentinel"}}"#
    try Data(settings.utf8).write(to: global)

    let checks = try overlayChecks(fixture, provider: "claude")
    #expect(
      checks.contains {
        $0["item"] == "claude-work overlay .claude/settings.json" && $0["status"] == "warning"
          && $0["message"]?.contains("contain authentication overrides") == true
      })
    #expect(try files.destinationOfSymbolicLink(atPath: local.path) == expectedTarget)
    #expect(try String(contentsOf: global, encoding: .utf8) == settings)
  }

  private func overlayChecks(
    _ fixture: CLIFixture, provider: String, exitStatus: Int32 = 0
  ) throws -> [[String: String]] {
    let report = try fixture.run(["credentials", "doctor", provider, "--json"])
    try #require(report.status == exitStatus && report.stderr.isEmpty, "\(report.stdout)")
    #expect(!report.stdout.contains("private-sentinel"))
    let object = try report.validatedJSON(schema: "credential-doctor")
    #expect(object["schemaVersion"] as? Int == 1 && object["ok"] as? Bool == (exitStatus == 0))
    let cli = try #require(object["cli"] as? [String: Any])
    return try #require(cli["checks"] as? [[String: String]])
  }

  @Test func unsafeProviderDirectoryProducesOneJSONError() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let directory = fixture.credentials.appendingPathComponent("profiles/claude")
    try #require(chmod(directory.path, 0o770) == 0)
    let result = try fixture.cli(["login", "claude", "work", "--json"])
    #expect(result.status == 1 && result.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
    #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 1)
  }

  @Test(arguments: ["codex", "claude", "agy"])
  func doctorUsesProviderAuthentication(_ provider: String) throws {
    let fixture = try CLIFixture()
    let id = try #require(ProviderID(rawValue: provider))
    try fixture.provider(provider, script: providerAuthenticationScript(id))
    try #require(try fixture.cli(["login", provider, "work"]).status == 0)
    let account = fixture.credentials.appendingPathComponent("profiles/\(provider)/work")
    let authPath: String
    switch id {
    case .codex: authPath = ".codex/auth.json"
    case .claude: authPath = ".claude/.credentials.json"
    case .agy: authPath = ".gemini/antigravity-cli/antigravity-oauth-token"
    }
    try Data("rotated-private-sentinel".utf8).write(to: account.appendingPathComponent(authPath))
    try FileManager.default.createSymbolicLink(
      atPath: account.appendingPathComponent("cli.log").path,
      withDestinationPath: "/nonexistent")
    let doctor = try fixture.success(["credentials", "doctor", provider, "--json"])
    #expect(!doctor.stdout.contains("private-sentinel") && !doctor.stdout.contains("fingerprint"))
    let cli = try #require(try doctor.json()["cli"] as? [String: Any])
    let checks = try #require(cli["checks"] as? [[String: Any]])
    #expect(
      checks.contains {
        $0["item"] as? String == "\(provider)-work auth" && $0["status"] as? String == "ok"
      })
  }

  @Test func loginLocksRegisteredProfile() throws {
    let fixture = try CLIFixture()
    let authenticate = providerAuthenticationScript(.claude)
    try fixture.provider("claude", script: authenticate)
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    try fixture.provider("claude", script: waitForLeaseTest + "\n" + authenticate)
    try withRunningCredentialChild(fixture, ["login", "claude", "work"]) {
      try expectLeaseStatus(
        fixture, label: "locked (mutating)", mode: "exclusive", count: 0, available: false)
      try expectProfileBusy(fixture, ["remove", "claude", "work", "--yes"])
    }
    try expectLeaseStatus(fixture, label: "available", mode: "idle", count: 0, available: true)
  }

  @Test func cooldownReportsAvailability() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let cooldown = try fixture.cli([
      "cooldown", "claude", "work", "--for", "1h", "--reason", "quota", "--json",
    ])
    try #require(cooldown.status == 0, "\(cooldown.stderr)")
    let action = try cooldown.validatedJSON(schema: "account-action")
    #expect(action["action"] as? String == "cooldown")

    let list = try fixture.cli(["list", "claude", "--json"])
    let report = try list.validatedJSON(schema: "credentials")
    let section = try #require(report["cli"] as? [String: Any])
    let row = try #require((section["profiles"] as? [[String: Any]])?.first)
    #expect(row["available"] as? Bool == false)
    #expect((row["remainingCooldownSeconds"] as? Int ?? 0) > 0)
    #expect(row["cooldownUntil"] is String)
    #expect(try fixture.cli(["list", "claude"]).stdout.contains("cooldown ("))
  }

  private let waitForLeaseTest = #": > "$FACET_TEST_LEASE_READY"; read -r _ || :"#

  private func withRunningCredentialChild(
    _ fixture: CLIFixture, _ arguments: [String], whileRunning: () throws -> Void
  ) throws {
    let ready = fixture.root.appendingPathComponent(UUID().uuidString)
    let input = Pipe()
    let process = Process()
    process.executableURL = try fixture.executable()
    process.arguments = ["credentials", "cli"] + arguments
    process.currentDirectoryURL = fixture.project
    var environment = fixture.environment.merging(fixture.providerEnvironment) { _, override in
      override
    }
    environment["FACET_TEST_LEASE_READY"] = ready.path
    process.environment = environment
    process.standardInput = input
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    defer {
      // EOF releases the child even if an assertion fails while it holds the lease.
      try? input.fileHandleForWriting.close()
      process.waitUntilExit()
      #expect(process.terminationStatus == 0, "\(arguments)")
    }
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(10)
    while process.isRunning && !FileManager.default.fileExists(atPath: ready.path)
      && clock.now < deadline
    {
      Thread.sleep(forTimeInterval: 0.01)
    }
    try #require(process.isRunning && FileManager.default.fileExists(atPath: ready.path))
    try whileRunning()
  }

  private func expectLeaseStatus(
    _ fixture: CLIFixture, label: String, mode: String, count: Int, available: Bool
  ) throws {
    let status = ["credentials", "status", "claude", "--domain", "cli"]
    let human = try fixture.success(status)
    #expect(human.stdout == "cli\n  claude  work  \(label)\n")
    let report = try fixture.success(status + ["--json"]).validatedJSON(schema: "credentials")
    let section = try #require(report["cli"] as? [String: Any])
    let profiles = try #require(section["profiles"] as? [[String: Any]])
    try #require(profiles.count == 1)
    #expect(profiles[0]["profile"] as? String == "work")
    #expect(profiles[0]["ready"] as? Bool == true)
    #expect(profiles[0]["leaseMode"] as? String == mode)
    #expect(profiles[0]["activeSessionCount"] as? Int == count)
    #expect(profiles[0]["activeLease"] as? Bool == (mode != "idle"))
    #expect(profiles[0]["available"] as? Bool == available)
  }

  private func expectProfileBusy(_ fixture: CLIFixture, _ arguments: [String]) throws {
    var arguments = arguments
    arguments.insert("--json", at: arguments.firstIndex(of: "--") ?? arguments.endIndex)
    let result = try fixture.cli(arguments)
    #expect(result.status == 1 && result.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
    #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 1)
    #expect(error["message"] as? String == "The profile is in use.")
  }

  @Test func rejectedArgumentsAreNeverEchoed() throws {
    let fixture = try CLIFixture()
    let token = "private-sentinel"
    for args in [
      ["--", "credentials", "app", "save", "agy", "work", "--hint", token],
      ["--", "usage", "ingest", "agy", token],
      ["--hint", token, "credentials", "app", "save", "agy", "work"],
      ["--profile", "install", "--hint", token, "credentials", "app", "save", "agy", "work"],
      ["--profile", token, "usage", "--cached"],
      ["credentials", token], ["help", "credentials", "cli", token],
      ["credentials", "status", token], ["credentials", "cli", "list", "--" + token],
      ["credentials", "app", "save", "agy", "bad/name", "--hint", token],
      ["credentials", "app", "remove", "agy", token],
      ["credentials", "cli", "exec", "codex", token, "--auto"],
      ["credentials", "cli", "exec", "codex", token],
      ["credentials", "cli", "shim", "sync", token],
      ["credentials", "cli", "cooldown", "codex", "one", "--for", token],
      ["credentials", "cli", "alias", "resolve", token], ["usage", token, "--help"],
      ["usage", "show", "codex", "--domain", token], ["usage", "--profile", token + "/bad"],
      ["usage", "ingest", "claude", "../" + token],
      ["usage", "refresh", "agy", token, "--" + token],
    ] {
      for json in [true, false] {
        let result = try fixture.run(args + (json ? ["--json"] : []))
        #expect(result.status == 64 && result.stdout.isEmpty)
        #expect(!result.stderr.isEmpty && !result.stderr.contains(token))
        if json {
          let object = try #require(
            JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
          #expect(
            object["schemaVersion"] as? Int == 1 && object["kind"] as? String == "accountError"
              && object["code"] as? Int == 64)
        } else {
          #expect(result.stderr.hasPrefix("Error: "))
        }
      }
    }
    #expect(!FileManager.default.fileExists(atPath: fixture.credentials.path))
  }

  @Test func earlyCommandPathErrorsRedactArguments() throws {
    let fixture = try CLIFixture()
    let secret = "secret-argument-sentinel"
    for path in [
      ["credentials", secret], ["credentials", "cli", secret],
      ["credentials", "app", secret], ["usage", secret],
      ["credentials", "cli", "alias", secret],
    ] {
      for suffix in [[], ["--json"]] {
        let result = try fixture.run(path + suffix)
        #expect(result.status == 64)
        #expect(!result.stdout.contains(secret) && !result.stderr.contains(secret))
        if !suffix.isEmpty {
          let object = try #require(
            JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
          #expect(object["kind"] as? String == "accountError")
        }
      }
    }
  }

}

extension CredentialExecutableTests {
  @Test func swiftBarKeepsSameNameDomainsSeparate() throws {
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/jq") else { return }
    let fixture = try CLIFixture()
    let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Examples/swiftbar-facet.10s.sh")
    try fixture.provider(
      "facet",
      script: #"""
        case "$*" in
          'credentials status --json')
            cat <<'JSON'
        {"schemaVersion":1,"kind":"credentialStatus",
         "app":{"supported":true,"profiles":[{"provider":"agy","profile":"work","available":true}]},
         "cli":{"profiles":[
           {"provider":"agy","profile":"work","ready":true,"available":true,"activeLease":true,"leaseMode":"shared","activeSessionCount":2},
           {"provider":"agy","profile":"locked","ready":true,"available":false,"activeLease":true,"leaseMode":"exclusive","activeSessionCount":0},
           {"provider":"agy","profile":"idle","ready":true,"available":true,"activeLease":false,"leaseMode":"idle","activeSessionCount":0}]}}
        JSON
            ;;
          'usage --cached --json')
            cat <<'JSON'
        {"schemaVersion":1,"kind":"usage","profiles":[
          {"domain":"cli","provider":"agy","profile":"work","capabilities":{"officialRefresh":true},"quota":[{"label":"weekly","remainingPercent":40,"freshness":"cached"}]},
          {"domain":"cli","provider":"agy","profile":"locked","capabilities":{"officialRefresh":true}},
          {"domain":"app","provider":"agy","profile":"work","quota":[{"label":"weekly","remainingPercent":70,"freshness":"fresh"}]}]}
        JSON
            ;;
          *) exit 99 ;;
        esac
        """#)
    let result = try fixture.process(
      example, [], directory: fixture.project,
      overrides: fixture.providerEnvironment)
    #expect(result.status == 0 && result.stderr.isEmpty)
    #expect(result.stdout.contains("70% left · fresh"))
    #expect(result.stdout.contains("40% left · cached"))
    #expect(result.stdout.contains("--agy · work · active (2)"))
    #expect(result.stdout.contains("--agy · locked · locked"))
    #expect(result.stdout.contains("--agy · idle · available"))
    #expect(result.stdout.contains("param1=credentials param2=app param3=use"))
    #expect(
      result.stdout.contains(
        "param1=usage param2=agy param3=--domain param4=cli param5=--profile param6=work param7=--latest"
      ))
    #expect(!result.stdout.contains("param6=locked param7=--latest"))
  }
}

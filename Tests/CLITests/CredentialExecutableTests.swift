import AgentsCredentials
import Foundation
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
  var credentials: URL { home.appendingPathComponent(".agents/credentials/cli") }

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
}

struct CredentialExecutableTests {
  @Test(arguments: ["codex", "claude", "agy"])
  func loginPreviewExecAndAliases(provider: String) throws {
    let fixture = try CLIFixture()
    let key: String
    let login: String
    let folder: String
    let secret: String
    switch provider {
    case "codex":
      key = "CODEX_HOME"
      login = #"-c cli_auth_credentials_store="file" login"#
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
    try fixture.provider(
      provider,
      script: """
        test "$\(key)" = "\(directory.path)"
        if printenv \(secret) >/dev/null; then exit 6; fi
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
    let alias = provider + "-work"
    let bin = root.appendingPathComponent("bin")
    #expect(!FileManager.default.fileExists(atPath: bin.appendingPathComponent(provider).path))
    for args in [
      ["alias", "resolve", alias, "--json"],
      ["exec", provider, "work", "--dry-run", "--json", "--", provider],
      [
        "exec", provider, "work", "--dry-run", "--workdir", fixture.source.path, "--json", "--",
        provider,
      ],
    ] {
      let preview = try fixture.cli(args)
      try #require(preview.status == 0 && preview.stderr.isEmpty)
      #expect(!preview.stdout.contains("private-sentinel"))
      let plan = try preview.json()
      #expect(plan["schemaVersion"] as? Int == 1 && plan["kind"] as? String == "credentialLaunch")
      #expect(plan["profile"] as? String == "work")
      #expect(plan["accountDirectory"] as? String == account.path)
      let env = try #require(plan["env"] as? [String: String])
      #expect(env[key] == directory.path)
      #expect(env.count == (provider == "agy" ? 4 : 1))
      #expect((plan["unsetEnv"] as? [String])?.contains(secret) == true)
    }
    let report = try fixture.success(
      ["credentials", "status", provider, "--domain", "cli", "--json"],
      environment: fixture.providerEnvironment)
    let object = try report.json()
    #expect(object["app"] == nil && object["schemaVersion"] as? Int == 1)
    #expect(!report.stdout.contains("private-sentinel") && !report.stdout.contains("fingerprint"))
    #expect(!report.stdout.contains("registrationID"))
    let section = try #require(object["cli"] as? [String: Any])
    let row = try #require((section["profiles"] as? [[String: Any]])?.first)
    #expect(row["available"] as? Bool == true && row["lastUsedAt"] == nil)
    #expect(row["aliasCommand"] as? String == alias)
    let loggedIn = try #require(row["lastLoginAt"] as? String)
    #expect(ISO8601DateFormatter().date(from: loggedIn) != nil)
    #expect(try Data(contentsOf: state) == before)
    let payload = "{\"jsonrpc\":\"2.0\",\"id\":1}\r\n"
    let viaAlias = try fixture.process(
      bin.appendingPathComponent(alias),
      ["--help", "--version", "--json", payload], directory: fixture.project,
      overrides: fixture.providerEnvironment)
    #expect(viaAlias.status == 0 && viaAlias.stdout == payload)
    #expect(viaAlias.stderr == "[agents] selected provider=\(provider) profile=work\n")
    #expect(
      !viaAlias.stdout.contains("private-sentinel") && !viaAlias.stderr.contains("private-sentinel")
    )
    let exec = ["exec", provider, "work", "--json", "--workdir", fixture.source.path, "--"]
    let live = try fixture.cli(exec + ["./" + provider, "--version", "--", payload])
    #expect(live.status == 0 && live.stdout == payload && live.stderr.isEmpty)
    let forwarded = try fixture.cli([
      "exec", provider, "work", "--", provider, "doctor", "--source", "child", "--json",
    ])
    #expect(forwarded.status == 0 && forwarded.stdout == "--json")
    #expect(forwarded.stderr == "[agents] selected provider=\(provider) profile=work\n")
    #expect(try fixture.cli(exec + ["/bin/sh", "-c", "exit 37"]).status == 37)
    #expect(try fixture.cli(exec + ["/bin/sh", "-c", "kill -TERM $$"]).status == 143)
    #expect(try fixture.cli(["remove", provider, "work"]).status == 64)
    #expect(try fixture.cli(["remove", provider, "work", "--yes"]).status == 0)
    #expect(!FileManager.default.fileExists(atPath: account.path))
    #expect(!FileManager.default.fileExists(atPath: bin.appendingPathComponent(alias).path))
  }

  @Test func unsafeProviderDirectoryProducesOneJSONError() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let directory = fixture.credentials.appendingPathComponent("profiles/claude/work/.claude")
    try #require(chmod(directory.path, 0o770) == 0)
    let result = try fixture.cli(["exec", "claude", "work", "--json", "--", "true"])
    #expect(result.status == 1 && result.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
    #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 1)
  }

  @Test func aliasInventoryAndReconciliation() throws {
    let fixture = try CLIFixture()
    try fixture.provider("agy", script: providerAuthenticationScript(.agy))
    try #require(try fixture.cli(["login", "agy", "work"]).status == 0)
    try #require(try fixture.cli(["login", "agy", "other"]).status == 0)
    let bin = fixture.credentials.appendingPathComponent("bin")
    let files = FileManager.default
    let managed = bin.appendingPathComponent("agy-work")
    let executable = try files.destinationOfSymbolicLink(atPath: managed.path)
    let retired = bin.appendingPathComponent("agy-auto")
    let foreign = bin.appendingPathComponent("codex-auto")
    try files.createSymbolicLink(atPath: retired.path, withDestinationPath: executable)
    try files.createSymbolicLink(atPath: foreign.path, withDestinationPath: "/bin/true")
    try files.removeItem(at: bin.appendingPathComponent("agy-other"))

    func list(_ args: [String]) throws -> [String: Any] {
      let result = try fixture.cli(["alias"] + args + ["--json"])
      #expect(result.status == 0 && result.stderr.isEmpty)
      return try result.json()
    }
    let report = try list([])
    #expect(report["kind"] as? String == "credentialAliases")
    #expect(report["expected"] as? [String] == ["agy-other", "agy-work"])
    #expect(report["installed"] as? [String] == ["agy-work"])
    #expect(report["missing"] as? [String] == ["agy-other"])
    #expect(report["stale"] as? [String] == ["agy-auto"])
    #expect(report["conflicts"] as? [String] == [])
    #expect(try list(["list"])["stale"] as? [String] == ["agy-auto"])
    #expect(try files.destinationOfSymbolicLink(atPath: retired.path) == executable)

    let rejected = try fixture.process(
      retired, ["--json", "private-sentinel"], directory: fixture.project,
      overrides: fixture.providerEnvironment)
    #expect(rejected.status == 64 && rejected.stdout.isEmpty)
    #expect(rejected.stderr.contains("agents credentials cli alias sync"))
    #expect(!rejected.stderr.contains("private-sentinel"))

    try files.removeItem(at: managed)
    try files.createSymbolicLink(atPath: managed.path, withDestinationPath: "/bin/true")
    #expect(try list([])["conflicts"] as? [String] == ["agy-work"])
    #expect(try fixture.cli(["alias", "sync"]).status == 1)
    #expect(try files.destinationOfSymbolicLink(atPath: managed.path) == "/bin/true")
    try files.removeItem(at: managed)

    let sync = try fixture.cli(["alias", "sync", "--json"])
    #expect(sync.status == 0)
    #expect(try sync.json()["aliases"] as? [String] == ["agy-other", "agy-work"])
    #expect(!files.fileExists(atPath: retired.path))
    #expect(try files.destinationOfSymbolicLink(atPath: foreign.path) == "/bin/true")
    #expect(try list([])["installed"] as? [String] == ["agy-other", "agy-work"])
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

  @Test func busyProfileAndLauncherAliases() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: providerAuthenticationScript(.claude))
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let link = fixture.credentials.appendingPathComponent("bin/claude-work")
    let executable = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
    let alias = fixture.source.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: executable)
    let rejected = try fixture.cli(["exec", "claude", "work", "--dry-run", "--", alias.path])
    #expect(rejected.status == 1 && rejected.stdout.isEmpty)

    // The outer child holds the profile lease while the inner command tries to use it.
    let busy = try fixture.cli([
      "exec", "claude", "work", "--", "/bin/sh", "-c",
      #""$1" credentials cli exec claude work --json -- true"#, "test", executable,
    ])
    #expect(busy.status == 1 && busy.stdout.isEmpty)
    #expect(busy.stderr.contains("The profile is in use."))
    #expect(try fixture.cli(["exec", "claude", "work", "--", "true"]).status == 0)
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
    let runtime = try fixture.cli(["alias", "resolve", "claude-" + token, "--json"])
    #expect(runtime.status == 1 && !runtime.stderr.contains(token))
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

  @Test(arguments: ["codex", "claude", "agy"])
  func aliasPropagatesExitAndSignal(provider: String) throws {
    let fixture = try CLIFixture()
    let id = try #require(ProviderID(rawValue: provider))
    try fixture.provider(
      provider,
      script: """
        for arg; do
          case "$arg" in
            exit) exit 37 ;;
            signal) kill -TERM $$ ;;
          esac
        done
        \(providerAuthenticationScript(id))
        """)
    try #require(try fixture.cli(["login", provider, "work"]).status == 0)
    let alias = fixture.credentials.appendingPathComponent("bin/" + provider + "-work")
    for (argument, code) in [("exit", Int32(37)), ("signal", Int32(143))] {
      let result = try fixture.process(
        alias, [argument], directory: fixture.project, overrides: fixture.providerEnvironment)
      #expect(result.status == code)
    }
  }

  @Test func removedOptionsAndMigrationAreRejected() throws {
    let fixture = try CLIFixture()
    for option in ["--sandbox", "--runtime", "--image", "--mount", "--host-tool"] {
      for command in [["credentials", "cli", "exec", "codex", "work"], ["usage", "show"]] {
        let result = try fixture.run(command + [option, "sentinel", "--json"])
        #expect(result.status == 64)
        #expect(!result.stdout.contains("sentinel") && !result.stderr.contains("sentinel"))
      }
    }
    for args in [
      ["migrate"], ["list"], ["cli", "status"], ["app", "list"], ["app", "status"],
      ["cli", "cooldown", "codex", "work", "--for", "1h"],
      ["cli", "clear-cooldown", "codex", "work"], ["cli", "shim", "sync"],
      ["cli", "init", "zsh"], ["cli", "resolve", "codex-work"],
      ["cli", "exec", "codex", "--auto", "--", "true"],
      ["cli", "exec", "codex", "--", "true"],
      ["cli", "exec", "codex", "work", "--print-env", "--", "true"],
    ] {
      #expect(try fixture.run(["credentials"] + args).status == 64)
    }
  }

  @Test func shellInitialization() throws {
    let fixture = try CLIFixture()
    for shell in ["bash", "zsh"] {
      let path = "/bin/" + shell
      guard FileManager.default.isExecutableFile(atPath: path) else { continue }
      let hook = try fixture.cli(["alias", "init", shell])
      try #require(hook.status == 0)
      let script = #"""
        set -eu
        original=$PATH
        unset HOME
        eval "$1"
        eval "$1"
        test "$PATH" = "$AGENTS_CREDENTIALS_DIR/bin:$original"
        PATH=$original
        unset AGENTS_CREDENTIALS_DIR
        eval "$1"
        test "$PATH" = "$original"
        HOME=
        eval "$1"
        test "$PATH" = "$original"
        AGENTS_CREDENTIALS_DIR=/bad:path
        if eval "$1"; then exit 1; fi
        """#
      let result = try fixture.process(
        URL(fileURLWithPath: path), ["-c", script, "test", hook.stdout],
        directory: fixture.project,
        overrides: ["AGENTS_CREDENTIALS_DIR": fixture.root.path + "/a ' b"])
      #expect(result.status == 0 && result.stderr.contains("colon"))
    }
  }
}

extension CredentialExecutableTests {
  @Test func swiftBarKeepsSameNameDomainsSeparate() throws {
    guard FileManager.default.isExecutableFile(atPath: "/usr/bin/jq") else { return }
    let fixture = try CLIFixture()
    let example = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Examples/swiftbar-agents.10s.sh")
    try fixture.provider(
      "agents",
      script: #"""
        case "$*" in
          'credentials status --json')
            echo '{"schemaVersion":1,"kind":"credentialStatus","app":{"supported":true,"profiles":[{"provider":"agy","profile":"work","available":true}]},"cli":{"profiles":[{"provider":"agy","profile":"work","ready":true,"available":true}]}}' ;;
          'usage --cached --json')
            echo '{"schemaVersion":1,"kind":"usage","profiles":[{"domain":"cli","provider":"agy","profile":"work","capabilities":{"officialRefresh":true},"quota":[{"label":"weekly","remainingPercent":40,"freshness":"cached"}]},{"domain":"app","provider":"agy","profile":"work","quota":[{"label":"weekly","remainingPercent":70,"freshness":"fresh"}]}]}' ;;
          *) exit 99 ;;
        esac
        """#)
    let result = try fixture.process(
      example, [], directory: fixture.project,
      overrides: fixture.providerEnvironment)
    #expect(result.status == 0 && result.stderr.isEmpty)
    #expect(result.stdout.contains("70% left · fresh"))
    #expect(result.stdout.contains("40% left · cached"))
    #expect(result.stdout.contains("param1=credentials param2=app param3=use"))
    #expect(
      result.stdout.contains(
        "param1=usage param2=agy param3=--domain param4=cli param5=--profile param6=work param7=--latest"
      ))
  }
}

import AgentsCredentials
import Foundation
import Testing

@testable import CLI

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
  func loginPreviewExecAndShims(provider: String) throws {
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
    let root = fixture.credentials
    let account = root.appendingPathComponent("profiles/\(provider)/work")
    let directory = account.appendingPathComponent(folder)
    try fixture.provider(
      provider,
      script: """
        test "$\(key)" = "\(directory.path)"
        if printenv \(secret) >/dev/null; then exit 6; fi
        if test "$*" = '\(login)'; then
          printf 'private-sentinel' > "$\(key)/auth"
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
    let shim = provider + "-work"
    let bin = root.appendingPathComponent("bin")
    #expect(!FileManager.default.fileExists(atPath: bin.appendingPathComponent(provider).path))
    for args in [
      ["resolve", shim], ["resolve", provider + "-auto"],
      ["exec", provider, "work", "--print-env"],
      ["exec", provider, "--auto", "--dry-run", "--workdir", fixture.source.path],
    ] {
      let preview = try fixture.cli(args + ["--json"])
      try #require(preview.status == 0 && preview.stderr.isEmpty)
      #expect(!preview.stdout.contains("private-sentinel"))
      let plan = try preview.json()
      #expect(plan["kind"] as? String == "credentialLaunch")
      #expect(plan["profile"] as? String == "work")
      #expect(plan["accountDirectory"] as? String == account.path)
      let env = try #require(plan["env"] as? [String: String])
      #expect(env[key] == directory.path)
      #expect(env.count == (provider == "agy" ? 4 : 1))
      #expect((plan["unsetEnv"] as? [String])?.contains(secret) == true)
    }
    for action in ["list", "status"] {
      let report = try fixture.cli([action, provider, "--json"])
      let object = try report.json()
      #expect(object["app"] == nil && object["schemaVersion"] as? Int == 1)
      #expect(!report.stdout.contains("private-sentinel") && !report.stdout.contains("fingerprint"))
      let section = try #require(object["cli"] as? [String: Any])
      let row = try #require((section["profiles"] as? [[String: Any]])?.first)
      #expect(row["available"] as? Bool == true && row["lastUsedAt"] == nil)
      let login = try #require(row["lastLoginAt"] as? String)
      #expect(ISO8601DateFormatter().date(from: login) != nil)
    }
    #expect(try Data(contentsOf: state) == before)
    let payload = "{\"jsonrpc\":\"2.0\",\"id\":1}\r\n"
    for name in [shim, provider + "-auto"] {
      let viaShim = try fixture.process(
        bin.appendingPathComponent(name),
        ["--help", "--version", "--json", payload], directory: fixture.project,
        overrides: fixture.providerEnvironment)
      #expect(viaShim.status == 0 && viaShim.stdout == payload)
      #expect(viaShim.stderr == "[agents] selected provider=\(provider) profile=work\n")
    }
    let exec = ["exec", provider, "work", "--json", "--workdir", fixture.source.path, "--"]
    let live = try fixture.cli(exec + ["./" + provider, "--version", "--", payload])
    #expect(live.status == 0 && live.stdout == payload && live.stderr.isEmpty)
    let forwarded = try fixture.cli(["exec", provider, "work", "--", provider, "--json"])
    #expect(forwarded.status == 0 && forwarded.stdout == "--json")
    #expect(forwarded.stderr == "[agents] selected provider=\(provider) profile=work\n")
    #expect(try fixture.cli(exec + ["/bin/sh", "-c", "exit 37"]).status == 37)
    #expect(try fixture.cli(exec + ["/bin/sh", "-c", "kill -TERM $$"]).status == 143)
    #expect(try fixture.cli(["remove", provider, "work"]).status == 64)
    #expect(try fixture.cli(["remove", provider, "work", "--yes"]).status == 0)
    #expect(!FileManager.default.fileExists(atPath: account.path))
    #expect(!FileManager.default.fileExists(atPath: bin.appendingPathComponent(shim).path))
  }

  @Test func unsafeProviderDirectoryProducesOneJSONError() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: #"echo auth > "$CLAUDE_CONFIG_DIR/auth""#)
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let directory = fixture.credentials.appendingPathComponent("profiles/claude/work/.claude")
    try #require(chmod(directory.path, 0o770) == 0)
    let result = try fixture.cli(["exec", "claude", "work", "--json", "--", "true"])
    #expect(result.status == 1 && result.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(result.stderr.utf8)) as? [String: Any])
    #expect(error["kind"] as? String == "accountError" && error["code"] as? Int == 1)
  }

  @Test func cooldownAndExhaustion() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: #"echo auth > "$CLAUDE_CONFIG_DIR/auth""#)
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let result = try fixture.cli([
      "cooldown", "claude", "work", "--for", "1h5m", "--reason", "quota", "--json",
    ])
    let until = try #require(try result.json()["cooldownUntil"] as? String)
    #expect(ISO8601DateFormatter().date(from: until) != nil)
    let automatic = ["exec", "claude", "--auto", "--json", "--", "true"]
    let exhausted = try fixture.cli(automatic)
    #expect(exhausted.status == 2 && exhausted.stdout.isEmpty)
    let error = try #require(
      JSONSerialization.jsonObject(with: Data(exhausted.stderr.utf8)) as? [String: Any])
    #expect(error["coolingCount"] as? Int == 1 && error["earliestRecovery"] as? String == until)
    #expect(try fixture.cli(["clear-cooldown", "claude", "work"]).status == 0)
    #expect(try fixture.cli(automatic).status == 0)
    #expect(try fixture.cli(["shim", "sync", "--json"]).status == 0)
  }

  @Test func busyProfileAndLauncherAliases() throws {
    let fixture = try CLIFixture()
    try fixture.provider("claude", script: #"echo auth > "$CLAUDE_CONFIG_DIR/auth""#)
    try #require(try fixture.cli(["login", "claude", "work"]).status == 0)
    let link = fixture.credentials.appendingPathComponent("bin/claude-work")
    let executable = try FileManager.default.destinationOfSymbolicLink(atPath: link.path)
    let alias = fixture.source.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(atPath: alias.path, withDestinationPath: executable)
    let rejected = try fixture.cli(["exec", "claude", "work", "--dry-run", "--", alias.path])
    #expect(rejected.status == 1 && rejected.stdout.isEmpty)

    // The outer child holds the only lease while the inner command selects a profile.
    let busy = try fixture.cli([
      "exec", "claude", "work", "--", "/bin/sh", "-c",
      #""$1" credentials cli exec claude --auto --json -- true"#, "test", executable,
    ])
    #expect(busy.status == 2 && busy.stdout.isEmpty)
    #expect(busy.stderr.contains(#""busyCount" : 1"#))
    #expect(try fixture.cli(["exec", "claude", "--auto", "--", "true"]).status == 0)
  }

  @Test func rejectedArgumentsAreNeverEchoed() throws {
    let fixture = try CLIFixture()
    let token = "private-sentinel"
    for args in [
      ["--", "credentials", "app", "save", "agy", "work", "--hint", token],
      ["--", "usage", "ingest", "agy", token],
      ["credentials", token], ["help", "credentials", "cli", token],
      ["credentials", "status", token], ["credentials", "cli", "list", "--" + token],
      ["credentials", "app", "save", "agy", "bad/name", "--hint", token],
      ["credentials", "app", "remove", "agy", token],
      ["credentials", "cli", "exec", "codex", token, "--auto"],
      ["credentials", "cli", "exec", "codex", token],
      ["credentials", "cli", "shim", "sync", token],
      ["credentials", "cli", "cooldown", "codex", "one", "--for", token],
      ["credentials", "cli", "resolve", token], ["usage", token, "--help"],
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
            object["schemaVersion"] as? Int == 1 && object["kind"] as? String == "accountError")
        }
      }
    }
    let runtime = try fixture.cli(["resolve", "claude-" + token, "--json"])
    #expect(runtime.status == 1 && !runtime.stderr.contains(token))
    #expect(!FileManager.default.fileExists(atPath: fixture.credentials.path))
  }

  @Test func earlyCommandPathErrorsRedactArguments() throws {
    let fixture = try CLIFixture()
    let secret = "secret-argument-sentinel"
    for path in [
      ["credentials", secret], ["credentials", "cli", secret],
      ["credentials", "app", secret], ["usage", secret],
      ["credentials", "cli", "shim", secret],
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
  func shimPropagatesExitAndSignal(provider: String) throws {
    let fixture = try CLIFixture()
    let login: String
    let directory: String
    switch provider {
    case "codex":
      login = #"-c cli_auth_credentials_store="file" login"#
      directory = "CODEX_HOME"
    case "claude":
      login = ""
      directory = "CLAUDE_CONFIG_DIR"
    default:
      login = "acp --login"
      directory = "GEMINI_HOME"
    }
    try fixture.provider(
      provider,
      script: """
        if test "$*" = '\(login)'; then echo auth > "$\(directory)/auth"; exit 0; fi
        for arg; do
          case "$arg" in
            exit) exit 37 ;;
            signal) kill -TERM $$ ;;
          esac
        done
        """)
    try #require(try fixture.cli(["login", provider, "work"]).status == 0)
    for name in [provider + "-work", provider + "-auto"] {
      let shim = fixture.credentials.appendingPathComponent("bin/" + name)
      for (argument, code) in [("exit", Int32(37)), ("signal", Int32(143))] {
        let result = try fixture.process(
          shim, [argument], directory: fixture.project, overrides: fixture.providerEnvironment)
        #expect(result.status == code)
      }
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
    #expect(try fixture.run(["credentials", "migrate"]).status == 64)
  }

  @Test func shellInitialization() throws {
    let fixture = try CLIFixture()
    for shell in ["bash", "zsh"] {
      let path = "/bin/" + shell
      guard FileManager.default.isExecutableFile(atPath: path) else { continue }
      let hook = try fixture.cli(["init", shell])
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
    #expect(result.stdout.contains("param1=usage param2=refresh"))
  }
}

import AgentsCredentials
import ArgumentParser
import Foundation
import Synchronization
import Testing

@testable import CLI

private final class FakeAppAccounts: AppAccountBackend {
  let calls = Mutex<[String]>([])

  func save(_ provider: ProviderID, profile: String, force: Bool, hint: String?) throws {
    #expect(provider == .agy && profile == "work" && force && hint == "private-sentinel")
    calls.withLock { $0.append("save") }
  }

  func change(_ provider: ProviderID, _ change: AppChange, reload: Bool) throws {
    #expect(provider == .agy && reload)
    switch change {
    case .use(let name):
      #expect(name == "work")
      calls.withLock { $0.append("use") }
    case .restore: calls.withLock { $0.append("restore") }
    case .rollback: calls.withLock { $0.append("rollback") }
    }
  }

  func remove(_ provider: ProviderID, profile: String) throws {
    #expect(provider == .agy && profile == "work")
    calls.withLock { $0.append("remove") }
  }

  func overview(_ provider: ProviderID?) throws -> CredentialReport.AppSection {
    #expect(provider == .agy)
    return .init(
      supported: true,
      profiles: [
        .init(
          provider: "agy", profile: "work", savedAt: "2026-01-01T00:00:00Z",
          displayHint: "p***", active: true, available: true)
      ], providers: [])
  }

  func doctor(provider: ProviderID?) -> [DoctorCheck] {
    #expect(provider == .agy)
    return []
  }
}

struct AppAccountTests {
  @Test func appDispatchAndIndependentRemoval() throws {
    let fixture = try CLIFixture()
    try fixture.provider("agy", script: providerAuthenticationScript(.agy))
    try #require(try fixture.cli(["login", "agy", "work"]).status == 0)
    let state = fixture.credentials.appendingPathComponent("state.json")
    let before = try Data(contentsOf: state)
    let app = FakeAppAccounts()
    let operations = try CredentialOperations(
      paths: CredentialPaths(root: fixture.credentials, environment: fixture.environment))
    let backend: @Sendable () throws -> any AppAccountBackend = { app }
    let cli: @Sendable () throws -> CredentialOperations = { operations }
    try AppAccounts.$backend.withValue(backend) {
      try CLIAccounts.$operations.withValue(cli) {
        var unconfirmed = try Agents.parseAsRoot(["credentials", "app", "remove", "agy", "work"])
        #expect(throws: AccountFailure.self) { try unconfirmed.run() }
        #expect(app.calls.withLock { $0.isEmpty })
        #expect(try Data(contentsOf: state) == before)
        for args in [
          ["save", "agy", "work", "--force", "--hint", "private-sentinel"],
          ["use", "agy", "work", "--reload"], ["rollback", "agy", "--reload"],
          ["restore", "agy", "--reload"],
          ["remove", "agy", "work", "--yes"],
        ] {
          var command = try Agents.parseAsRoot(["credentials", "app"] + args)
          try command.run()
        }
        #expect(app.calls.withLock { $0 } == ["save", "use", "rollback", "restore", "remove"])
        #expect(try Data(contentsOf: state) == before)
      }
    }
    #expect(try fixture.cli(["remove", "agy", "work", "--yes"]).status == 0)
    #expect(app.calls.withLock { $0.count } == 5)
    let help = try fixture.success(["credentials", "app", "--help"])
    #expect(
      help.stdout.split(whereSeparator: \.isWhitespace).joined(separator: " ").contains(
        "Switching the active macOS login also affects the default bare CLI."))
  }

  @Test func groupedReportsAndReadOnlyDoctor() throws {
    let fixture = try CLIFixture()
    let app = FakeAppAccounts()
    let operations = try CredentialOperations(
      paths: CredentialPaths(root: fixture.credentials, environment: fixture.environment))
    let backend: @Sendable () throws -> any AppAccountBackend = { app }
    let cli: @Sendable () throws -> CredentialOperations = { operations }
    try AppAccounts.$backend.withValue(backend) {
      try CLIAccounts.$operations.withValue(cli) {
        var doctor = try Agents.parseAsRoot(["credentials", "doctor", "agy"])
        #expect(throws: ExitCode.failure) { try doctor.run() }
        #expect(!FileManager.default.fileExists(atPath: fixture.credentials.path))
        try fixture.provider("agy", script: providerAuthenticationScript(.agy))
        try #require(try fixture.cli(["login", "agy", "work"]).status == 0)
        let state = fixture.credentials.appendingPathComponent("state.json")
        let before = try Data(contentsOf: state)
        for domain in [nil, "cli", "app"] as [String?] {
          let arguments =
            ["credentials", "status", "agy"] + (domain.map { ["--domain", $0] } ?? [])
          let command = try #require(
            try Agents.parseAsRoot(arguments) as? CredentialsCommand.Status)
          let report = try command.report()
          #expect(report.app?.profiles.map(\.profile) == (domain == "cli" ? nil : ["work"]))
          #expect(report.cli?.profiles.map(\.profile) == (domain == "app" ? nil : ["work"]))
        }
        try doctor.run()
        let checks = CredentialDoctorReport(app: [], cli: operations.doctor(provider: .agy))
        #expect(checks.ok && checks.cli.checks.allSatisfy { $0.status == "ok" })
        let json = String(decoding: try JSONEncoder().encode(checks), as: UTF8.self)
        #expect(!json.contains("private-sentinel"))
        #expect(try Data(contentsOf: state) == before && app.calls.withLock { $0.isEmpty })
      }
    }
  }

  @Test func typedAppFailures() {
    for error in [
      AppCredentialError.appliedRelaunchFailed, .rolledBack, .conflict, .recoveryRequired,
    ] {
      let failure = AccountFailure(error)
      #expect(failure.code == 1 && failure.status == error.status)
    }
    #expect(AccountFailure(AppCredentialError.unsupported).status == "unsupported")
  }

  #if os(Linux)
    @Test func unsupportedAppAndPortableOverview() throws {
      let fixture = try CLIFixture()
      let failure = try fixture.run(["credentials", "status", "--domain", "app", "--json"])
      #expect(failure.status == 1 && failure.stderr.contains("unsupported"))
      let status = try fixture.success(["credentials", "status", "--json"]).json()
      #expect((status["app"] as? [String: Any])?["supported"] as? Bool == false)
      let doctor = try fixture.run(["credentials", "doctor", "--json"])
      #expect(doctor.status == 1 && doctor.stderr.isEmpty)
      #expect(try doctor.json()["ok"] as? Bool == false)
      #expect(
        try fixture.success(["usage", "--cached", "--json"]).json()["kind"] as? String == "usage")
      #expect(!FileManager.default.fileExists(atPath: fixture.credentials.path))
    }
  #endif
}

import AgentsCredentials
import Foundation

struct CredentialReport: Encodable {
  let schemaVersion = 1
  let kind = "credentialStatus"
  let app: AppSection?
  let cli: CLISection?

  struct CLISection: Encodable {
    let profiles: [CLIProfile]
  }

  struct CLIProfile: Encodable {
    let provider: String
    let profile: String
    let aliasCommand: String?
    let ready: Bool
    let activeLease: Bool
    let activeSessionCount: Int
    let leaseMode: String
    let available: Bool
    let lastLoginAt: String?
    let lastUsedAt: String?

    init(_ row: ProfileSnapshot) {
      provider = row.provider.rawValue
      profile = row.profile
      aliasCommand = row.aliasCommand
      ready = row.ready
      activeLease = row.activeLease
      activeSessionCount = row.activeSessionCount
      leaseMode = row.leaseMode.rawValue
      available = row.ready && row.leaseMode != .exclusive
      lastLoginAt = row.lastLoginAt?.ISO8601Format()
      lastUsedAt = row.lastUsedAt?.ISO8601Format()
    }
  }

  struct AppSection: Encodable {
    let supported: Bool
    let profiles: [AppProfile]
    let providers: [AppProvider]
  }

  struct AppProfile: Encodable {
    let provider: String
    let profile: String
    let savedAt: String
    let displayHint: String?
    let active: Bool
    let available: Bool
  }

  struct AppProvider: Encodable {
    let provider: String
    let cli: String
    let desktop: String
    let backend: String?
    let active: String?
    let lastApplied: String?
    let pending: Bool
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    if let app {
      print(app.supported ? "app" : "app (requires macOS)")
      for provider in app.providers {
        let pending = provider.pending ? "  rollback required" : ""
        print(
          "  \(provider.provider)  bare CLI \(provider.cli)  desktop \(provider.desktop)\(pending)")
      }
      for row in app.profiles {
        let state = row.active ? "active" : row.available ? "saved" : "unavailable"
        let hint = row.displayHint.map { "  " + Terminal.line($0) } ?? ""
        print("  \(row.provider)  \(row.profile)  \(state)\(hint)")
      }
      if app.supported && app.profiles.isEmpty { print("  No saved logins.") }
    }
    if let cli {
      print("cli")
      for row in cli.profiles {
        let state: String
        if !row.ready {
          state = "unavailable"
        } else if row.leaseMode == "exclusive" {
          state = "locked (mutating)"
        } else if row.activeSessionCount > 0 {
          state = "active (\(row.activeSessionCount))"
        } else {
          state = "available"
        }
        print("  \(row.provider)  \(row.profile)  \(state)")
      }
      if cli.profiles.isEmpty { print("  No registered profiles.") }
    }
  }
}

struct CredentialDoctorReport: Encodable {
  let schemaVersion = 1
  let kind = "credentialDoctor"
  let ok: Bool
  let app: Section
  let cli: Section

  struct Section: Encodable {
    let supported: Bool
    let checks: [Check]
  }

  struct Check: Encodable {
    let item: String
    let status: String
    let message: String

    init(_ check: DoctorCheck) {
      item = check.item
      status =
        switch check.outcome {
        case .pass: "ok"
        case .warning: "warning"
        case .fail: "error"
        }
      message = check.message
    }
  }

  init(app: [DoctorCheck]?, cli: [DoctorCheck]) {
    self.app = Section(supported: app != nil, checks: (app ?? []).map(Check.init))
    self.cli = Section(supported: true, checks: cli.map(Check.init))
    ok = !((app ?? []) + cli).contains { $0.outcome == .fail }
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    for (name, section) in [("app", app), ("cli", cli)] {
      print(section.supported ? name : "\(name) (requires macOS)")
      for check in section.checks {
        print("  \(check.status)  \(Terminal.line(check.item))  \(Terminal.line(check.message))")
      }
    }
  }
}

struct AccountAction: Encodable {
  let schemaVersion = 1
  let kind: String
  let action: String
  let outcome = "success"
  let domain: String?
  let provider: String?
  let profile: String?
  var aliases: [String]?

  init(
    _ action: String, domain: CredentialDomain?, provider: ProviderID? = nil,
    profile: String? = nil, kind: String = "credentialAction"
  ) {
    self.kind = kind
    self.action = action
    self.domain = domain?.rawValue
    self.provider = provider?.rawValue
    self.profile = profile
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    print(
      [domain, action, provider, profile, aliases?.joined(separator: " "), outcome]
        .compactMap { $0 }.joined(separator: "  "))
  }
}

struct CredentialLaunchReport: Encodable {
  let schemaVersion = 1
  let kind = "credentialLaunch"
  let provider: String
  let profile: String
  let alias: String?
  let executablePath: String
  let accountDirectory: String
  let workdir: String
  let env: [String: String]
  let unsetEnv: [String]

  init(_ plan: ExecEnvironmentPlan, alias: String?) {
    provider = plan.provider.rawValue
    profile = plan.profile
    self.alias = alias
    executablePath = plan.executablePath
    accountDirectory = plan.accountDirectory
    workdir = plan.workdir
    env = plan.env
    unsetEnv = plan.unsetEnv
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    print("\(provider)  \(profile)  \(Terminal.line(executablePath))")
    print("workdir  \(Terminal.line(workdir))")
    for (key, value) in env.sorted(by: { $0.key < $1.key }) {
      print("\(key)=\(Terminal.line(value))")
    }
    print("unset  \(unsetEnv.joined(separator: " "))")
  }
}

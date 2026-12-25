import AgentsCredentials
import AgentsUsage
import Foundation

struct AccountFailure: Encodable, Error {
  let schemaVersion = 1
  let kind = "accountError"
  let code: Int32
  let message: String
  let status: String?

  static let invalidArguments = AccountFailure(
    "Invalid command or arguments. Check the provider, profile and options.", code: 64)

  init(_ message: String, code: Int32 = 1, status: String? = nil) {
    self.message = message
    self.code = code
    self.status = status
  }

  init(_ error: Error) {
    // Only fixed diagnostics may cross this boundary. Planner and parser errors can contain argv.
    switch error {
    case let failure as AccountFailure: self = failure
    case let issue as AppCredentialError:
      self.init(issue.rawValue, status: issue == .unsupported ? "unsupported" : issue.status)
    case let issue as UsageError:
      if issue == .ambiguousProfile {
        self.init(
          "This profile exists in both domains. Specify --domain cli or --domain app.", code: 64)
      } else {
        self.init(issue.rawValue)
      }
    case let issue as CredentialError:
      switch issue {
      case .invalidProfileName:
        self.init(issue.localizedDescription, code: 64)
      case .profileBusy: self.init("The profile is in use.")
      case .registrationChanged:
        self.init("The profile registration changed. Refresh the list and retry.")
      case .unknownProfile: self.init("The profile is not registered.")
      case .invalidCommand: self.init("Check the executable and working directory.", code: 64)
      case .filesystem: self.init("Could not access credential files or start the command.")
      case .invalidMetadata, .unsupportedSchema:
        self.init("Invalid or unsupported credential metadata.")
      case .nativeFailed: self.init("The provider command failed.")
      case .nativeExecutableUnavailable, .loginProducedNoAuthFiles, .shimConflict,
        .unsafeFilesystemItem, .overlappingRoots, .authenticationStoreUnavailable,
        .runtimeDomainConflict, .credentialRevisionConflict:
        self.init(issue.localizedDescription)
      case .invalidDuration, .invalidCooldownReason:
        self.init("Account operation failed.")
      }
    default: self.init("Account operation failed.")
    }
  }

  func report(json: Bool, remedy: String? = nil) -> Int32 {
    if json {
      try? Terminal.json(self, to: .standardError)
    } else {
      let defaultRemedy =
        code == 64
        ? "Run 'agents credentials --help' or 'agents usage --help'."
        : "Check 'agents credentials status' before retrying."
      Terminal.error(message, remedy: remedy ?? defaultRemedy)
    }
    return code
  }
}

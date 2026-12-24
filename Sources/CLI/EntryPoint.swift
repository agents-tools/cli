import AgentsCore
import AgentsCredentials
import ArgumentParser
import Foundation

#if canImport(Darwin)
  import Darwin
  import MachO
#else
  import Glibc
#endif

enum BuildInfo {
  static let version = "0.3.9"
}

struct Agents: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "agents",
    abstract: "Manage agent components from declared sources.",
    discussion: """
      Examples:
        agents skill add github.com/owner/skills pdf-forms
        agents skill list
        agents instruction add <source> canonical-artifacts
        agents instruction render chatgpt <prompt> | pbcopy
        agents install
        agents update               Preview what re-resolving would change
        agents update --apply       Write the updates and the new lock
      """,
    groupedSubcommands: [
      CommandGroup(
        name: "Workspace",
        subcommands: [
          Install.self, Update.self, Watch.self, Explain.self, Doctor.self, AuditCommand.self,
          Manifest.self, LifecycleCommand.self,
        ]),
      CommandGroup(
        name: "Components",
        subcommands: [
          Skills.self, InstructionsCommand.self, MCPCommand.self, PluginsCommand.self,
          ComponentsCommand.self,
        ]),
      CommandGroup(name: "Packages", subcommands: [PackageCommand.self]),
      CommandGroup(
        name: "Maintenance & Policy", subcommands: [CacheCommand.self, PolicyCommand.self]),
      CommandGroup(
        name: "Provider Accounts", subcommands: [CredentialsCommand.self, UsageCommand.self]),
    ]
  )

  @Flag(help: "Show the version.") var version = false

  func run() throws {
    if version { throw CleanExit.message("agents \(BuildInfo.version)") }
    throw CleanExit.helpRequest(self)
  }
}

struct Skills: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "skill",
    abstract: "Add, inspect, restore, and maintain skills.",
    subcommands: [Add.self, ListSkills.self, Remove.self, UpdateSkills.self, Initialize.self]
  )
}

@main
enum EntryPoint {
  static func main() async {
    ProcessLimits.raiseOpenFileLimit()
    let arguments = Array(CommandLine.arguments.dropFirst())
    let invocationName = CommandLine.arguments[0]
    if ShimManager.isRetiredAutoInvocationName(invocationName) {
      Terminal.error(
        "Automatic <provider>-auto aliases have been removed.",
        remedy: "Run 'agents credentials cli alias sync' and use an explicit profile alias.")
      exit(64)
    }
    if let alias = ShimManager.parseInvocationName(invocationName) {
      do {
        try CredentialLaunch.run(
          provider: alias.provider, profile: alias.profile,
          command: [alias.provider.rawValue] + arguments)
      } catch let code as ExitCode {
        exit(code.rawValue)
      } catch {
        exit(AccountFailure(error).report(json: false))
      }
      return
    }

    let options = arguments.prefix { $0 != "--" }
    let path = arguments.drop { $0.hasPrefix("-") || $0 == "help" }
    let commandOptions = path.prefix { $0 != "--" }
    let accountCommand = path.first == "credentials" || path.first == "usage"
    let hasSourceOptions = arguments.contains { option in
      let name = option.prefix { $0 != "=" }
      return name == "--source" || name == "--host"
    }
    let diagnosticJSON = options.contains("--json") || commandOptions.contains("--json")
    let sourceRemedy = "Run 'agents doctor --help' for source credential diagnostics."
    var command: any ParsableCommand
    do {
      try validateCommandPath(arguments)
      if options.contains("--version"), options.contains(where: { !$0.hasPrefix("-") }) {
        throw ValidationError("--version is only available on 'agents'")
      }
      command = try Agents.parseAsRoot(arguments)
    } catch {
      let code = Agents.exitCode(for: error)
      if code == .success {
        print(Agents.fullMessage(for: error))
        return
      }
      // On a parse failure, a command-like token can be the value of a misplaced option.
      let sourceDiagnostic = !accountCommand && hasSourceOptions && arguments.contains("doctor")
      if sourceDiagnostic {
        let failure = AccountFailure("Invalid source credential arguments.", code: 64)
        exit(failure.report(json: diagnosticJSON, remedy: sourceRemedy))
      }
      if arguments.contains("credentials") || arguments.contains("usage") {
        exit(AccountFailure.invalidArguments.report(json: diagnosticJSON))
      }
      Terminal.error(
        Agents.message(for: error), remedy: "Run 'agents --help' for usage.")
      exit(64)
    }
    do {
      if var asynchronous = command as? any AsyncParsableCommand {
        try await asynchronous.run()
      } else {
        try command.run()
      }
    } catch {
      // Help requests from a command group are successful parser exits.
      if Agents.exitCode(for: error) == .success {
        print(Agents.fullMessage(for: error))
        return
      }
      if let code = error as? ExitCode {
        exit(code.rawValue)
      }
      if let doctor = command as? Doctor, doctor.source != nil || doctor.host != nil {
        let failure = AccountFailure("Could not inspect source credentials.")
        exit(failure.report(json: doctor.json, remedy: sourceRemedy))
      }
      if accountCommand {
        exit(AccountFailure(error).report(json: diagnosticJSON))
      }
      Terminal.error(
        Terminal.failureMessage(error), remedy: Terminal.failureRemedy(error, command: command))
      exit(1)
    }
  }

  static func executablePath() throws -> String {
    #if os(macOS)
      var count: UInt32 = 0
      _ = _NSGetExecutablePath(nil, &count)
      var bytes = [CChar](repeating: 0, count: Int(count))
      guard _NSGetExecutablePath(&bytes, &count) == 0 else {
        throw CredentialError.nativeExecutableUnavailable
      }
      let path = bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
    #else
      let path = try FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")
    #endif
    return URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
  }

  private static func validateCommandPath(_ arguments: [String]) throws {
    var parent: any ParsableCommand.Type = Agents.self
    var isHelp = false
    var tokens = arguments.makeIterator()
    while let name = tokens.next() {
      if name == "--" { return }
      if name != "-", name.hasPrefix("-") {
        if name == "--help" || name == "-h" { continue }
        let key = String(name.prefix { $0 != "=" })
        if let argument = try option(key, command: parent) {
          if argument.parsingStrategy == "upToNextOption" { return }
          if key == name, tokens.next() == "--" { return }
        }
        continue
      }
      if name == "help", !isHelp, !parent.configuration.subcommands.isEmpty {
        isHelp = true
        continue
      }
      guard
        let child = parent.configuration.subcommands.first(where: {
          $0.configuration.commandName == name
        })
      else {
        if !isHelp {
          let positionalCommand =
            parent.configuration.subcommands.isEmpty
            ? parent : parent.configuration.defaultSubcommand
          if let positionalCommand,
            let positional = try helpDefinition(positionalCommand).arguments.first(where: {
              $0.kind == "positional"
            }),
            positional.allValues?.contains(name) ?? true
          {
            return
          }
        }
        throw ValidationError("Unknown command '\(name)'")
      }
      parent = child
    }
  }

  // `_dumpHelp()` is outside ArgumentParser's stability guarantee: revalidate the
  // unknown-command tests in ExecutableTests on every parser upgrade, including patches.
  private static func option(_ name: String, command: any ParsableCommand.Type) throws
    -> CommandHelp.Argument?
  {
    if let argument = try helpDefinition(command).arguments.first(where: { argument in
      argument.kind == "option"
        && argument.names?.contains {
          ($0.kind == "long" ? "--" : "-") + $0.name == name
        } == true
    }) {
      return argument
    }
    if let defaultCommand = command.configuration.defaultSubcommand {
      return try option(name, command: defaultCommand)
    }
    return nil
  }

  private static func helpDefinition(_ command: any ParsableCommand.Type) throws
    -> CommandHelp.Definition
  {
    try JSONDecoder().decode(CommandHelp.self, from: Data(command._dumpHelp().utf8)).command
  }
}

private struct CommandHelp: Decodable {
  let command: Definition

  struct Definition: Decodable {
    let arguments: [Argument]
  }

  struct Argument: Decodable {
    let kind: String
    let names: [Name]?
    let allValues: [String]?
    let parsingStrategy: String?
  }

  struct Name: Decodable {
    let kind: String
    let name: String
  }
}

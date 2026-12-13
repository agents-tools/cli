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
  static let version = "0.3.7"
}

struct Agents: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "agents",
    abstract: "Manage agent components from declared sources.",
    discussion: """
      Examples:
        agents skills add github.com/owner/skills pdf-forms
        agents skills list
        agents instructions add <source> canonical-artifacts
        agents instructions render chatgpt <prompt> | pbcopy
        agents install
        agents update               Preview what re-resolving would change
        agents update --apply       Write the updates and the new lock
      """,
    subcommands: [
      Skills.self, InstructionsCommand.self, Watch.self, Manifest.self, Install.self, Update.self,
      Doctor.self, ComponentsCommand.self, ImportCommand.self, MCPCommand.self, BundleCommand.self,
      MarketplaceCommand.self, AuthCommand.self, CacheCommand.self, PolicyCommand.self,
      CredentialsCommand.self, UsageCommand.self,
      AuditCommand.self, ExportPatchCommand.self, LifecycleCommand.self, PluginsCommand.self,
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
    commandName: "skills",
    abstract: "Add, inspect, restore, and maintain skills.",
    subcommands: [Add.self, ListSkills.self, Remove.self, UpdateSkills.self, Initialize.self]
  )
}

@main
enum EntryPoint {
  static func main() async {
    ProcessLimits.raiseOpenFileLimit()
    let arguments = Array(CommandLine.arguments.dropFirst())
    if let shim = ShimManager.parseInvocationName(CommandLine.arguments[0]) {
      do {
        try CredentialLaunch.run(
          provider: shim.provider, requested: shim.request,
          command: [shim.provider.rawValue] + arguments)
      } catch let code as ExitCode {
        exit(code.rawValue)
      } catch {
        exit(AccountFailure(error).report(json: false))
      }
      return
    }

    let options = arguments.prefix { $0 != "--" }
    // A misplaced root terminator can leave sensitive arguments in a parser diagnostic.
    // Only a terminator after the group starts the child's argument list.
    let path = arguments.drop { $0.hasPrefix("-") || $0 == "help" }
    let sensitive = path.first == "credentials" || path.first == "usage"
    let accountJSON = options.contains("--json") || path.prefix { $0 != "--" }.contains("--json")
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
      if sensitive {
        exit(AccountFailure.invalidArguments.report(json: accountJSON))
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
      if sensitive {
        exit(AccountFailure(error).report(json: accountJSON))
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
        if !name.contains("="), try takesValue(name, command: parent) {
          if tokens.next() == "--" { return }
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
        if !isHelp && parent.configuration.subcommands.isEmpty { return }
        throw ValidationError("Unknown command '\(name)'")
      }
      parent = child
    }
  }

  // `_dumpHelp()` is outside ArgumentParser's stability guarantee: revalidate the
  // unknown-command tests in ExecutableTests on every parser upgrade, including patches.
  private static func takesValue(_ name: String, command: any ParsableCommand.Type) throws -> Bool {
    let help = try JSONDecoder().decode(CommandHelp.self, from: Data(command._dumpHelp().utf8))
    if help.command.arguments.contains(where: { argument in
      argument.kind == "option"
        && argument.names?.contains {
          ($0.kind == "long" ? "--" : "-") + $0.name == name
        } == true
    }) {
      return true
    }
    if let defaultCommand = command.configuration.defaultSubcommand {
      return try takesValue(name, command: defaultCommand)
    }
    return false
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
  }

  struct Name: Decodable {
    let kind: String
    let name: String
  }
}

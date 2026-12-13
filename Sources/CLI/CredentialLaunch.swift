import AgentsCredentials
import ArgumentParser
import Foundation

enum CredentialLaunch {
  static func run(
    provider: ProviderID, requested: ProfileRequest, command: [String],
    workdir: String? = nil, preview: Bool = false, shim: String? = nil, json: Bool = false
  ) throws {
    do {
      if let plan = try CLIAccounts.operations().exec(
        provider: provider, requested: requested, workdir: workdir, printEnvOnly: preview,
        command: command,
        stderrWriter: { notice in
          if !json { FileHandle.standardError.write(Data(notice.utf8)) }
        })
      {
        try CredentialLaunchReport(plan, requested: requested, shim: shim).render(json: json)
      }
    } catch CredentialError.nativeFailed(let status) {
      throw ExitCode(status)
    }
  }
}

extension CLIAccounts {
  struct Exec: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "exec", abstract: "Run a command with one profile or preview its environment.")
    @Argument var provider: ProviderArgument
    @Argument(help: "Registered profile. Omit only with --auto.") var profile: String?
    @Flag(help: "Select the least recently used available profile.") var auto = false
    @Option(help: "Child working directory.") var workdir: String?
    @Flag(name: [.long, .customLong("dry-run")], help: "Preview the launch without running it.")
    var printEnv = false
    @Flag(help: "Use JSON for previews and errors. Live child output passes through unchanged.")
    var json = false
    @Argument(parsing: .postTerminator, help: "Command and arguments after --.")
    var command: [String] = []

    func run() throws {
      guard auto != (profile != nil) else {
        throw AccountFailure("Specify one profile or --auto.", code: 64)
      }
      if let profile, !ProviderID.isValidProfileName(profile) {
        throw CredentialError.invalidProfileName
      }
      guard !command.isEmpty || printEnv else {
        throw AccountFailure("Supply a command after --.", code: 64)
      }
      try CredentialLaunch.run(
        provider: provider.id, requested: profile.map(ProfileRequest.profile) ?? .auto,
        command: command.isEmpty ? [provider.id.rawValue] : command,
        workdir: workdir, preview: printEnv, json: json)
    }
  }

  struct Shim: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "shim", abstract: "Manage provider shims.", subcommands: [Sync.self])

    struct Sync: ParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "sync", abstract: "Reconcile suffixed shims with registered profiles.")
      @OptionGroup var output: AccountOutput

      func run() throws {
        var report = AccountAction("shim sync", domain: .cli)
        report.shims = try operations().syncShims(executablePath: EntryPoint.executablePath())
        try report.render(json: output.json)
      }
    }
  }

  struct Resolve: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "resolve", abstract: "Preview a suffixed shim's launch plan.")
    @Argument var shim: String
    @OptionGroup var output: AccountOutput

    func run() throws {
      guard !shim.contains("/"), let invocation = ShimManager.parseInvocationName(shim) else {
        throw AccountFailure.invalidArguments
      }
      try CredentialLaunch.run(
        provider: invocation.provider, requested: invocation.request,
        command: [invocation.provider.rawValue], preview: true, shim: shim, json: output.json)
    }
  }

  struct InitShell: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "init", abstract: "Print shell initialization code for the shim directory.")
    enum Shell: String, ExpressibleByArgument {
      case bash, zsh
    }
    @Argument var shell: Shell

    func run() {
      print(
        #"""
        if [ -n "${AGENTS_CREDENTIALS_DIR-}" ] || [ -n "${HOME-}" ]; then
          case "${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin" in
            *:*) printf '%s\n' 'agents: the shim directory cannot contain a colon.' >&2; false ;;
            /*)
              case ":${PATH-}:" in
                *:"${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin":*) ;;
                *) export PATH="${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin${PATH:+:$PATH}" ;;
              esac ;;
            *) printf '%s\n' 'agents: the shim directory must be absolute.' >&2; false ;;
          esac
        fi
        """#)
    }
  }
}

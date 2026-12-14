import AgentsCredentials
import ArgumentParser
import Foundation

enum CredentialLaunch {
  static func run(
    provider: ProviderID, profile: String, command: [String],
    workdir: String? = nil, dryRun: Bool = false, alias: String? = nil, json: Bool = false
  ) throws {
    do {
      if let plan = try CLIAccounts.operations().exec(
        provider: provider, profile: profile, workdir: workdir, printEnvOnly: dryRun,
        command: command,
        stderrWriter: { notice in
          if !json { FileHandle.standardError.write(Data(notice.utf8)) }
        })
      {
        try CredentialLaunchReport(plan, alias: alias).render(json: json)
      }
    } catch CredentialError.nativeFailed(let status) {
      throw ExitCode(status)
    }
  }
}

extension CLIAccounts {
  struct Exec: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "exec", abstract: "Run a command with an explicit CLI profile.")
    @OptionGroup var target: ProfileArguments
    @Option(help: "Child working directory.") var workdir: String?
    @Flag(help: "Preview the launch without running it.") var dryRun = false
    @Flag(help: "Use JSON for previews and errors. Live child output passes through unchanged.")
    var json = false
    @Argument(parsing: .postTerminator, help: "Command and arguments after --.")
    var command: [String] = []

    func run() throws {
      guard !command.isEmpty else {
        throw AccountFailure("Supply a command after --.", code: 64)
      }
      try CredentialLaunch.run(
        provider: target.provider.id, profile: target.profile, command: command,
        workdir: workdir, dryRun: dryRun, json: json)
    }
  }
}

extension CLIAccounts.Alias {
  struct Resolve: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "resolve", abstract: "Preview a profile alias's launch plan.")
    @Argument var alias: String
    @OptionGroup var output: AccountOutput

    func run() throws {
      guard !alias.contains("/"), let invocation = ShimManager.parseInvocationName(alias) else {
        throw AccountFailure.invalidArguments
      }
      try CredentialLaunch.run(
        provider: invocation.provider, profile: invocation.profile,
        command: [invocation.provider.rawValue], dryRun: true, alias: alias, json: output.json)
    }
  }

  struct InitShell: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "init", abstract: "Print shell initialization code for the alias directory.")
    enum Shell: String, ExpressibleByArgument {
      case bash, zsh
    }
    @Argument var shell: Shell

    func run() {
      print(
        #"""
        if [ -n "${AGENTS_CREDENTIALS_DIR-}" ] || [ -n "${HOME-}" ]; then
          case "${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin" in
            *:*) printf '%s\n' 'agents: the alias directory cannot contain a colon.' >&2; false ;;
            /*)
              case ":${PATH-}:" in
                *:"${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin":*) ;;
                *) export PATH="${AGENTS_CREDENTIALS_DIR:-$HOME/.agents/credentials/cli}/bin${PATH:+:$PATH}" ;;
              esac ;;
            *) printf '%s\n' 'agents: the alias directory must be absolute.' >&2; false ;;
          esac
        fi
        """#)
    }
  }
}

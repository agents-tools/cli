import AgentsCredentials
import ArgumentParser
import Foundation

#if canImport(Darwin)
  import Darwin
#else
  import Glibc
#endif

extension CLIAccounts {
  struct Alias: ParsableCommand {
    static let configuration = CommandConfiguration(
      commandName: "alias", abstract: "Inspect and manage explicit profile aliases.",
      subcommands: [List.self, InitShell.self, Sync.self, Resolve.self],
      defaultSubcommand: List.self)

    struct List: ParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "list", abstract: "Compare registered aliases with links on disk.")
      @OptionGroup var output: AccountOutput

      func run() throws {
        let operations = try operations()
        let report = try CredentialAliasReport(
          bin: operations.paths.bin, expected: operations.plannedShims(),
          executablePath: EntryPoint.executablePath())
        try report.render(json: output.json)
      }
    }

    struct Sync: ParsableCommand {
      static let configuration = CommandConfiguration(
        commandName: "sync", abstract: "Install expected aliases and remove stale managed links.")
      @OptionGroup var output: AccountOutput

      func run() throws {
        var report = AccountAction("alias sync", domain: .cli)
        report.aliases = try operations().syncShims(executablePath: EntryPoint.executablePath())
        try report.render(json: output.json)
      }
    }
  }
}

private struct CredentialAliasReport: Encodable {
  let schemaVersion = 1
  let kind = "credentialAliases"
  let expected: [String]
  let installed: [String]
  let missing: [String]
  let stale: [String]
  let conflicts: [String]

  init(bin: URL, expected: [String], executablePath: String) throws {
    self.expected = expected
    var info = stat()
    let names: Set<String>
    if lstat(bin.path, &info) == 0 {
      guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == geteuid(),
        info.st_mode & 0o777 == 0o700
      else { throw CredentialError.unsafeFilesystemItem }
      names = Set(try FileManager.default.contentsOfDirectory(atPath: bin.path))
    } else {
      guard errno == ENOENT else { throw CredentialError.unsafeFilesystemItem }
      names = []
    }

    let expectedNames = Set(expected)
    var managed: Set<String> = []
    for name in names
    where expectedNames.contains(name) || ShimManager.parseInvocationName(name) != nil
      || ShimManager.isRetiredAutoInvocationName(name)
    {
      let path = bin.appendingPathComponent(name).path
      guard let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path) else {
        continue
      }
      let absolute = target.hasPrefix("/") ? target : bin.appendingPathComponent(target).path
      let resolved = URL(fileURLWithPath: absolute).resolvingSymlinksInPath().standardizedFileURL
      if resolved.path == executablePath { managed.insert(name) }
    }
    installed = expectedNames.intersection(managed).sorted()
    missing = expectedNames.subtracting(names).sorted()
    stale = managed.subtracting(expectedNames).sorted()
    conflicts = expectedNames.intersection(names).subtracting(managed).sorted()
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    for (label, names) in [
      ("Expected", expected), ("Installed", installed), ("Missing", missing), ("Stale", stale),
      ("Conflicts", conflicts),
    ] {
      Terminal.write("\(label)  \(names.isEmpty ? "none" : names.joined(separator: " "))\n")
    }
  }
}

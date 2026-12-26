import Crypto
import Foundation
import KagomeCore
import KagomeManifest
import Testing

struct CLIResult {
  let stdout: String
  let stderr: String
  let status: Int32

  func json() throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any])
  }
}

final class CLIFixture {
  let root: URL
  let home: URL
  let project: URL
  let source: URL
  let environment: [String: String]

  init() throws {
    let parent =
      ProcessInfo.processInfo.environment["TMPDIR"].map {
        URL(fileURLWithPath: $0, isDirectory: true)
      } ?? FileManager.default.temporaryDirectory
    root = parent.standardizedFileURL.appendingPathComponent("facet-cli-\(UUID())")
    home = root.appendingPathComponent("home")
    project = root.appendingPathComponent("project")
    source = root.appendingPathComponent("source")
    environment = [
      "HOME": home.path,
      "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
      "TMPDIR": root.appendingPathComponent("tmp").path,
      "LC_ALL": "C", "TERM": "dumb",
      "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0",
    ]
    do {
      for directory in [home, project, source, root.appendingPathComponent("tmp")] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      }
    } catch {
      try? FileManager.default.removeItem(at: root)
      throw error
    }
  }

  deinit { try? FileManager.default.removeItem(at: root) }

  func run(
    _ arguments: [String], directory: URL? = nil, environment overrides: [String: String] = [:],
    input: FileHandle = .nullDevice
  ) throws -> CLIResult {
    try process(
      executable(), arguments, directory: directory ?? project, overrides: overrides, input: input)
  }

  func executable() throws -> URL {
    let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    // SwiftPM builds the executable dependency for the active test configuration.
    let testBinary = URL(fileURLWithPath: CommandLine.arguments[0])
    // The test bundle sits beside the executable in any scratch path, including release validation.
    let bundleProducts = Bundle(for: ProductsLocator.self).bundleURL.deletingLastPathComponent()
    let candidates = [
      bundleProducts.appendingPathComponent("facet"),
      testBinary.deletingLastPathComponent().appendingPathComponent("facet"),
      testBinary.deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("facet"),
      package.appendingPathComponent(".build/debug/facet"),
    ]
    return try #require(
      candidates.first { FileManager.default.isExecutableFile(atPath: $0.path) })
  }

  @discardableResult
  func success(
    _ arguments: [String], directory: URL? = nil, environment overrides: [String: String] = [:]
  ) throws -> CLIResult {
    let result = try run(arguments, directory: directory, environment: overrides)
    try #require(result.status == 0, "\(arguments): \(result.stderr)")
    #expect(result.stderr.isEmpty)
    return result
  }

  @discardableResult
  func git(_ arguments: [String]) throws -> CLIResult {
    let result = try process(URL(fileURLWithPath: "/usr/bin/git"), arguments, directory: source)
    try #require(result.status == 0, "git \(arguments): \(result.stderr)")
    return result
  }

  func commit() throws {
    if !FileManager.default.fileExists(atPath: source.appendingPathComponent(".git").path) {
      try git(["init", "--initial-branch=main"])
    }
    try git(["add", "."])
    try git([
      "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid",
      "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "commit", "-m", "fixture",
    ])
  }

  func revision() throws -> String {
    String(
      try git(["rev-parse", "HEAD"]).stdout.trimmingCharacters(in: .whitespacesAndNewlines).prefix(
        7))
  }

  func skill(
    _ name: String = "demo", body: String = "Original content", container: String = "skills"
  ) throws {
    let directory = source.appendingPathComponent("\(container)/\(name)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try "---\nname: \(name)\ndescription: Fixture skill\n---\n\n\(body)\n".write(
      to: directory.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
  }

  func state(_ name: String, scope: String = "project") -> URL {
    let user = scope == "user"
    switch name {
    case "facet.yaml", "facet.lock":
      return (user ? home.appendingPathComponent(".config/kagome") : project)
        .appendingPathComponent(name)
    case "policy.yaml":
      return
        (user
        ? home.appendingPathComponent(".config/kagome") : project.appendingPathComponent(".agents"))
        .appendingPathComponent(name)
    default:
      return
        (user
        ? home.appendingPathComponent(".local/state/kagome")
        : project.appendingPathComponent(".agents/.facet"))
        .appendingPathComponent(name)
    }
  }

  @discardableResult
  func writeUnstartedJournal(scope: String = "project") throws -> Data {
    let journal = state("transaction.new", scope: scope)
    let parent = journal.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    let directory = parent.resolvingSymlinksInPath()
    let attributes = try FileManager.default.attributesOfItem(atPath: directory.path)
    let device = try #require(attributes[.systemNumber] as? NSNumber)
    let inode = try #require(attributes[.systemFileNumber] as? NSNumber)
    let identity = Data("\(directory.path)\0\(device)\0\(inode)".utf8)
    let scopeIdentity = SHA256.hash(data: identity).map { String(format: "%02x", $0) }.joined()
    // An unstarted generation owns no staged files or shared reservations.
    let bytes = try JSONSerialization.data(withJSONObject: [
      "version": 2, "id": UUID().uuidString, "scope": scopeIdentity, "roots": [:],
      "phase": "preparing", "entries": [], "containers": [], "footprint": [],
      "disposing": false, "reservationsReady": false, "finalized": false,
    ])
    try bytes.write(to: journal)
    return bytes
  }

  func declaration(scope: String = "project") throws -> Declaration {
    try StateStore(
      scope: scope == "user" ? .user : .project,
      environment: RuntimeEnvironment(
        projectDirectory: project, homeDirectory: home, environment: environment)
    ).loadDeclaration()
  }

  func writeManifest(_ source: String, scope: String = "project") throws {
    let url = state("facet.yaml", scope: scope)
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data((source + "\n").utf8).write(to: url)
  }

  func declareSkills(mode: String = "link", agents: String = "[claude-code, codex]") throws {
    try writeManifest(
      """
      version: 1
      sources:
        source:
          path: \(source.path.debugDescription)
      components:
        - kind: skills
          source: source
          select: [pdf]
          mode: \(mode)
          agents: \(agents)
      """)
  }

  func process(
    _ executable: URL, _ arguments: [String], directory: URL, overrides: [String: String] = [:],
    input: FileHandle = .nullDevice
  ) throws -> CLIResult {
    let stdout = root.appendingPathComponent("stdout")
    let stderr = root.appendingPathComponent("stderr")
    try Data().write(to: stdout)
    try Data().write(to: stderr)
    let output = try FileHandle(forWritingTo: stdout)
    let errors = try FileHandle(forWritingTo: stderr)
    defer {
      try? output.close()
      try? errors.close()
    }
    let process = Process()
    process.executableURL = executable
    process.arguments = arguments
    process.currentDirectoryURL = directory
    process.environment = environment.merging(overrides) { _, override in override }
    process.standardInput = input
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    process.waitUntilExit()
    return try CLIResult(
      stdout: String(contentsOf: stdout, encoding: .utf8),
      stderr: String(contentsOf: stderr, encoding: .utf8), status: process.terminationStatus)
  }
}

private final class ProductsLocator {}

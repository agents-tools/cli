import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct RegistryOptions: ParsableArguments {
  @Option(
    help: "MCP Registry v0.1 base URL. Uses MCP_REGISTRY_URL or the public registry when omitted.")
  var registry: String?
  @Option(help: "Environment variable containing a bearer token for this registry request.")
  var tokenEnv: String?

  func client() throws -> MCPRegistry {
    guard let registry else { return try .configured() }
    guard let url = URL(string: registry) else { throw ValidationError("Invalid registry URL") }
    return try MCPRegistry(endpoint: url)
  }

  func credentials() throws -> [String: String] {
    guard let tokenEnv else { return [:] }
    guard let token = ProcessInfo.processInfo.environment[tokenEnv], !token.isEmpty else {
      throw ValidationError("The registry token environment variable is empty or unavailable")
    }
    return ["Authorization": "Bearer " + token]
  }
}

struct SearchMCP: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "search", abstract: "Search an MCP registry.")
  @Argument(help: "Text to search for. Omit to browse.") var query: String?
  @OptionGroup var connection: RegistryOptions
  @OptionGroup var location: ScopeOptions
  @Option(help: "Number of results per page (1–100).") var limit = 20
  @Option(help: "Continue from a previous page.") var cursor: String?
  @Flag(help: "Include older versions.") var allVersions = false
  @Flag(help: "Print the JSON result.") var json = false

  mutating func run() async throws {
    let page = try await connection.client().search(
      query, version: allVersions ? nil : "latest", limit: limit, cursor: cursor,
      credentials: connection.credentials(), scope: location.scope)
    if json {
      try Terminal.json(
        RegistryPageReport(
          servers: page.servers.map(RegistryServerReport.init), nextCursor: page.nextCursor))
      return
    }
    for server in page.servers {
      Terminal.write(
        "\(Terminal.line(server.name))  \(Terminal.line(server.version))  \(Terminal.line(server.description))\n"
      )
    }
    if page.servers.isEmpty { Terminal.write("No matching servers.\n") }
    if let cursor = page.nextCursor { Terminal.write("Next cursor: \(Terminal.line(cursor))\n") }
  }
}

struct RegistryServerOptions: ParsableArguments {
  @Argument(help: "Full server name in the registry.") var server: String
  @Option(help: "Published server version, or latest.") var serverVersion = "latest"
  @OptionGroup var connection: RegistryOptions

  func load(in scope: InstallScope) async throws -> MCPRegistryServer {
    try await connection.client().server(
      named: server, version: serverVersion, credentials: connection.credentials(), scope: scope)
  }
}

struct ShowMCP: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "show", abstract: "Inspect a registry server and its installation choices.")
  @OptionGroup var selection: RegistryServerOptions
  @OptionGroup var location: ScopeOptions
  @Flag(help: "Print the JSON result.") var json = false

  mutating func run() async throws {
    let report = try await RegistryServerReport(selection.load(in: location.scope))
    if json {
      try Terminal.json(report)
      return
    }
    Terminal.write(
      "\(Terminal.line(report.name))  \(Terminal.line(report.version))\n\(Terminal.line(report.description))\n"
    )
    for choice in report.choices {
      Terminal.write(
        "  \(choice.number). \(Terminal.line(choice.transport))  \(Terminal.line(choice.source))\n")
      for binding in choice.inputs {
        Terminal.write(
          "     \(Terminal.line(binding.name)) (\(binding.required ? "required" : "optional"))\n")
      }
      for input in choice.inputs where !input.choices.isEmpty {
        Terminal.write(
          "     \(Terminal.line(input.name)) choices: \(Terminal.line(input.choices.joined(separator: ", ")))\n"
        )
      }
      if choice.requiresPackageCommand { Terminal.write("     Supply --package-command.\n") }
      if let reason = choice.unavailable { Terminal.write("     \(Terminal.line(reason))\n") }
    }
  }
}

struct RegistryPageReport: Encodable {
  let schemaVersion = 1
  let servers: [RegistryServerReport]
  let nextCursor: String?
}

struct RegistryServerReport: Encodable {
  let schemaVersion = 1
  let name: String
  let version: String
  let description: String
  let choices: [Choice]

  struct Input: Encodable {
    let name: String
    let required: Bool
    let secret: Bool
    let choices: [String]
  }

  struct Choice: Encodable {
    let number: Int
    let transport: String
    let source: String
    let inputs: [Input]
    let requiresPackageCommand: Bool
    let unavailable: String?
  }

  init(_ server: MCPRegistryServer) {
    name = server.name
    version = server.version
    description = server.description
    choices = server.choices.enumerated().map { index, choice in
      let source: String
      switch choice.source {
      case .remote(let endpoint): source = endpoint?.absoluteString ?? "remote"
      case .package(let package): source = "\(package.registryType):\(package.identifier)"
      }
      return Choice(
        number: index + 1, transport: choice.transport, source: source,
        inputs: choice.bindings.map {
          Input(name: $0.name, required: $0.isRequired, secret: $0.isSecret, choices: $0.choices)
        },
        requiresPackageCommand: choice.requiresPackageCommand, unavailable: choice.unavailableReason
      )
    }
  }
}

struct AddRegistryMCP: AsyncParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "add",
    abstract: "Preview a registry MCP installation, or apply it to selected clients.")
  @OptionGroup var selection: RegistryServerOptions
  @OptionGroup var options: UpdateOptions
  @OptionGroup var writing: ComponentWriteOptions
  @Option(help: "Managed name to write in the selected clients.") var name: String
  @Option(help: "Client to configure. Repeat for multiple clients.", transform: AgentID.parse)
  var agent: [AgentID]
  @Option(help: "Installation choice number from mcp show (starting at 1).") var choice: Int?
  @Option(help: "Set INPUT=ENV_VAR, or INPUT=VALUE for a listed choice.")
  var input: [String] = []
  @Option(help: "Console command provided by the selected package.") var packageCommand: String?

  mutating func run() async throws {
    let server = try await selection.load(in: options.location.scope)
    let number = choice ?? (server.choices.count == 1 ? 1 : 0)
    guard number > 0, number <= server.choices.count else {
      throw ValidationError("Select a valid --choice from mcp show")
    }
    let references = try BindingOptions.mappings(input, option: "--input")
    let scope = options.location.scope
    let inspection = try UpdateOperations.inspect(scope: scope)
    try requireCommittedInspection(inspection)
    let selected = server.choices[number - 1]
    var bindings: [String: MCPRegistryBinding] = [:]
    for (key, value) in references {
      if let requirement = selected.bindings.first(where: { $0.name == key }),
        !requirement.choices.isEmpty
      {
        bindings[key] = .choice(value)
      } else {
        bindings[key] = .environment(value)
      }
    }
    let addition = try selected.select(
      named: name, agents: agent, in: inspection, bindings: bindings, packageCommand: packageCommand
    )
    let request = writing.request(addition.updateRequest())
    if options.apply {
      let receipt = try withRecovery {
        try UpdateOperations.withPreparedUpdate(
          request, scope: scope, bindingProvider: writing.bindings.provider()
        ) { update in
          Terminal.updateDifferences(update.report, paths: options.location.paths)
          return try update.apply()
        }
      }
      Terminal.componentChanges(
        receipt.report.components, paths: options.location.paths, applied: true)
    } else {
      let report = try UpdateOperations.preview(request, scope: scope)
      if options.json {
        try Terminal.json(UpdateReport(report))
      } else {
        Terminal.updateDifferences(report, paths: options.location.paths)
        options.previewNotice(changed: report.hasChanges && report.instructions.conflicts.isEmpty)
      }
    }
  }
}

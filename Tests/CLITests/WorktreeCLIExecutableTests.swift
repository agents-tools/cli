import Foundation
import Testing

struct WorktreeCLIExecutableTests {
  @Test(arguments: [false, true])
  func dryRunRefusesPendingRecoveryWithoutChangingJournal(json: Bool) throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest("version: 1")
    let journal = fixture.state("transaction.new")
    let bytes = try fixture.writeUnstartedJournal()
    let before = try FileManager.default.attributesOfItem(atPath: journal.path)
    let result = try fixture.run(["install", "--dry-run"] + (json ? ["--json"] : []))
    #expect(result.status == 1)
    #expect(result.stdout.isEmpty)
    #expect(try Data(contentsOf: journal) == bytes)
    let after = try FileManager.default.attributesOfItem(atPath: journal.path)
    #expect(before[.systemFileNumber] as? NSNumber == after[.systemFileNumber] as? NSNumber)
  }

  @Test func dryRunDoesNotExecuteTrustedLifecycle() throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest(
      """
      version: 1
      lifecycle:
        pre-install: [{type: command, run: 'touch pre-marker'}]
        post-install: [{type: command, run: 'touch post-marker'}]
      """)
    try fixture.grantLifecycleTrust()
    for arguments in [["install", "--dry-run"], ["install", "--dry-run", "--json"]] {
      try fixture.success(arguments)
      #expect(
        !FileManager.default.fileExists(
          atPath: fixture.project.appendingPathComponent("pre-marker").path))
      #expect(
        !FileManager.default.fileExists(
          atPath: fixture.project.appendingPathComponent("post-marker").path))
    }
  }

  @Test(arguments: [false, true])
  func linkedWorktreeConvergesAndPreservesUserContent(human: Bool) throws {
    let f = try CLIFixture()
    let fm = FileManager.default
    @discardableResult
    func git(_ args: [String], at directory: URL) throws -> CLIResult {
      let result = try f.process(
        URL(fileURLWithPath: "/usr/bin/git"),
        [
          "-c", "gc.auto=0", "-c", "maintenance.auto=false", "-c", "user.name=Fixture",
          "-c", "user.email=fixture@example.invalid", "-c", "commit.gpgsign=false",
          "-c", "core.hooksPath=/dev/null",
        ] + args, directory: directory)
      try #require(result.status == 0, "git \(args): \(result.stderr)")
      return result
    }
    func write(_ value: String, _ path: URL) throws {
      try fm.createDirectory(
        at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
      try Data(value.utf8).write(to: path)
    }
    func skill(_ name: String, at root: URL) throws {
      try write(
        "---\nname: \(name)\ndescription: Fixture\n---\n\ncontent\n",
        root.appendingPathComponent("\(name)/SKILL.md"))
    }
    try git(["init", "-b", "master"], at: f.project)
    try git(["init", "-b", "master"], at: f.source)
    for name in ["linked", "clean-copy", "edited-copy", "restore"] {
      try skill(name, at: f.source.appendingPathComponent("skills"))
    }
    try git(["add", "."], at: f.source)
    try git(["commit", "-m", "source"], at: f.source)
    try skill("local", at: f.project.appendingPathComponent(".agent/skills"))
    try write(
      ".agent/cache/\n.agents/skills/local\n.agents/skills/linked\n.agents/skills/restore\n.agents/skills/clean-copy\n.agents/skills/edited-copy\n.agents/skills/user-directory\n.agents/skills/user-live\n.agents/skills/user-dangling\n.claude/commands/review.md\n.cursor/commands/rule.md\n.mcp.json\n",
      f.project.appendingPathComponent(".gitignore"))
    try write(
      "{\"mcpServers\":{\"user\":{\"command\":\"user-tool\"}}}\n",
      f.project.appendingPathComponent(".mcp.json"))
    let manifest = """
      version: 1
      sources:
        local: {path: .agent/skills}
        remote: {path: \(f.source.path.debugDescription)}
      components:
        - {kind: skills, source: local, select: [local], mode: edit, agents: [codex]}
        - {kind: skills, source: remote, select: [linked, restore], mode: link, agents: [codex]}
        - {kind: skills, source: remote, select: [clean-copy, edited-copy], mode: copy, agents: [codex]}
        - {kind: command, name: review, description: Review, prompt: Review, agents: [claude-code]}
        - {kind: command, name: rule, description: '', prompt: Managed rule, agents: [cursor]}
        - {kind: mcpServer, name: managed, agents: [claude-code], transport: {kind: stdio, executable: managed-tool}}
      """
    try f.writeManifest(manifest)
    let initialUpdate = try f.run(["update", "--apply"])
    try #require(initialUpdate.status == 0, "initial update: \(initialUpdate.stderr)")
    try git(["add", "."], at: f.project)
    try git(["commit", "-m", "initial"], at: f.project)
    let worktree = f.root.appendingPathComponent("worktree")
    try git(["worktree", "add", "-b", "other", worktree.path], at: f.project)
    try fm.removeItem(at: worktree.appendingPathComponent(".agent/skills/local"))
    let remaining = """
      version: 1
      sources:
        remote: {path: \(f.source.path.debugDescription)}
      components:
        - {kind: skills, source: remote, select: [restore], mode: link, agents: [codex]}
      """
    try write(remaining + "\n", worktree.appendingPathComponent(".agent/agents.yaml"))
    let worktreeUpdate = try f.run(["update", "--apply"], directory: worktree)
    try #require(worktreeUpdate.status == 0, "linked worktree update: \(worktreeUpdate.stderr)")
    try git(["add", "-A"], at: worktree)
    try git(["commit", "-m", "retire"], at: worktree)
    try git(["merge", "other"], at: f.project)
    let targets = f.project.appendingPathComponent(".agents/skills")
    let edited = targets.appendingPathComponent("edited-copy/SKILL.md")
    let editedBytes = Data("locally edited\n".utf8)
    try editedBytes.write(to: edited)
    try fm.removeItem(at: targets.appendingPathComponent("restore"))
    let unmanaged = targets.appendingPathComponent("user-directory")
    try write("user bytes", unmanaged.appendingPathComponent("content"))
    let live = targets.appendingPathComponent("user-live")
    let dangling = targets.appendingPathComponent("user-dangling")
    let external = f.root.appendingPathComponent("external-user-skill")
    try fm.createDirectory(at: external, withIntermediateDirectories: true)
    try fm.createSymbolicLink(atPath: live.path, withDestinationPath: external.path)
    try fm.createSymbolicLink(
      atPath: dangling.path, withDestinationPath: f.root.appendingPathComponent("missing").path)
    let diagnostics = try f.run(["doctor", "--json"])
    #expect(diagnostics.status == 0)
    let normal = try checks(diagnostics)
    let expected: Set<String> = [
      "stale-broken-link", "stale-link", "stale-managed-entry", "stale-managed-region",
      "drifted-orphan", "unmanaged-broken-link",
    ]
    #expect(expected.isSubset(of: Set(normal.compactMap { $0["id"] as? String })))
    let paths = normal.compactMap { $0["path"] as? String }
    #expect(paths.count == Set(paths).count)
    #expect(!paths.contains(unmanaged.path) && !paths.contains(live.path))
    let ci = try f.run(["doctor", "--ci", "--json"])
    #expect(ci.status == 1)
    #expect(try ci.json()["ok"] as? Bool == false)
    let ciChecks = try checks(ci)
    let ciPaths = ciChecks.compactMap { $0["path"] as? String }
    #expect(ciPaths.count == Set(ciPaths).count)
    for id in expected {
      #expect(
        normal.filter { $0["id"] as? String == id }.allSatisfy {
          $0["status"] as? String == "warning"
        })
    }
    for id in expected {
      let matching = ciChecks.filter { $0["id"] as? String == id }
      #expect(!matching.isEmpty)
      #expect(
        matching.allSatisfy {
          $0["status"] as? String == (id == "unmanaged-broken-link" ? "warning" : "error")
        })
    }
    let update = try f.success(["update", "--json"]).validatedJSON(schema: "update")
    #expect((update["pruned"] as? [Any])?.isEmpty == false)
    #expect((update["driftedOrphans"] as? [Any])?.isEmpty == false)
    _ = try ci.validatedJSON(schema: "doctor")
    #expect(
      fm.fileExists(atPath: f.project.appendingPathComponent(".cursor/commands/rule.md").path))
    let state = f.state("cache/installed.json")
    let stateBytes = try Data(contentsOf: state)
    let stateInode = try fm.attributesOfItem(atPath: state.path)[.systemFileNumber] as? NSNumber
    for name in ["local", "linked", "clean-copy"] {
      #expect((try? fm.attributesOfItem(atPath: targets.appendingPathComponent(name).path)) != nil)
    }
    let beforeDry = try snapshot(f.project)
    let dry = try f.success(["install", "--dry-run", "--json"]).validatedJSON(schema: "install")
    #expect(try snapshot(f.project) == beforeDry)
    #expect(dry["schemaVersion"] as? Int == 1 && dry["dryRun"] as? Bool == true)
    #expect((dry["skills"] as? [Any])?.isEmpty == false)
    let pruned = try #require(dry["pruned"] as? [[String: Any]])
    let orphans = try #require(dry["driftedOrphans"] as? [[String: Any]])
    #expect(!pruned.isEmpty && !orphans.isEmpty)
    #expect(try Data(contentsOf: state) == stateBytes)
    #expect(
      try fm.attributesOfItem(atPath: state.path)[.systemFileNumber] as? NSNumber == stateInode)
    #expect(try Data(contentsOf: edited) == editedBytes)
    #expect(try fm.destinationOfSymbolicLink(atPath: live.path) == external.path)
    let humanDry = try f.success(["install", "--dry-run"]).stdout
    #expect(humanDry.contains("Would prune") && humanDry.contains("Would keep"))
    if human {
      let appliedHuman = try f.success(["install"]).stdout
      #expect(appliedHuman.contains("Pruned") && appliedHuman.contains("Kept"))
    } else {
      let applied = try f.success(["install", "--json"]).validatedJSON(schema: "install")
      #expect(applied["dryRun"] == nil)
      #expect(
        NSDictionary(dictionary: ["value": pruned]).isEqual(to: ["value": applied["pruned"] as Any])
      )
      #expect(
        NSDictionary(dictionary: ["value": orphans]).isEqual(to: [
          "value": applied["driftedOrphans"] as Any
        ]))
    }
    for name in ["local", "linked", "clean-copy"] {
      let retired = targets.appendingPathComponent(name)
      #expect((try? fm.attributesOfItem(atPath: retired.path)) == nil)
    }
    #expect(fm.fileExists(atPath: targets.appendingPathComponent("restore/SKILL.md").path))
    #expect(
      !fm.fileExists(atPath: f.project.appendingPathComponent(".claude/commands/review.md").path))
    #expect(
      !fm.fileExists(atPath: f.project.appendingPathComponent(".cursor/commands/rule.md").path))
    #expect(try Data(contentsOf: edited) == editedBytes)
    #expect(
      try Data(contentsOf: unmanaged.appendingPathComponent("content")) == Data("user bytes".utf8))
    #expect(try fm.destinationOfSymbolicLink(atPath: live.path) == external.path)
    #expect(
      try fm.destinationOfSymbolicLink(atPath: dangling.path)
        == f.root.appendingPathComponent("missing").path)
    let mcp =
      try JSONSerialization.jsonObject(
        with: Data(contentsOf: f.project.appendingPathComponent(".mcp.json"))) as? [String: Any]
    let servers = try #require(mcp?["mcpServers"] as? [String: Any])
    #expect((servers["user"] as? [String: String]) == ["command": "user-tool"])
    #expect(servers["managed"] == nil)
    try fm.removeItem(at: targets.appendingPathComponent("edited-copy"))
    let clean = try f.success(["install", "--json"]).json()
    #expect(clean["pruned"] == nil && clean["driftedOrphans"] == nil)
    let cleanUpdate = try f.success(["update", "--json"]).validatedJSON(schema: "update")
    #expect(cleanUpdate["pruned"] == nil && cleanUpdate["driftedOrphans"] == nil)
    let cleanDryHuman = try f.success(["install", "--dry-run"]).stdout
    #expect(!cleanDryHuman.contains("Would prune") && !cleanDryHuman.contains("Would keep"))
    let cleanHuman = try f.success(["install"]).stdout
    #expect(!cleanHuman.contains("Pruned") && !cleanHuman.contains("Kept"))
    let final = try f.run(["doctor", "--ci", "--json"])
    #expect(final.status == 0)
    #expect(try final.json()["ok"] as? Bool == true)
    #expect(
      try checks(final).contains {
        $0["id"] as? String == "unmanaged-broken-link" && $0["status"] as? String == "warning"
      })
    #expect(try git(["status", "--porcelain"], at: f.project).stdout.isEmpty)
  }

  private func snapshot(_ root: URL) throws -> [String: String] {
    let fm = FileManager.default
    let enumerator = try #require(fm.enumerator(atPath: root.path))
    var result: [String: String] = [:]
    while let path = enumerator.nextObject() as? String {
      let url = root.appendingPathComponent(path)
      let attributes = try fm.attributesOfItem(atPath: url.path)
      let type = try #require(attributes[.type] as? FileAttributeType)
      let inode = try #require(attributes[.systemFileNumber] as? NSNumber)
      var content = ""
      if type == .typeSymbolicLink {
        content = try fm.destinationOfSymbolicLink(atPath: url.path)
      } else if type == .typeRegular {
        content = try Data(contentsOf: url).base64EncodedString()
      }
      result[path] = "\(type.rawValue):\(inode):\(content)"
    }
    return result
  }

  private func checks(_ result: CLIResult) throws -> [[String: Any]] {
    let roots = try #require(try result.json()["roots"] as? [[String: Any]])
    return try #require(roots.first?["checks"] as? [[String: Any]])
  }
}

extension CLIResult {
  func validatedJSON(schema: String) throws -> [String: Any] {
    let report = try JSONDecoder().decode(JSONValue.self, from: Data(stdout.utf8))
    let document = try JSONValue.schemaDocument("\(schema).schema.json")
    try report.validate(document, document: document, path: "\(schema) $")
    return try json()
  }
}

@Test func nestedSchemaTypesAndAdditionalProperties() throws {
  let document = try JSONValue.schemaDocument("components.schema.json")
  let fileFlags = JSONValue.object([
    "$ref": .string("#/$defs/change/properties/resources/items/properties/executableFiles")
  ])
  try JSONValue.object(["tool": .bool(true)]).validate(fileFlags, document: document, path: "$")
  #expect(throws: JSONValue.ValidationError.mismatch("$/tool", "Expected boolean, got string")) {
    try JSONValue.object(["tool": .string("yes")]).validate(
      fileFlags, document: document, path: "$")
  }
  let pluginValue = JSONValue.object(["$ref": .string("plugins.schema.json#/$defs/value")])
  try JSONValue.null.validate(pluginValue, document: document, path: "$")
  #expect(throws: JSONValue.ValidationError.mismatch("$", "type")) {
    try JSONValue.integer(1).validate(pluginValue, document: document, path: "$")
  }
}

private enum JSONValue: Decodable, Equatable {
  case null
  case bool(Bool)
  case integer(Int)
  case number(Double)
  case string(String)
  case array([JSONValue])
  case object([String: JSONValue])

  init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer()
    if value.decodeNil() {
      self = .null
    } else if let bool = try? value.decode(Bool.self) {
      self = .bool(bool)
    } else if let int = try? value.decode(Int.self) {
      self = .integer(int)
    } else if let number = try? value.decode(Double.self) {
      self = .number(number)
    } else if let string = try? value.decode(String.self) {
      self = .string(string)
    } else if let array = try? value.decode([JSONValue].self) {
      self = .array(array)
    } else {
      self = .object(try value.decode([String: JSONValue].self))
    }
  }

  static func schemaDocument(_ file: String) throws -> JSONValue {
    let schemas = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Documentation/Reference/Schemas")
    return try JSONDecoder().decode(
      Self.self, from: Data(contentsOf: schemas.appendingPathComponent(file)))
  }

  private var type: String {
    switch self {
    case .null: "null"
    case .bool: "boolean"
    case .integer: "integer"
    case .number: "number"
    case .string: "string"
    case .array: "array"
    case .object: "object"
    }
  }

  private func matches(type expected: String) -> Bool {
    type == expected || (expected == "number" && type == "integer")
  }

  private var numericValue: Double? {
    switch self {
    case .integer(let value): Double(value)
    case .number(let value): value
    default: nil
    }
  }

  enum ValidationError: Error, Equatable {
    case invalidSchema(String, String)
    case mismatch(String, String)
  }

  func validate(_ schema: JSONValue, document: JSONValue, path: String) throws {
    guard case .object(let rules) = schema else {
      throw ValidationError.invalidSchema(path, "Expected schema object")
    }
    for (keyword, rule) in rules {
      switch (keyword, rule) {
      case ("$schema", _), ("$defs", _), ("title", _), ("description", _),
        ("contentEncoding", _), ("format", _):
        continue
      case ("$ref", .string(let ref)):
        let parts = ref.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let root = parts[0].isEmpty ? document : try Self.schemaDocument(String(parts[0]))
        var target = root
        for token in parts.dropFirst().flatMap({ $0.split(separator: "/") }) {
          let key = token.replacingOccurrences(of: "~1", with: "/").replacingOccurrences(
            of: "~0", with: "~")
          guard case .object(let fields) = target, let next = fields[key] else {
            throw ValidationError.invalidSchema(path, ref)
          }
          target = next
        }
        try validate(target, document: root, path: path)
      case ("type", .string(let expected)):
        guard matches(type: expected) else {
          throw ValidationError.mismatch(path, "Expected \(expected), got \(type)")
        }
      case ("type", .array(let types)):
        let names = try types.map { value in
          guard case .string(let name) = value else {
            throw ValidationError.invalidSchema(path, keyword)
          }
          return name
        }
        guard names.contains(where: matches(type:)) else {
          throw ValidationError.mismatch(path, keyword)
        }
      case ("const", _):
        guard self == rule else { throw ValidationError.mismatch(path, keyword) }
      case ("enum", .array(let options)):
        guard options.contains(self) else { throw ValidationError.mismatch(path, keyword) }
      case ("pattern", .string(let pattern)):
        guard case .string(let value) = self else { continue }
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
          throw ValidationError.invalidSchema(path, keyword)
        }
        guard regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
        else {
          throw ValidationError.mismatch(path, keyword)
        }
      case ("minimum", _), ("maximum", _):
        guard let limit = rule.numericValue else {
          throw ValidationError.invalidSchema(path, keyword)
        }
        guard let value = numericValue, keyword == "minimum" ? value >= limit : value <= limit
        else {
          throw ValidationError.mismatch(path, keyword)
        }
      case ("required", .array(let keys)):
        guard case .object(let fields) = self else { continue }
        for key in keys {
          guard case .string(let name) = key else {
            throw ValidationError.invalidSchema(path, keyword)
          }
          guard fields[name] != nil else { throw ValidationError.mismatch(path, "Missing \(name)") }
        }
      case ("properties", .object(let properties)):
        guard case .object(let fields) = self else { continue }
        for (key, subschema) in properties {
          try fields[key]?.validate(subschema, document: document, path: "\(path)/\(key)")
        }
      case ("additionalProperties", .bool(true)):
        continue
      case ("additionalProperties", .bool(false)), ("additionalProperties", .object):
        guard case .object(let fields) = self else { continue }
        let properties = rules["properties"] ?? .object([:])
        guard case .object(let known) = properties else {
          throw ValidationError.invalidSchema(path, keyword)
        }
        for (key, value) in fields where known[key] == nil {
          if rule == .bool(false) {
            throw ValidationError.mismatch(path, "Unexpected property \(key)")
          }
          try value.validate(rule, document: document, path: "\(path)/\(key)")
        }
      case ("minItems", .integer(let minimum)):
        if case .array(let items) = self, items.count < minimum {
          throw ValidationError.mismatch(path, keyword)
        }
      case ("items", _):
        guard case .array(let items) = self else { continue }
        for (index, item) in items.enumerated() {
          try item.validate(rule, document: document, path: "\(path)/\(index)")
        }
      case ("not", _):
        do {
          try validate(rule, document: document, path: path)
        } catch ValidationError.mismatch {
          continue
        }
        throw ValidationError.mismatch(path, keyword)
      case ("if", _):
        do {
          try validate(rule, document: document, path: path)
        } catch ValidationError.mismatch {
          continue
        }
        if let consequence = rules["then"] {
          try validate(consequence, document: document, path: path)
        }
      case ("then", _):
        continue
      case ("oneOf", .array(let alternatives)), ("anyOf", .array(let alternatives)):
        var matches = 0
        for alternative in alternatives {
          do {
            try validate(alternative, document: document, path: path)
            matches += 1
          } catch ValidationError.mismatch { continue }
        }
        guard keyword == "oneOf" ? matches == 1 : matches >= 1 else {
          throw ValidationError.mismatch(path, "\(keyword) matched \(matches) alternatives")
        }
      default:
        throw ValidationError.invalidSchema(path, "Unsupported keyword or value for \(keyword)")
      }
    }
  }
}

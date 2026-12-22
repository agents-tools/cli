import Foundation
import Testing

struct WorktreeCLIExecutableTests {
  @Test(arguments: [false, true])
  func dryRunRefusesPendingRecoveryWithoutChangingJournal(json: Bool) throws {
    let fixture = try CLIFixture()
    try fixture.writeManifest("version: 1")
    let journal = fixture.state("transaction.new")
    let bytes = Data("partial journal".utf8)
    try bytes.write(to: journal)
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
    let update = try f.success(["update", "--json"]).json()
    #expect((update["pruned"] as? [Any])?.isEmpty == false)
    #expect((update["driftedOrphans"] as? [Any])?.isEmpty == false)
    try validateSchema(update, schema: "update", fixture: f)
    try validateSchema(try ci.json(), schema: "doctor", fixture: f)
    #expect(
      fm.fileExists(atPath: f.project.appendingPathComponent(".cursor/commands/rule.md").path))
    let state = f.state("cache/installed.json")
    let stateBytes = try Data(contentsOf: state)
    let stateInode = try fm.attributesOfItem(atPath: state.path)[.systemFileNumber] as? NSNumber
    for name in ["local", "linked", "clean-copy"] {
      #expect((try? fm.attributesOfItem(atPath: targets.appendingPathComponent(name).path)) != nil)
    }
    let beforeDry = try snapshot(f.project)
    let dry = try f.success(["install", "--dry-run", "--json"]).json()
    #expect(try snapshot(f.project) == beforeDry)
    #expect(dry["schemaVersion"] as? Int == 2 && dry["dryRun"] as? Bool == true)
    #expect((dry["skills"] as? [Any])?.isEmpty == false)
    try validateSchema(dry, schema: "install", fixture: f)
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
      let applied = try f.success(["install", "--json"]).json()
      try validateSchema(applied, schema: "install", fixture: f)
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
    let cleanUpdate = try f.success(["update", "--json"]).json()
    #expect(cleanUpdate["pruned"] == nil && cleanUpdate["driftedOrphans"] == nil)
    try validateSchema(cleanUpdate, schema: "update", fixture: f)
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

  private func validateSchema(_ report: [String: Any], schema: String, fixture: CLIFixture) throws {
    let schemas = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Documentation/Reference/Schemas")
    let payload = fixture.root.appendingPathComponent("schema-payload.json")
    try JSONSerialization.data(withJSONObject: report).write(to: payload)
    let script = #"""
      import json, pathlib, sys
      root, name, payload = pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3])
      def read(name):
          return json.loads((root / name).read_text())
      def validate(value, schema, document, path='$'):
          allowed = {'$schema', '$defs', '$ref', 'title', 'description', 'type', 'properties',
                     'required', 'items', 'const', 'enum', 'minItems', 'minimum', 'maximum',
                     'oneOf', 'anyOf', 'additionalProperties', 'contentEncoding', 'format'}
          unknown = set(schema) - allowed
          assert not unknown, (path, 'unsupported schema keywords', unknown)
          if '$ref' in schema:
              file, _, pointer = schema['$ref'].partition('#')
              doc = read(file) if file else document
              target = doc
              for token in pointer.strip('/').split('/') if pointer else []:
                  target = target[token.replace('~1', '/').replace('~0', '~')]
              validate(value, target, doc, path)
          if 'type' in schema:
              types = {'object': lambda x: isinstance(x, dict), 'array': lambda x: isinstance(x, list),
                       'string': lambda x: isinstance(x, str), 'boolean': lambda x: type(x) is bool,
                       'integer': lambda x: type(x) is int, 'number': lambda x: type(x) in (int, float),
                       'null': lambda x: x is None}
              assert types[schema['type']](value), (path, 'type', schema['type'], value)
          if 'const' in schema: assert value == schema['const'], (path, 'const', value)
          if 'enum' in schema: assert value in schema['enum'], (path, 'enum', value)
          if 'minimum' in schema: assert value >= schema['minimum'], (path, 'minimum', value)
          if 'maximum' in schema: assert value <= schema['maximum'], (path, 'maximum', value)
          if isinstance(value, dict):
              for key in schema.get('required', []): assert key in value, (path, 'missing', key)
              props = schema.get('properties', {})
              if schema.get('additionalProperties') is False:
                  assert not set(value) - set(props), (path, 'additional properties', set(value) - set(props))
              for key, subschema in props.items():
                  if key in value: validate(value[key], subschema, document, path + '/' + key)
          if isinstance(value, list):
              if 'minItems' in schema: assert len(value) >= schema['minItems'], (path, 'minItems')
              if 'items' in schema:
                  for index, item in enumerate(value):
                      validate(item, schema['items'], document, path + '/' + str(index))
          for keyword in ('oneOf', 'anyOf'):
              if keyword in schema:
                  count = 0
                  for subschema in schema[keyword]:
                      try: validate(value, subschema, document, path)
                      except AssertionError: pass
                      else: count += 1
                  assert (count == 1 if keyword == 'oneOf' else count >= 1), (path, keyword, count)
      document = read(name + '.schema.json')
      validate(json.loads(payload.read_text()), document, document)
      """#
    let result = try fixture.process(
      URL(fileURLWithPath: "/usr/bin/python3"),
      ["-c", script, schemas.path, schema, payload.path], directory: fixture.project)
    try #require(result.status == 0, "\(schema) schema: \(result.stderr)")
  }

  private func checks(_ result: CLIResult) throws -> [[String: Any]] {
    let roots = try #require(try result.json()["roots"] as? [[String: Any]])
    return try #require(roots.first?["checks"] as? [[String: Any]])
  }
}

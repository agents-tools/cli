import AgentsCore
import AgentsUpdates
import ArgumentParser
import Foundation

struct Explain: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "explain", abstract: "Show how project declarations and personal profiles combine."
  )

  @Option(help: ArgumentHelp("Inspect this project directory.", valueName: "dir"))
  var root: String?
  @Flag(help: "Ignore project overlays and conditional profiles.") var pure = false
  @Flag(help: "Print the versioned JSON report.") var json = false

  func run() throws {
    let runtime = RuntimeEnvironment()
    let environment = try runtime.selectingProject(root ?? runtime.projectDirectory.path)
    let report = try ExplainOutput(
      UpdateOperations.explain(scope: .project, pure: pure, environment: environment))
    if json {
      try Terminal.json(report)
    } else {
      report.printSummary()
    }
    if !report.conflicts.isEmpty { throw ExitCode.failure }
  }
}

private struct ExplainOutput: Encodable {
  let schemaVersion = 1
  let kind = "explain"
  let checkoutRoot: String
  let primaryRoot: String?
  let pure: Bool
  let repositoryManifestPresent: Bool
  let localOverlayPath: String
  let localOverlayStatus: String
  let profiles: [Profile]
  let components: [Component]
  let warnings: [String]
  let conflicts: [String]

  struct Profile: Encodable {
    let name: String
    let matched: Bool
    let disabled: Bool
    let clauses: [Clause]
  }

  struct Clause: Encodable {
    let index: Int
    let matched: Bool
    let predicates: [Predicate]
  }

  struct Predicate: Encodable {
    let key: String
    let pattern: String
    let matched: Bool
    let value: String?
    let remoteName: String?
  }

  struct Component: Encodable {
    let kind: String
    let name: String
    let agents: [String]
    let provenance: [String]
    let owners: [String]
  }

  init(_ report: ExplainReport) {
    checkoutRoot = report.checkoutRoot.path
    primaryRoot = report.primaryRoot?.path
    pure = report.pure
    repositoryManifestPresent = report.repositoryManifestPresent
    localOverlayPath = report.localOverlayPath.path
    localOverlayStatus = report.localOverlayStatus
    profiles = report.profiles.map { profile in
      let clauses = profile.match.clauses.map { clause in
        let predicates = clause.predicates.map {
          Predicate(
            key: $0.key, pattern: $0.pattern, matched: $0.matched, value: $0.value,
            remoteName: $0.remoteName)
        }
        return Clause(index: clause.index, matched: clause.matched, predicates: predicates)
      }
      return Profile(
        name: profile.name, matched: profile.match.matched, disabled: profile.disabled,
        clauses: clauses)
    }
    components = report.components.map {
      Component(
        kind: $0.kind, name: $0.name, agents: $0.agents.map(\.rawValue),
        provenance: $0.provenance, owners: $0.owners.map(\.rawValue))
    }
    warnings = report.warnings
    conflicts = report.conflicts
  }

  func printSummary() {
    func row(_ text: String) { Terminal.write(Terminal.line(text) + "\n") }
    func match(_ matched: Bool) -> String { matched ? "matched" : "unmatched" }

    row("Checkout root: \(checkoutRoot)")
    if let primaryRoot { row("Primary root: \(primaryRoot)") }
    row("Mode: \(pure ? "pure" : "effective")")
    row("Repository manifest: \(repositoryManifestPresent ? "present" : "absent")")
    row("Local overlay: \(localOverlayPath) (\(localOverlayStatus))")
    for profile in profiles {
      let state = match(profile.matched) + (profile.disabled ? ", disabled" : "")
      row("Profile \(profile.name): \(state)")
      for clause in profile.clauses {
        row("  Clause \(clause.index): \(match(clause.matched))")
        for predicate in clause.predicates {
          let value = predicate.value.map { " (\($0))" } ?? ""
          let remote = predicate.remoteName.map { " via remote \($0)" } ?? ""
          row(
            "    \(predicate.key) \(predicate.pattern): \(match(predicate.matched))\(value)\(remote)"
          )
        }
      }
    }
    row("Effective components: \(components.count)")
    for component in components {
      row("  \(component.kind) \(component.name) for \(component.agents.joined(separator: ", "))")
      row("    Provenance: \(component.provenance.joined(separator: ", "))")
      row("    Owners: \(component.owners.joined(separator: ", "))")
    }
    for warning in warnings { row("Warning: \(warning)") }
    for conflict in conflicts { row("Conflict: \(conflict)") }
  }
}

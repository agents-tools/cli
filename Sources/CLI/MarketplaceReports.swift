import AgentsCore
import AgentsUpdates

struct MarketplaceResolutionReport: Encodable {
  struct NodeID: Encodable {
    let package: String
    let catalogKind: String
    let catalogOrigin: String
    let hostedIndex: String?
    let subpath: String?

    init(_ id: MarketplaceNodeID) {
      package = id.package
      catalogKind = id.catalog.kind.rawValue
      catalogOrigin = id.catalog.origin.description
      hostedIndex = id.catalog.hostedIndex?.absoluteString
      subpath = id.catalog.subpath
    }
  }

  struct Root: Encodable {
    let name: String
    let node: NodeID
    let requirement: String
    let selections: [Selection]

    init(_ root: MarketplaceResolvedRoot) {
      name = root.intent.name
      node = NodeID(root.node)
      requirement = MarketplaceOutput.requirement(root.intent.requirement)
      selections = root.intent.selections.map(Selection.init)
    }
  }

  struct Selection: Encodable {
    let package: String
    let catalog: Catalog?
    let kind: String
    let name: String
    let targets: [String]

    init(_ selection: MarketplaceMemberSelection) {
      package = selection.package
      catalog = selection.catalog.map(Catalog.init)
      kind = selection.member.kind.rawValue
      name = selection.member.name
      targets = selection.targets.map(\.rawValue)
    }
  }

  struct Catalog: Encodable {
    let kind: String
    let location: String
    let ref: String?
    let subpath: String?

    init(_ origin: MarketplaceOrigin) {
      kind = origin.kind.rawValue
      location = origin.location
      ref = origin.ref
      subpath = origin.subpath
    }
  }

  struct Node: Encodable {
    let id: NodeID
    let catalog: Catalog
    let locked: String?
    let eligible: String
    let latest: String?
    let dependencies: [Edge]
    let availableMembers: [Member]?

    init(_ node: MarketplaceResolutionNode) {
      id = NodeID(node.versions.node)
      catalog = Catalog(node.catalog)
      locked = node.versions.locked?.version
      eligible = node.versions.eligible.version
      latest = node.versions.latest?.version
      dependencies = node.dependencies.map(Edge.init)
      availableMembers = node.availableMembers?.map(Member.init)
    }
  }

  struct Edge: Encodable {
    let target: NodeID
    let requirement: String

    init(_ edge: MarketplaceResolvedEdge) {
      target = NodeID(edge.target)
      requirement = MarketplaceOutput.requirement(edge.requirement.requirement)
    }
  }

  struct Member: Encodable {
    let id: String
    let kind: String
    let name: String

    init(_ member: BundleComponent) {
      id = member.id
      kind = member.kind.rawValue
      name = member.name
    }
  }

  let schemaVersion = 1
  let scope: String
  let roots: [Root]
  let nodes: [Node]

  init(_ result: MarketplaceResolution, scope: InstallScope) {
    self.scope = scope.rawValue
    roots = result.roots.map(Root.init)
    nodes = result.nodes.map(Node.init)
  }
}

struct MarketplacePreviewReport: Encodable {
  struct PinChange: Encodable {
    let id: MarketplaceResolutionReport.NodeID
    let before: String?
    let after: String?

    init(_ id: MarketplaceNodeID, before: String?, after: String?) {
      self.id = .init(id)
      self.before = before
      self.after = after
    }
  }

  let schemaVersion = 1
  let resolution: MarketplaceResolutionReport
  let update: UpdateReport
  let affectedRoots: [String]
  let pinChanges: [PinChange]
  let ownershipConflict: String?

  init(_ preview: MarketplaceResolutionPreview) {
    resolution = MarketplaceResolutionReport(preview.resolution, scope: preview.report.scope)
    update = UpdateReport(preview.report)
    affectedRoots = preview.report.marketplaceGraphChange?.affectedRoots ?? []
    pinChanges =
      preview.report.marketplaceGraphChange.map { change in
        MarketplaceOutput.changedNodes(change).map {
          PinChange(
            $0.id, before: $0.before?.coordinate.version, after: $0.after?.coordinate.version)
        }
      } ?? []
    ownershipConflict = preview.ownershipConflict
  }
}

enum MarketplaceOutput {
  static func requirement(_ requirement: SourceRequirement) -> String {
    let text: String
    switch requirement {
    case .exact(let version): text = version
    case .upToNextMajor(let lower): text = "major:" + lower
    case .upToNextMinor(let lower): text = "minor:" + lower
    case .range(let lower, let upper): text = lower + "..<" + upper
    case .branch(let branch): text = "branch:" + branch
    case .revision(let revision): text = "revision:" + revision
    }
    return Terminal.line(text)
  }

  static func roots(_ roots: [MarketplaceResolvedRoot]) {
    for root in roots {
      Terminal.write(
        "Root \(Terminal.line(root.intent.name))  \(Terminal.line(root.node.description))  \(requirement(root.intent.requirement))\n"
      )
      for selection in root.intent.selections {
        let catalog = selection.catalog.map { "\($0.location) / " } ?? ""
        let member =
          "\(catalog)\(selection.package)/\(selection.member.kind.rawValue)/\(selection.member.name)"
        Terminal.write(
          "  \(Terminal.line(member)) → \(selection.targets.map(\.rawValue).joined(separator: ", "))\n"
        )
      }
    }
  }

  static func edges(_ dependencies: [MarketplaceResolvedEdge]) {
    for edge in dependencies {
      Terminal.write(
        "  Requires \(Terminal.line(edge.target.description))  \(requirement(edge.requirement.requirement))\n"
      )
    }
  }

  static func resolution(
    _ result: MarketplaceResolution, from startingNodes: [MarketplaceNodeID]? = nil,
    showMembers: Bool = false
  ) {
    var reachable = Set<MarketplaceNodeID>()
    if var pending = startingNodes {
      let descendants = Dictionary(
        uniqueKeysWithValues: result.nodes.map { ($0.versions.node, $0.dependencies.map(\.target)) }
      )
      while let id = pending.popLast() {
        if reachable.insert(id).inserted { pending += descendants[id] ?? [] }
      }
    } else {
      roots(result.roots)
    }
    let nodes = result.nodes.filter { startingNodes == nil || reachable.contains($0.versions.node) }
    for node in nodes {
      let versions = node.versions
      Terminal.write(
        "\(Terminal.line(versions.node.description))  locked \(versions.locked?.version ?? "—")  eligible \(versions.eligible.version)  latest \(versions.latest?.version ?? "—")\n"
      )
      edges(node.dependencies)
      if showMembers {
        for item in node.availableMembers ?? [] {
          Terminal.write(
            "  Member \(item.kind.rawValue)/\(Terminal.line(item.name))  \(Terminal.line(item.id))\n"
          )
        }
      }
    }
    if nodes.isEmpty && showMembers { Terminal.write("No marketplace roots to resolve.\n") }
  }

  static func changedNodes(_ change: MarketplaceGraphUpdate) -> [(
    id: MarketplaceNodeID, before: MarketplaceResolvedNode?, after: MarketplaceResolvedNode?
  )] {
    let old = Dictionary(uniqueKeysWithValues: (change.before?.nodes ?? []).map { ($0.id, $0) })
    let new = Dictionary(uniqueKeysWithValues: (change.after?.nodes ?? []).map { ($0.id, $0) })
    return Set(old.keys).union(new.keys).sorted { $0.description < $1.description }.compactMap {
      let before = old[$0]
      let after = new[$0]
      guard before?.coordinate != after?.coordinate || before?.archiveDigest != after?.archiveDigest
      else { return nil }
      return ($0, before, after)
    }
  }

  static func changes(_ change: MarketplaceGraphUpdate) {
    if !change.affectedRoots.isEmpty {
      Terminal.write(
        "Affected roots  \(change.affectedRoots.map(Terminal.line).joined(separator: ", "))\n")
    }
    for (id, before, after) in changedNodes(change) {
      Terminal.write(
        "Package \(Terminal.line(id.description))  \(before?.coordinate.version ?? "—") → \(after?.coordinate.version ?? "—")\n"
      )
    }
  }
}

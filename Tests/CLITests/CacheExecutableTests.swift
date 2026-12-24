import Foundation
import Testing

struct CacheExecutableTests {
  @Test func reportsEmptyCacheAndPreviewWithoutCreatingStorage() throws {
    let fixture = try CLIFixture()
    let info = try fixture.success(["cache", "info", "--json"]).validatedJSON(schema: "cache")
    #expect(info["totalBytes"] as? Int == 0)
    let stores = try #require(info["stores"] as? [[String: Any]])
    #expect(
      Set(stores.compactMap { $0["name"] as? String }) == ["git", "http", "deployed", "bundles"])
    let path = try #require(info["root"] as? String)
    let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    #expect(root.path.hasPrefix(fixture.home.resolvingSymlinksInPath().path + "/"))
    let preview = try fixture.success(["cache", "prune", "--days", "7", "--json"]).validatedJSON(
      schema: "cache")
    #expect(preview["days"] as? Int == 7)
    #expect((preview["candidates"] as? [[String: Any]])?.isEmpty == true)
    let applied = try fixture.success(["cache", "clean", "--apply", "--json"]).validatedJSON(
      schema: "cache")
    #expect(applied["reclaimedBytes"] as? Int == 0)
    #expect((applied["failures"] as? [[String: Any]])?.isEmpty == true)
    #expect(!FileManager.default.fileExists(atPath: path))

    let invalid = try fixture.run(["cache", "prune", "--days", "-1", "--apply"])
    #expect(invalid.status != 0)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let sentinel = root.appendingPathComponent("user-file.txt")
    let bytes = Data("belongs to the user".utf8)
    try bytes.write(to: sentinel)
    for command in ["clean", "prune"] {
      for flag in ["--force", "--yes", "-f", "-y"] {
        let refused = try fixture.run(["cache", command, flag])
        #expect(refused.status == 64)
      }
    }
    #expect(try Data(contentsOf: sentinel) == bytes)
  }
}

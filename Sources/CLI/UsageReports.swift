import AgentsUsage
import Foundation

struct UsageReport: Encodable {
  let schemaVersion = 1
  let kind = "usage"
  let profiles: [Profile]

  struct Profile: Encodable {
    let domain: String
    let provider: String
    let profile: String
    let capabilities: Capabilities
    let localUsage: Metrics?
    let planTier: String?
    let quota: [Bucket]
    let cooldown: Cooldown?
  }

  struct Capabilities: Encodable {
    let localSessions: Bool
    let statusLineIngest: Bool
    let officialRefresh: Bool
  }

  struct Cooldown: Encodable {
    let until: String
    let remainingSeconds: Int
    let reason: String?
  }

  struct Metrics: Encodable {
    let inputTokens: Int?
    let outputTokens: Int?
    let cachedInputTokens: Int?
    let cacheCreationInputTokens: Int?
    let reasoningTokens: Int?
    let totalTokens: Int?
    let estimatedCostUSD: Double?
    let contextWindowSize: Int?
    let contextRemainingPercent: Double?
    let sessionCount: Int?
    let lastActivityAt: String?
    let measurement: String
    let source: String

    init(_ metrics: LocalUsageMetrics) {
      inputTokens = metrics.inputTokens
      outputTokens = metrics.outputTokens
      cachedInputTokens = metrics.cachedInputTokens
      cacheCreationInputTokens = metrics.cacheCreationInputTokens
      reasoningTokens = metrics.reasoningTokens
      totalTokens = metrics.totalTokens
      estimatedCostUSD = metrics.estimatedCostUSD
      contextWindowSize = metrics.contextWindowSize
      contextRemainingPercent = metrics.contextRemainingPercent
      sessionCount = metrics.sessionCount
      lastActivityAt = metrics.lastActivityAt?.ISO8601Format()
      measurement = metrics.measurement.rawValue
      source = metrics.source.rawValue
    }
  }

  struct Bucket: Encodable {
    let bucketID: String
    let label: String
    let windowMinutes: Int?
    let remainingPercent: Double?
    let remainingAmount: Double?
    let remainingUnit: String?
    let resetsAt: String?
    let disabled: Bool?
    let observedAt: String?
    let freshness: String
    let source: String
    let measurement: String

    init(_ bucket: QuotaBucket) {
      bucketID = bucket.bucketID
      label = bucket.label
      windowMinutes = bucket.windowMinutes
      remainingPercent = bucket.remainingPercent
      remainingAmount = bucket.remainingAmount
      remainingUnit = bucket.remainingUnit
      resetsAt = bucket.resetsAt?.ISO8601Format()
      disabled = bucket.disabled
      observedAt = bucket.observedAt?.ISO8601Format()
      freshness = bucket.freshness.rawValue
      source = bucket.source.rawValue
      measurement = bucket.measurement.rawValue
    }
  }

  init(_ rows: [ProfileUsageReport]) {
    profiles = rows.map { row in
      let capabilities = row.capabilities
      return Profile(
        domain: row.domain.rawValue, provider: row.provider.rawValue,
        profile: row.profile,
        capabilities: Capabilities(
          localSessions: capabilities.localSessions,
          statusLineIngest: capabilities.statusLineIngest,
          officialRefresh: capabilities.officialRefresh),
        localUsage: row.localUsage.map(Metrics.init), planTier: row.planTier,
        quota: row.quota.map(Bucket.init),
        cooldown: row.cooldown.map {
          Cooldown(
            until: $0.until.ISO8601Format(), remainingSeconds: $0.remainingSeconds,
            reason: $0.reason)
        })
    }
  }

  func render(json: Bool) throws {
    if json { return try Terminal.json(self) }
    if profiles.isEmpty { print("No matching profiles.") }
    for row in profiles {
      var fields = [row.domain, row.provider, row.profile]
      if let plan = row.planTier { fields.append(Terminal.line(plan)) }
      if let tokens = row.localUsage?.totalTokens { fields.append("\(tokens) tokens") }
      if let cooldown = row.cooldown, cooldown.remainingSeconds > 0 {
        fields.append("cooldown \(cooldown.remainingSeconds)s")
      }
      print(fields.joined(separator: "  "))
      if row.quota.isEmpty { print("  Quota unknown") }
      for bucket in row.quota {
        let remaining =
          bucket.remainingPercent.map { String(format: "%.1f%%", $0) }
          ?? bucket.remainingAmount.map { "\($0) \(bucket.remainingUnit ?? "")" } ?? "—"
        let reset = bucket.resetsAt.map { "  resets \($0)" } ?? ""
        let state = bucket.disabled == true ? "disabled" : "\(remaining) left"
        print(Terminal.line("  \(bucket.label)  \(state)  \(bucket.freshness)\(reset)"))
      }
    }
  }
}

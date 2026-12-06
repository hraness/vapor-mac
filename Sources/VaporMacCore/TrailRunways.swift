import Foundation

/// Decodes only the local presentation facet. Account mutations and relay events use AccountRecord unchanged.
public struct TrailRunways: Decodable, Sendable {
    public struct Meter: Hashable, Sendable {
        let id: String
        let provider: ProviderKind
        let host: String?
        let pin: String?
        let profile: String?
        let meterAt: UInt64?

        init(_ account: AccountRecord) {
            id = account.id
            provider = account.provider
            host = account.hostId
            pin = account.pinnedHost
            profile = account.configDir
            meterAt = account.usage?.observedAtSecs
        }
    }

    private struct Row: Decodable {
        let account: AccountRecord
        let runway: TrailRunway?

        enum Keys: String, CodingKey { case facets }
        enum Facet: String, CodingKey { case runway = "vapor-trail-runway" }

        init(from decoder: Decoder) throws {
            account = try AccountRecord(from: decoder)
            let container = try decoder.container(keyedBy: Keys.self)
            let facets = try? container.nestedContainer(keyedBy: Facet.self, forKey: .facets)
            runway = try? facets?.decode(TrailRunway.self, forKey: .runway)
        }
    }

    private var values: [Meter: TrailRunway] = [:]

    public init(_ entries: [(AccountRecord, TrailRunway)] = []) {
        for (account, runway) in entries { values[Meter(account)] = runway }
    }

    enum Keys: String, CodingKey { case accounts }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        let rows = try container.decode([Row].self, forKey: .accounts)
        var seen = Set<Meter>()
        for row in rows {
            let scope = Meter(row.account)
            values[scope] = seen.insert(scope).inserted ? row.runway : nil
        }
    }

    public static func meters(in accounts: [AccountRecord]) -> Set<Meter> {
        Set(accounts.filter { $0.usage?.fiveHour != nil || $0.usage?.weekly != nil }.map(Meter.init))
    }

    public func hasEstimate(for meter: Meter, at now: UInt64) -> Bool {
        guard let at = meter.meterAt, at <= now, now - at <= 900 else { return false }
        return values[meter]?.description(at: now) != nil
    }

    public func description(for account: AccountRecord, at now: UInt64) -> String? {
        guard let stamp = account.usage?.observedAtSecs, stamp <= now, now - stamp <= 900,
              let runway = values[Meter(account)] else { return nil }
        return runway.description(at: now)
    }
}

public struct TrailRunway: Decodable, Sendable {
    public enum Bucket: String, Decodable, Sendable { case primary, weekly }
    let bucket: Bucket
    let hours: [Double]
    let observedAt: UInt64
    let resetsAt: UInt64
    let resetFirst: Bool

    enum CodingKeys: String, CodingKey {
        case bucket, hours
        case observedAt = "observed_at", resetsAt = "resets_at", resetFirst = "reset_first"
    }

    public init(bucket: Bucket, hours: [Double], observedAt: UInt64, resetsAt: UInt64, resetFirst: Bool) {
        self.bucket = bucket
        self.hours = hours
        self.observedAt = observedAt
        self.resetsAt = resetsAt
        self.resetFirst = resetFirst
    }

    func description(at now: UInt64) -> String? {
        guard hours.count == 2, hours.allSatisfy({ $0.isFinite && $0 >= 0 }), hours[0] <= hours[1],
              observedAt <= now, now - observedAt <= 3600, resetsAt > now,
              resetFirst == (hours[0] >= Double(resetsAt - observedAt) / 3600) else { return nil }
        let name = bucket == .weekly ? "Weekly quota" : "Primary quota"
        if resetFirst { return "\(name) should reset before it runs out." }
        let low = hours[0].formatted(.number.precision(.fractionLength(0...1)))
        let high = hours[1].formatted(.number.precision(.fractionLength(0...1)))
        let range = low == high ? low : "\(low)–\(high)"
        return "\(name) had \(range)h left at the last observed pace."
    }
}

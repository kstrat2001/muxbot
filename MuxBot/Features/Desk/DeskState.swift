import Foundation

/// The trading desk's state as one file (`desk-state.json`, schema 1), so
/// where it comes from can change without the screen changing. Every money
/// figure in it is simulated: the desk never places a real order.
///
/// Like a template's files, it's refused rather than guessed: a missing or
/// newer `schema_version`, or a key this app doesn't know, is an error that
/// names it (`DeskState.read`).
struct DeskState: Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case running, paused, stopped
    }

    struct Pause: Codable, Equatable, Sendable {
        /// Who paused it: "you", or the bot that did ("Risk Watch").
        var by: String
        /// One plain sentence, with the written rule it rests on.
        var reason: String
        var at: Date
    }

    /// What the Start card approved. A change to any of it is a new approval.
    struct Setup: Codable, Equatable, Sendable {
        /// The version of the desk's trading code; a new one is a change.
        var engineVersion: String
        /// The name of the settings it trades by.
        var settings: String
        var coins: [String]
        var startingBalance: Double
        /// The most it may hold, as a multiple of what the account is worth.
        var maxHeldMultiple: Double
        /// New buys stop when the account is this many percent below its highest value.
        var lossLimitPercent: Double
        var checkEveryHours: Double
        var startedAt: Date
    }

    struct Account: Codable, Equatable, Sendable {
        /// What the simulated account is worth now, open positions at today's prices.
        var value: Double
        /// The most it has been worth, which the loss limit is measured from.
        var highestValue: Double
        /// The largest fall from a high so far, in percent, and when it bottomed.
        var largestFallPercent: Double
        var largestFallAt: Date?
    }

    struct Position: Codable, Equatable, Sendable, Identifiable {
        var coin: String
        var size: Double
        var averagePrice: Double
        var price: Double

        var id: String { coin }
        var held: Double { size * price }
        var gain: Double { size * (price - averagePrice) }
    }

    struct Note: Codable, Equatable, Sendable, Identifiable {
        /// The bot that wrote it ("Market Analyst").
        var bot: String
        var said: String
        /// Where it read it: links, never a model's own claim.
        var sources: [URL]

        var id: String { bot }
    }

    struct Check: Codable, Equatable, Sendable {
        var at: Date
        var notes: [Note]
    }

    struct Trade: Codable, Equatable, Sendable, Identifiable {
        enum Side: String, Codable, Sendable { case buy, sell }
        var at: Date
        var coin: String
        var side: Side
        var size: Double
        var price: Double

        var id: String { "\(at.timeIntervalSince1970)-\(coin)-\(side.rawValue)-\(size)" }
    }

    var schemaVersion: Int
    var updatedAt: Date
    var status: Status
    var pause: Pause?
    var setup: Setup
    var account: Account
    var positions: [Position]
    /// Holding Bitcoin over the same dates, in percent.
    var bitcoinChangePercent: Double?
    var lastCheck: Check?
    var trades: [Trade]

    static let schema = 1
}

// MARK: - Figures the screen shows

extension DeskState {
    /// Change since the start, in dollars and percent.
    var change: Double { account.value - setup.startingBalance }
    var changePercent: Double {
        setup.startingBalance > 0 ? change / setup.startingBalance * 100 : 0
    }

    /// Open positions at today's prices, and the most the setup allows.
    var held: Double { positions.reduce(0) { $0 + $1.held } }
    var maxHeld: Double { max(0, account.value) * setup.maxHeldMultiple }
    /// Gain or loss on what's still held, not yet taken.
    var openGain: Double { positions.reduce(0) { $0 + $1.gain } }

    /// The account value at which new buys stop, and how much further the
    /// account can fall before that, in percent of its value now (0 once reached).
    var lossLimitValue: Double { account.highestValue * (1 - setup.lossLimitPercent / 100) }
    var percentToLossLimit: Double {
        guard account.value > 0 else { return 0 }
        return max(0, (account.value - lossLimitValue) / account.value * 100)
    }

    /// Prices older than one and a half check intervals: the desk has
    /// fallen behind (the Mac slept, or a check failed). Only a running desk
    /// can be behind.
    func isBehind(now: Date = .now) -> Bool {
        status == .running && now.timeIntervalSince(updatedAt) > setup.checkEveryHours * 3600 * 1.5
    }
}

// MARK: - Reading the file

extension DeskState {
    enum ReadError: Error, Equatable {
        case notJSON
        case missingSchema
        case newerSchema(Int)
        case unknownKey(String)
        case missing(String)

        /// One plain sentence; the key path is behind Show details.
        var sentence: String {
            switch self {
            case .notJSON, .missingSchema, .missing: "The desk's status couldn't be read."
            case .newerSchema: "This desk needs a newer Mux Bot to show its status."
            case .unknownKey: "The desk's status has something this Mux Bot doesn't know, so it isn't shown."
            }
        }

        var details: String {
            switch self {
            case .notJSON: "desk-state.json is not a JSON object"
            case .missingSchema: "desk-state.json has no schema_version"
            case let .newerSchema(version): "desk-state.json schema_version \(version), this app reads \(DeskState.schema)"
            case let .unknownKey(path): "desk-state.json: unknown key \(path)"
            case let .missing(path): "desk-state.json: missing or wrong type at \(path)"
            }
        }
    }

    /// The keys each object may have, by its path ("setup", "positions[]").
    private static let allowedKeys: [String: Set<String>] = [
        "": ["schema_version", "updated_at", "status", "pause", "setup", "account", "positions",
             "bitcoin_change_percent", "last_check", "trades"],
        "pause": ["by", "reason", "at"],
        "setup": ["engine_version", "settings", "coins", "starting_balance", "max_held_multiple",
                  "loss_limit_percent", "check_every_hours", "started_at"],
        "account": ["value", "highest_value", "largest_fall_percent", "largest_fall_at"],
        "positions[]": ["coin", "size", "average_price", "price"],
        "last_check": ["at", "notes"],
        "last_check.notes[]": ["bot", "said", "sources"],
        "trades[]": ["at", "coin", "side", "size", "price"],
    ]

    static func read(_ data: Data) throws(ReadError) -> DeskState {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .notJSON }
        guard let version = object["schema_version"] as? Int else { throw .missingSchema }
        if version > schema { throw .newerSchema(version) }
        if let unknown = firstUnknownKey(in: object, path: "") { throw .unknownKey(unknown) }
        do {
            return try decoder.decode(DeskState.self, from: data)
        } catch let DecodingError.keyNotFound(key, context) {
            throw .missing(path(context.codingPath + [key]))
        } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
            throw .missing(path(context.codingPath))
        } catch let DecodingError.dataCorrupted(context) {
            throw .missing(path(context.codingPath))
        } catch {
            throw .notJSON
        }
    }

    private static func firstUnknownKey(in object: [String: Any], path: String) -> String? {
        let allowed = allowedKeys[path] ?? []
        for key in object.keys.sorted() {
            let child = path.isEmpty ? key : "\(path).\(key)"
            guard allowed.contains(key) else { return child }
            if let nested = object[key] as? [String: Any], allowedKeys[child] != nil,
               let unknown = firstUnknownKey(in: nested, path: child) {
                return unknown
            }
            if let items = object[key] as? [[String: Any]], allowedKeys["\(child)[]"] != nil {
                for item in items {
                    if let unknown = firstUnknownKey(in: item, path: "\(child)[]") { return unknown }
                }
            }
        }
        return nil
    }

    private static func path(_ keys: [any CodingKey]) -> String {
        keys.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
    }

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}

// MARK: - Sample

extension DeskState {
    /// Made-up figures for building the screen before the desk runs. Shown
    /// only with a "Sample data" banner, never as a desk's real state.
    static func sample(now: Date = .now) -> DeskState {
        let start = now.addingTimeInterval(-21 * 86_400)
        return DeskState(
            schemaVersion: schema,
            updatedAt: now.addingTimeInterval(-40 * 60),
            status: .running,
            pause: nil,
            setup: Setup(engineVersion: "1", settings: "Sample settings",
                         coins: ["BTC", "ETH", "SOL", "XRP", "DOGE"], startingBalance: 100_000,
                         maxHeldMultiple: 1.5, lossLimitPercent: 25, checkEveryHours: 4, startedAt: start),
            account: Account(value: 103_180, highestValue: 104_900, largestFallPercent: 6.4, largestFallAt: now.addingTimeInterval(-9 * 86_400)),
            positions: [
                Position(coin: "ETH", size: 9.2, averagePrice: 3_410, price: 3_352),
                Position(coin: "SOL", size: 140, averagePrice: 188.5, price: 194.2),
                Position(coin: "DOGE", size: 61_000, averagePrice: 0.302, price: 0.287),
            ],
            bitcoinChangePercent: -2.1,
            lastCheck: Check(at: now.addingTimeInterval(-40 * 60), notes: [
                Note(bot: "Market Analyst", said: "Prices moved within their usual range. The desk holds three coins, about a third of what it may.", sources: []),
                Note(bot: "Research Analyst", said: "No news about the held coins that the pause rules name.", sources: [URL(string: "https://example.com/news")!]),
                Note(bot: "Risk Watch", said: "Keep going: no pause rule applies.", sources: []),
            ]),
            trades: [
                Trade(at: now.addingTimeInterval(-3 * 3600), coin: "ETH", side: .buy, size: 1.1, price: 3_361),
                Trade(at: now.addingTimeInterval(-7 * 3600), coin: "SOL", side: .sell, size: 25, price: 196.8),
                Trade(at: now.addingTimeInterval(-11 * 3600), coin: "DOGE", side: .buy, size: 12_000, price: 0.291),
            ])
    }
}

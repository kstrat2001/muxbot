import Foundation

/// One coin's prices over one stretch of time.
public struct Bar: Codable, Equatable, Sendable {
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    /// Coins traded.
    public var volume: Double

    public init(open: Double, high: Double, low: Double, close: Double, volume: Double) {
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
    }

    /// Prices that can't be real are never traded on.
    var isUsable: Bool {
        [open, high, low, close, volume].allSatisfy(\.isFinite) && low > 0 && volume >= 0
            && low <= min(open, close) && high >= max(open, close)
    }
}

/// What the engine remembers about one coin's prices: its moving average,
/// and its range and trading over the last full days (UTC).
struct CoinTrack: Codable, Equatable, Sendable {
    private(set) var average = 0.0
    private(set) var barsSeen = 0
    private(set) var lastClose = 0.0
    /// The close before that one.
    private(set) var previousClose = 0.0

    private struct Day: Codable, Equatable, Sendable {
        var number: Int
        var high: Double
        var low: Double
        var close: Double
        var traded: Double

        var range: Double { (high - low) / close }
    }
    private var today: Day?
    private var fullDays: [Day] = []

    mutating func add(_ bar: Bar, day: Int, settings: Settings) {
        previousClose = lastClose
        lastClose = bar.close
        barsSeen += 1
        let length = Self.averageBars(settings)
        // A plain mean until there are enough bars, then an exponential one.
        average += (bar.close - average) * max(1 / Double(barsSeen), 2 / (length + 1))

        let traded = bar.volume * bar.close
        if var current = today, current.number == day {
            current.high = max(current.high, bar.high)
            current.low = min(current.low, bar.low)
            current.close = bar.close
            current.traded += traded
            today = current
        } else {
            if let current = today { fullDays = Array((fullDays + [current]).suffix(settings.rangeDays)) }
            today = Day(number: day, high: bar.high, low: bar.low, close: bar.close, traded: traded)
        }
    }

    /// Enough prices seen to trade on.
    func isReady(_ settings: Settings) -> Bool {
        Double(barsSeen) >= Self.averageBars(settings) && fullDays.count >= settings.rangeDays
    }

    /// The mean daily range, as a share of the price.
    var dailyRange: Double {
        fullDays.isEmpty ? 0 : fullDays.reduce(0) { $0 + $1.range } / Double(fullDays.count)
    }
    /// The mean dollars traded a day.
    var dailyTraded: Double {
        fullDays.isEmpty ? 0 : fullDays.reduce(0) { $0 + $1.traded } / Double(fullDays.count)
    }

    private static func averageBars(_ settings: Settings) -> Double {
        max(1, settings.averageDays * 1440 / Double(settings.barMinutes))
    }
}

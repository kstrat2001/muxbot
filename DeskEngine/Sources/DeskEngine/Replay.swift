import Foundation

/// Buys at random moments, as often as the rules did, under the same caps
/// and with the same selling. If the rules don't beat this, their timing
/// adds nothing.
struct RandomBuys: Codable, Equatable, Sendable {
    /// The chance of a first buy per free place, and of a later buy per
    /// coin held, at each bar.
    var firstChance: Double
    var laterChance: Double
    private var state: UInt64

    init(firstChance: Double, laterChance: Double, seed: UInt64) {
        self.firstChance = firstChance
        self.laterChance = laterChance
        state = seed
    }

    /// SplitMix64, a public domain generator: the same seed, the same run.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    private mutating func happens(_ chance: Double) -> Bool { Double(next() >> 11) / Double(1 << 53) < chance }

    mutating func later() -> Bool { happens(laterChance) }

    mutating func pick(_ coins: [String], upTo places: Int) -> [String] {
        var left = coins
        var picked: [String] = []
        for _ in 0..<places where happens(firstChance) && !left.isEmpty {
            picked.append(left.remove(at: Int(next() % UInt64(left.count))))
        }
        return picked
    }
}

/// Past prices for some coins, by bar start in seconds since 1970.
public struct History: Sendable {
    public var bars: [String: [Int: Bar]]
    public var funding: [String: [Int: Double]]

    public init(bars: [String: [Int: Bar]], funding: [String: [Int: Double]] = [:]) {
        self.bars = bars
        self.funding = funding
    }
}

/// How an account did over a stretch of past prices. Shares, not percents.
public struct Outcome: Codable, Equatable, Sendable {
    public var change: Double
    public var largestFall: Double
    /// The largest fall between bars' closes: the start of the bar it fell
    /// from and of the bar it reached.
    public var fellFrom: Int?
    public var fellTo: Int?
    /// The worst change from one day's close to the next, and that day.
    public var worstDay: Double
    public var worstDayStart: Int?
    /// The change in each calendar month (UTC), like "2024-08".
    public var months: [String: Double]
    /// And in each calendar year.
    public var years: [String: Double]
}

public struct Report: Codable, Sendable {
    public var from: Int
    public var to: Int
    public var desk: Outcome
    public var state: Engine.State
    /// How many trades, by reason.
    public var trades: [String: Int]
    /// Sales that lost, and what all sales gained and lost, in dollars.
    public var losingSales: Int
    public var gains: Double
    public var losses: Double
    public var fees: Double
    public var slippage: Double
    public var funding: Double
    /// The most held at a bar's close, as a multiple of the account's value then.
    public var mostHeld: Double
    /// Holding one coin, when it has prices.
    public var holdingOne: Outcome?
    /// Holding every coin equally from the start; one that stops trading
    /// keeps its last price.
    public var holdingAll: Outcome
    /// Each random run's change and largest fall.
    public var random: [Outcome]
    /// The share of random runs the desk's change beat; nil with none.
    public var beatRandom: Double?
    /// The desk after each bar.
    public var values: [Point]

    public struct Point: Codable, Sendable {
        public var time: Int
        public var value: Double
        /// Dollars held.
        public var held: Double
    }
}

/// Follows an account's value bar by bar into an `Outcome`.
private struct Follower {
    let start: Double
    private var highest: Double
    private var highestTime: Int?
    private var largestFall = 0.0
    private var fell = (from: Int?.none, to: Int?.none)
    private var last: Double
    private var dayStart: Double
    private var monthStart: Double
    private var day: Int?
    private var month = ""
    private var yearStart: Double
    private var years: [String: Double] = [:]
    private var worst = (change: 0.0, day: Int?.none)
    private var months: [String: Double] = [:]

    init(start: Double) {
        self.start = start
        (highest, last, dayStart, monthStart, yearStart) = (start, start, start, start, start)
    }

    mutating func add(_ value: Double, at time: Int) {
        let today = time / 86_400
        if today != day {
            closeDay()
            (day, dayStart) = (today, last)
            let name = Self.month(ofDay: today)
            if name.prefix(4) != month.prefix(4) { yearStart = last }
            if name != month { (month, monthStart) = (name, last) }
        }
        last = value
        if value > highest || highestTime == nil { (highest, highestTime) = (max(highest, value), time) }
        if 1 - value / highest > largestFall { (largestFall, fell) = (1 - value / highest, (highestTime, time)) }
        months[month] = Self.change(monthStart, value)
        years[String(month.prefix(4))] = Self.change(yearStart, value)
    }

    private mutating func closeDay() {
        guard let day else { return }
        let change = Self.change(dayStart, last)
        if change < worst.change { worst = (change, day * 86_400) }
    }

    private static func change(_ from: Double, _ to: Double) -> Double { from > 0 ? to / from - 1 : 0 }

    private static func month(ofDay day: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(day) * 86_400))
        return "\(parts.year!)-" + (parts.month! < 10 ? "0" : "") + "\(parts.month!)"
    }

    /// `countingLows` is the fall within bars, when it's known.
    func outcome(countingLows: Double = 0) -> Outcome {
        var done = self
        done.closeDay()
        return Outcome(change: Self.change(start, last), largestFall: max(largestFall, countingLows), fellFrom: fell.from, fellTo: fell.to, worstDay: done.worst.change,
                       worstDayStart: done.worst.day, months: months, years: years)
    }
}

/// Runs the engine over past prices and compares it with doing less.
public enum Replay {
    public enum Problem: Error, Equatable {
        case noPrices
        /// A coin with a bar missing between its first and last: its name
        /// and the last bar before the gap.
        case gap(String, Int)
        /// A coin with a price that can't be real, and that bar.
        case price(String, Int)
        /// A coin with no funding rates.
        case noFunding(String)
    }

    /// Trading starts at `from`; earlier prices only teach the averages, so
    /// every comparison covers the same dates. Ends before `to`.
    public static func run(_ history: History, settings: Settings, startingBalance: Double, from: Int, to: Int,
                           comparedWith coin: String = "BTC", randomRuns: Int = 200) async throws -> Report {
        let timeline = try Timeline(history, barSeconds: settings.barMinutes * 60, from: from, to: to)
        guard timeline.firstTraded < timeline.steps.count else { throw Problem.noPrices }
        let desk = try run(timeline, settings, startingBalance, nil)

        let firstChance = desk.places > 0 ? Double(desk.count(.firstBuy)) / Double(desk.places) : 0
        let laterChance = desk.heldBars > 0 ? Double(desk.count(.laterBuy)) / Double(desk.heldBars) : 0
        let random = try await withThrowingTaskGroup(of: (Int, Outcome).self) { group in
            for seed in 0..<randomRuns {
                group.addTask {
                    let buys = RandomBuys(firstChance: firstChance, laterChance: laterChance, seed: UInt64(seed))
                    return (seed, try run(timeline, settings, startingBalance, buys).outcome)
                }
            }
            var all: [(Int, Outcome)] = []
            for try await one in group { all.append(one) }
            return all.sorted { $0.0 < $1.0 }.map(\.1)
        }

        let sales = desk.trades.filter { !$0.reason.isBuy }
        return Report(
            from: timeline.steps[timeline.firstTraded].time, to: timeline.steps.last!.time, desk: desk.outcome, state: desk.engine.state,
            trades: Dictionary(desk.trades.map { ($0.reason.rawValue, 1) }, uniquingKeysWith: +),
            losingSales: sales.count { $0.gain < $0.fee }, gains: sales.reduce(0) { $0 + max(0, $1.gain) },
            losses: sales.reduce(0) { $0 + min(0, $1.gain) }, fees: desk.engine.account.feesPaid,
            slippage: desk.engine.slippagePaid,
            funding: desk.engine.account.fundingPaid, mostHeld: desk.mostHeld,
            holdingOne: hold([coin], timeline, startingBalance), holdingAll: hold(timeline.coins, timeline, startingBalance)!,
            random: random,
            beatRandom: random.isEmpty ? nil : Double(random.count { $0.change < desk.outcome.change }) / Double(random.count),
            values: desk.values)
    }

    /// Every bar in order, and where each coin stops for good.
    private struct Timeline: Sendable {
        struct Step: Sendable {
            var time: Int
            var bars: [String: Bar]
            var funding: [String: Double]
            /// Coins whose last bar was the one before this step.
            var gone: [String]
        }
        var coins: [String]
        var steps: [Step]
        var firstTraded: Int

        init(_ history: History, barSeconds: Int, from: Int, to: Int) throws(Problem) {
            let bars = history.bars.mapValues { $0.filter { $0.key < to } }.filter { !$0.value.isEmpty }
            coins = bars.keys.sorted()
            for coin in coins {
                guard history.funding[coin] != nil else { throw .noFunding(coin) }
                var before: Int?
                for (time, bar) in bars[coin]!.sorted(by: { $0.key < $1.key }) {
                    guard bar.isUsable else { throw .price(coin, time) }
                    if let before, time != before + barSeconds { throw .gap(coin, before) }
                    before = time
                }
            }
            let times = Set(bars.values.flatMap(\.keys)).sorted()
            // A coin with no price for the last day has stopped trading; a
            // shorter gap at the end is missing data.
            var goneAfter: [Int: [String]] = [:]
            for coin in coins {
                let last = bars[coin]!.keys.max()!
                if last <= (times.last ?? 0) - 86_400 { goneAfter[last, default: []].append(coin) }
            }
            // Funding between two bars belongs to the bar it falls in.
            let funding = history.funding.mapValues { rates in
                Dictionary(rates.map { ($0.key - $0.key % barSeconds, $0.value) }, uniquingKeysWith: +)
            }
            var gone: [String] = []
            steps = times.map { time in
                defer { gone = goneAfter[time]?.sorted() ?? [] }
                return Step(time: time, bars: bars.compactMapValues { $0[time] }, funding: funding.compactMapValues { $0[time] }, gone: gone)
            }
            firstTraded = steps.firstIndex { $0.time >= from } ?? steps.count
        }
    }

    private struct Run {
        var engine: Engine
        var outcome: Outcome
        var trades: [Trade]
        var values: [Report.Point] = []
        var mostHeld = 0.0
        /// Chances the desk had to buy: free places, and coins held, by bar.
        var places = 0
        var heldBars = 0

        func count(_ reason: Trade.Reason) -> Int { trades.count { $0.reason == reason } }
    }

    private static func run(_ timeline: Timeline, _ settings: Settings, _ balance: Double, _ random: RandomBuys?) throws -> Run {
        var engine = try Engine(settings: settings, startingBalance: balance)
        engine.randomBuys = random
        engine.pause()
        var follower = Follower(start: balance)
        var run = Run(engine: engine, outcome: follower.outcome(), trades: [])
        for (index, step) in timeline.steps.enumerated() {
            for coin in step.gone {
                if let price = engine.prices[coin], let sold = engine.delist(coin, price: price, at: step.time) { run.trades.append(sold) }
            }
            // The first order is decided at the close before `from`.
            if index + 1 == timeline.firstTraded || index == timeline.firstTraded { engine.resume() }
            run.trades += try engine.add(step.bars, funding: step.funding, at: step.time)
            guard index >= timeline.firstTraded else { continue }
            follower.add(engine.value, at: step.time)
            let held = engine.account.holdings.count
            run.places += max(0, settings.maximumCoins - held)
            run.heldBars += held
            // The random runs' bars aren't kept.
            guard random == nil else { continue }
            let dollars = engine.account.holdings.reduce(0) { $0 + $1.value.size * (engine.prices[$1.key] ?? 0) }
            run.values.append(Report.Point(time: step.time, value: engine.value, held: dollars))
            if engine.value > 0 { run.mostHeld = max(run.mostHeld, dollars / engine.value) }
        }
        run.engine = engine
        run.outcome = follower.outcome(countingLows: engine.largestFall)
        return run
    }

    /// Buys equal dollars of each coin at its first price and keeps them.
    private static func hold(_ coins: [String], _ timeline: Timeline, _ balance: Double) -> Outcome? {
        let steps = timeline.steps[timeline.firstTraded...]
        let coins = coins.filter { coin in steps.contains { $0.bars[coin] != nil } }
        guard !coins.isEmpty else { return nil }
        let each = balance / Double(coins.count)
        var sizes: [String: Double] = [:]
        var worth = Dictionary(uniqueKeysWithValues: coins.map { ($0, each) })
        var follower = Follower(start: balance)
        for step in steps {
            for coin in coins {
                guard let bar = step.bars[coin] else { continue }
                if sizes[coin] == nil { sizes[coin] = each / bar.open }
                worth[coin] = sizes[coin]! * bar.close
            }
            follower.add(coins.reduce(0) { $0 + worth[$1]! }, at: step.time)
        }
        return follower.outcome()
    }
}

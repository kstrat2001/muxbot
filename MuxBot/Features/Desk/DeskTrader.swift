import DeskEngine
import Foundation

/// A desk's simulated trading: the engine, and how its account becomes the
/// desk's state. Prices in, state out: no network and no clock here, so a
/// Mac that slept catches up to the same result.
struct DeskTrader: Codable, Equatable, Sendable {
    static let schema = 1
    static let engineVersion = "1"
    static let hour = 3600
    /// Coins that trade a lot, so a simulated order could have filled.
    static let coins = ["BTC", "ETH", "SOL", "XRP", "DOGE", "ADA", "AVAX", "LINK", "LTC", "BCH", "SUI", "BNB"]
    static let bitcoin = "BTC"

    var schemaVersion = Self.schema
    /// The desk it trades for: starting over makes a new one.
    let startedAt: Date
    private(set) var engine: Engine
    private(set) var bitcoinStart: Double?
    /// Until the desk's start it only learns the averages.
    private var isLearning = true

    init(_ setup: DeskState.Setup) throws(Engine.Problem) {
        startedAt = setup.startedAt
        engine = try Engine(settings: Self.settings(setup.plan), startingBalance: setup.startingBalance)
        engine.pause()
    }

    /// The engine's settings for a plan. What the plan doesn't set are plain
    /// starting values, not tested ones.
    static func settings(_ plan: DeskPlan) -> DeskEngine.Settings {
        DeskEngine.Settings(
            barMinutes: 60, averageDays: 1, rangeDays: 7,
            minimumDailyTraded: 5_000_000, maximumCoins: 8,
            firstBuyBelowAverage: plan.strategy.firstBuyDipPercent / 100, firstBuyShare: 0.2,
            step: 0.015, stepPerRange: 0.3, stepPerHeld: 1, turnUp: 0.005, laterBuyShare: 0.8,
            gain: 0.012, turnDown: 0.002,
            maximumPerCoin: plan.strategy.maxPerCoinPercent / 100, maximumHeld: plan.maxHeldMultiple,
            trimFromHeldShare: 0.8, trimBelowPaid: 0.1, trimShare: 0.1, dailyTrimLoss: 0.005,
            lossLimit: plan.lossLimitPercent / 100, atLossLimit: .hold,
            feeRate: 0.00045, slippage: 0.0005, minimumOrder: 10)
    }

    /// The first bar it needs next, in seconds since 1970: at first, enough
    /// days before the start to know each coin's averages.
    var nextBar: Int {
        if let last = engine.lastTime { return last + Self.hour }
        return startHour - (engine.settings.rangeDays + 2) * 86_400
    }

    /// The bar the desk started in. Orders are decided at its close, so
    /// nothing ever fills before your Approve.
    private var startHour: Int { Self.hourStart(startedAt) }

    static func hourStart(_ date: Date) -> Int {
        Int((date.timeIntervalSince1970 / Double(hour)).rounded(.down)) * hour
    }

    /// Runs finished bars in order, then takes up what changed in the setup.
    /// A pause counts from the bar it was made in.
    mutating func run(_ bars: [String: [Int: Bar]], funding: [String: [Int: Double]], news: DeskNewsBrief = .off,
                      state: inout DeskState) throws(Engine.Problem) {
        let coins = Set(state.setup.coins)
        let times = Set(bars.values.flatMap(\.keys)).filter { $0 >= nextBar }.sorted()
        for time in times {
            if isLearning, time >= startHour {
                isLearning = false
                engine.resume()
            }
            if let pause = state.pause, Double(time + Self.hour) > pause.at.timeIntervalSince1970 { engine.pause() }
            var now: [String: Bar] = [:], rates: [String: Double] = [:]
            for (coin, all) in bars where coins.contains(coin) { now[coin] = all[time] }
            for (coin, all) in funding where coins.contains(coin) { rates[coin] = all[time] }
            let trades = try engine.add(now, funding: rates, at: time)
            guard !isLearning else { continue }
            record(trades, bitcoin: bars[Self.bitcoin]?[time]?.close, at: time, in: &state)
        }
        if !isLearning, state.pause == nil, engine.isPaused { engine.resume() }
        try engine.change(to: Self.settings(state.setup.plan))
        if !isLearning { report(news, in: &state) }
    }

    /// One bar's trades and the account at its close. Bars run twice (the app
    /// quit between its two files) are recorded once.
    private mutating func record(_ trades: [DeskEngine.Trade], bitcoin: Double?, at time: Int, in state: inout DeskState) {
        let known = Set(state.trades.map(\.id))
        let new = trades.map { trade in
            DeskState.Trade(at: Date(timeIntervalSince1970: Double(time)), coin: trade.coin, side: trade.reason.isBuy ? .buy : .sell,
                            size: trade.size, price: trade.price)
        }
        state.trades = new.filter { !known.contains($0.id) }.reversed() + state.trades

        if bitcoinStart == nil { bitcoinStart = bitcoin }
        let closed = Date(timeIntervalSince1970: Double(time + Self.hour))
        let before = state.history.last
        guard closed > before?.at ?? .distantPast else { return }
        let held = zip2(bitcoin, bitcoinStart).map { state.setup.startingBalance * $0 / $1 }
        state.history.append(.init(at: closed, value: engine.value, bitcoin: held ?? before?.bitcoin ?? state.setup.startingBalance))
        if engine.largestFall * 100 > state.account.largestFallPercent { state.account.largestFallAt = closed }
        state.account.largestFallPercent = max(state.account.largestFallPercent, engine.largestFall * 100)
        state.updatedAt = closed
    }

    private func zip2(_ a: Double?, _ b: Double?) -> (Double, Double)? {
        guard let a, let b, b > 0 else { return nil }
        return (a, b)
    }

    /// The account now, and what the bots can say from the figures alone.
    private func report(_ news: DeskNewsBrief, in state: inout DeskState) {
        state.account.value = engine.value
        state.account.highestValue = engine.highestValue
        state.positions = engine.account.holdings.sorted { $0.key < $1.key }.map { coin, holding in
            .init(coin: coin, size: holding.size, averagePrice: holding.averagePrice, price: engine.prices[coin] ?? holding.averagePrice)
        }
        if let last = state.history.last { state.bitcoinChangePercent = (last.bitcoin / state.setup.startingBalance - 1) * 100 }
        if engine.state != .running, state.status == .running {
            state.status = .paused
            state.pause = .init(by: DeskRole.lead.name, reason: DeskWords.limitReached, at: state.updatedAt)
        }
        state.lastCheck = check(state, news)
    }

    /// Worked out from the figures and the newest official headline, never by
    /// a model. The news is only told: no trade depends on it.
    private func check(_ state: DeskState, _ news: DeskNewsBrief) -> DeskState.Check {
        let share = state.maxHeld > 0 ? DeskWords.share(state.held / state.maxHeld * 100) : DeskWords.share(0)
        let holding = switch state.positions.count {
        case 0: String(localized: "Nothing held right now.")
        case 1: String(localized: "One coin held, \(share) of our most.")
        default: String(localized: "\(state.positions.count) coins held, \(share) of our most.")
        }
        let room = state.pause == nil
            ? String(localized: "Keep going: \(DeskWords.percent(state.percentToLossLimit, signed: false)) of room to the loss limit.")
            : String(localized: "New buys are paused.")
        return .init(at: state.updatedAt, notes: [
            .init(bot: DeskRole.market.name, said: holding, sources: []),
            .init(bot: DeskRole.research.name, said: news.said, sources: news.sources),
            .init(bot: DeskRole.risk.name, said: room, sources: []),
            .init(bot: DeskRole.reviewer.name, said: String(localized: "Doesn’t write reviews yet."), sources: []),
        ], messages: [
            .init(from: DeskRole.market.name, to: DeskRole.risk.name, said: holding),
        ] + (news.sources.isEmpty ? [] : [
            .init(from: DeskRole.research.name, to: DeskRole.risk.name, said: news.said),
        ]) + [
            .init(from: DeskRole.risk.name, to: DeskRole.lead.name, said: room),
        ])
    }
}

extension DeskWords {
    static let limitReached = String(localized: "The account fell to its loss limit, so this desk won’t buy again.")
}

import Foundation

/// One simulated trade.
public struct Trade: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        case firstBuy, laterBuy, gain, trim, lossLimit, delisted

        public var isBuy: Bool { self == .firstBuy || self == .laterBuy }
    }

    /// The start of the bar it filled in, in seconds since 1970.
    public var time: Int
    public var coin: String
    public var reason: Reason
    public var size: Double
    public var price: Double
    public var fee: Double
    /// What a sale gained or lost, before fees and funding; 0 for a buy.
    public var gain: Double
}

/// The desk's trading: give it each bar in order and it keeps the simulated
/// account. The rules and how a bar is simulated are in the package's README.
/// It's a value that can be saved and picked up again where it stopped.
public struct Engine: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case running
        /// The fall reached the loss limit: no more buys, ever.
        case lossLimitReached
        /// The account was worth nothing or less.
        case wipedOut
    }

    public enum Problem: Error, Equatable {
        /// These settings make no sense.
        case settings([String])
        case startingBalance
        /// A bar that isn't after the last one, or doesn't start on a bar boundary.
        case time(Int)
    }

    public private(set) var settings: Settings
    public private(set) var account: Account
    public private(set) var state = State.running
    /// No new buys while paused; everything else goes on.
    public private(set) var isPaused = false
    /// The last bar's start, in seconds since 1970.
    public private(set) var lastTime: Int?
    /// The last known price of each coin.
    public private(set) var prices: [String: Double] = [:]
    /// The most the account has been worth at a bar's close.
    public private(set) var highestValue: Double
    /// The largest fall from that, counting each bar's lowest prices.
    public private(set) var largestFall = 0.0

    /// What slippage has cost so far, already part of each trade's price.
    public private(set) var slippagePaid = 0.0

    private var tracks: [String: CoinTrack] = [:]
    private var orders: [String: Order] = [:]
    private var turns: [String: Turn] = [:]
    /// What trims have lost today.
    private var trimLoss = 0.0
    private var trimDay = 0
    /// Buys at random instead of by the rules, to compare against.
    var randomBuys: RandomBuys?

    /// Decided at a bar's close, filled on a later bar or not at all.
    private struct Order: Codable, Equatable, Sendable {
        var reason: Trade.Reason
        /// Dollars for a buy, coins for a sale.
        var amount: Double
        /// The price it rests at; nil takes the next bar's opening price.
        var price: Double?
    }

    /// Waiting for the price to turn: the lowest since a step down, or the
    /// highest since the gain was reached.
    private enum Turn: Codable, Equatable, Sendable {
        case up(lowest: Double)
        case down(highest: Double)
    }

    public init(settings: Settings, startingBalance: Double) throws(Problem) {
        let problems = settings.problems
        guard problems.isEmpty else { throw .settings(problems) }
        guard startingBalance.isFinite, startingBalance > 0 else { throw .startingBalance }
        self.settings = settings
        account = Account(startingBalance: startingBalance)
        highestValue = startingBalance
    }

    public var value: Double { account.value(at: prices) }
    /// The value at which buying stops for good.
    public var lossLimitValue: Double { highestValue * (1 - settings.lossLimit) }

    public mutating func pause() {
        isPaused = true
        orders = orders.filter { !$0.value.reason.isBuy }
    }

    public mutating func resume() { isPaused = false }

    /// Trades by other settings from the next bar's close on; the account,
    /// what's held and the averages carry on. The bar length can't change.
    public mutating func change(to new: Settings) throws(Problem) {
        guard new != settings else { return }
        var problems = new.problems
        if new.barMinutes != settings.barMinutes { problems.append("barMinutes") }
        guard problems.isEmpty else { throw .settings(problems) }
        settings = new
    }

    /// Runs one bar for every coin that has one, and returns its trades.
    /// `funding` is each coin's rate due at `time`.
    public mutating func add(_ bars: [String: Bar], funding: [String: Double] = [:], at time: Int) throws(Problem) -> [Trade] {
        guard time % (settings.barMinutes * 60) == 0, time > lastTime ?? Int.min else { throw .time(time) }
        lastTime = time
        let day = time / 86_400
        if day != trimDay { (trimDay, trimLoss) = (day, 0) }
        let bars = bars.filter(\.value.isUsable)
        let coins = bars.keys.sorted()
        for coin in coins { prices[coin] = bars[coin]!.open }

        guard state != .wipedOut else {
            for coin in coins { prices[coin] = bars[coin]!.close }
            return []
        }

        // Funding falls due as the bar opens, on what was held until then.
        for coin in coins { account.payFunding(coin, rate: funding[coin] ?? 0, price: bars[coin]!.open) }

        // At the open: orders that take the market price, sales first.
        var trades: [Trade] = []
        for coin in coins { fillSaleAtOpen(coin, bars[coin]!, time, &trades) }
        for coin in coins { fillBuy(coin, bars[coin]!, time, &trades) }

        // During the bar: the worst it could have been comes before any gain.
        // The lows may not have come together; assuming they did errs low.
        let hitLimit = checkLows(bars)
        if state != .wipedOut, !hitLimit {
            for coin in coins { fillGain(coin, bars[coin]!, time, &trades) }
        }

        for coin in coins {
            prices[coin] = bars[coin]!.close
            tracks[coin, default: CoinTrack()].add(bars[coin]!, day: day, settings: settings)
        }
        if state != .wipedOut {
            if value <= 0 { wipeOut() } else {
                highestValue = max(highestValue, value)
                noteFall(to: value)
            }
        }
        decide(coins, bars)
        return trades
    }

    /// A coin that stopped trading: what's held goes at `price`, less
    /// slippage and the fee, and the coin is forgotten.
    public mutating func delist(_ coin: String, price: Double, at time: Int) -> Trade? {
        var trades: [Trade] = []
        if let holding = account.holdings[coin] {
            sell(coin, size: holding.size, price: max(0, price) * (1 - settings.slippage), .delisted, time, &trades)
        }
        orders[coin] = nil
        turns[coin] = nil
        tracks[coin] = nil
        prices[coin] = nil
        if value <= 0 { wipeOut() } else { noteFall(to: value) }
        return trades.first
    }

    // MARK: Filling

    private mutating func fillSaleAtOpen(_ coin: String, _ bar: Bar, _ time: Int, _ trades: inout [Trade]) {
        guard let order = orders[coin], !order.reason.isBuy, order.price == nil else { return }
        orders[coin] = nil
        let price = bar.open * (1 - settings.slippage)
        var size = order.amount
        if order.reason == .trim, let holding = account.holdings[coin] {
            // The price moved since it was decided: stay in today's allowance.
            let loss = holding.averagePrice - price
            guard loss > 0 else { return }
            size = min(size, trimRoom / loss)
        }
        sell(coin, size: size, price: price, order.reason, time, &trades)
    }

    private mutating func fillBuy(_ coin: String, _ bar: Bar, _ time: Int, _ trades: inout [Trade]) {
        guard let order = orders[coin], order.reason.isBuy else { return }
        orders[coin] = nil
        guard canBuy else { return }
        let price: Double
        if let resting = order.price {
            guard bar.low < resting else { return }
            price = min(resting, bar.open)
        } else {
            price = bar.open * (1 + settings.slippage)
        }
        let dollars = min(order.amount, room(for: coin, at: price))
        guard dollars > 0, dollars >= settings.minimumOrder else { return }
        let size = dollars / price
        let fee = account.buy(coin, size: size, price: price, feeRate: settings.feeRate)
        turns[coin] = nil
        if order.price == nil { slippagePaid += size * bar.open * settings.slippage }
        trades.append(Trade(time: time, coin: coin, reason: order.reason, size: size, price: price, fee: fee, gain: 0))
    }

    private mutating func fillGain(_ coin: String, _ bar: Bar, _ time: Int, _ trades: inout [Trade]) {
        guard let order = orders[coin], order.reason == .gain, let resting = order.price, bar.high > resting else { return }
        orders[coin] = nil
        sell(coin, size: order.amount, price: max(resting, bar.open), .gain, time, &trades, slipped: false)
    }

    private mutating func sell(_ coin: String, size: Double, price: Double, _ reason: Trade.Reason, _ time: Int, _ trades: inout [Trade],
                               slipped: Bool = true) {
        guard let sale = account.sell(coin, size: size, price: price, feeRate: settings.feeRate) else { return }
        if reason == .trim { trimLoss -= sale.gain }
        if slipped { slippagePaid += sale.size * price * settings.slippage / (1 - settings.slippage) }
        if account.holdings[coin] == nil { turns[coin] = nil }
        trades.append(Trade(time: time, coin: coin, reason: reason, size: sale.size, price: price, fee: sale.fee, gain: sale.gain))
    }

    // MARK: The account's limits

    private var canBuy: Bool { state == .running && !isPaused }

    /// Dollars that may still be bought of a coin under both caps.
    private func room(for coin: String, at price: Double) -> Double {
        let worth = max(0, value)
        return max(0, min(worth * settings.maximumPerCoin - account.held(coin, at: price),
                          worth * settings.maximumHeld - account.held(at: prices)))
    }

    private var trimRoom: Double { max(0, max(0, value) * settings.dailyTrimLoss - trimLoss) }

    /// Values the account at the bar's lows. True when that reached the
    /// loss limit for the first time.
    private mutating func checkLows(_ bars: [String: Bar]) -> Bool {
        let lowest = account.value(at: prices.merging(bars.mapValues(\.low)) { $1 })
        noteFall(to: lowest)
        if lowest <= 0 {
            wipeOut()
            return true
        }
        guard state == .running, lowest <= lossLimitValue else { return false }
        state = .lossLimitReached
        return true
    }

    private mutating func noteFall(to value: Double) {
        largestFall = min(1, max(largestFall, 1 - value / highestValue))
    }

    private mutating func wipeOut() {
        account.wipeOut()
        state = .wipedOut
        largestFall = 1
        orders = [:]
        turns = [:]
    }

    // MARK: Deciding

    /// The next bar's orders, from what's known at this bar's close. Coins
    /// with no bar now keep the order they had.
    private mutating func decide(_ coins: [String], _ bars: [String: Bar]) {
        for coin in coins { orders[coin] = nil }
        if state == .running, value <= lossLimitValue { state = .lossLimitReached }
        guard state != .wipedOut else { return }

        if state == .lossLimitReached, settings.atLossLimit == .close {
            orders = account.holdings.mapValues { Order(reason: .lossLimit, amount: $0.size, price: nil) }
            return
        }
        for coin in coins {
            if let holding = account.holdings[coin] { orders[coin] = decide(holding, of: coin, bars[coin]!) }
        }
        guard canBuy else {
            orders = orders.filter { !$0.value.reason.isBuy }
            return
        }
        // First buys only as far as there are places for new coins.
        orders = orders.filter { $0.value.reason != .firstBuy }
        let places = max(0, settings.maximumCoins - account.holdings.count)
        if randomBuys != nil {
            // Any coin that trades enough, at the next bar's opening price.
            for coin in randomBuys!.pick(candidates.sorted(), upTo: places) {
                orders[coin] = Order(reason: .firstBuy, amount: max(0, value) * settings.maximumPerCoin * settings.firstBuyShare, price: nil)
            }
            return
        }
        for coin in candidates.prefix(places) {
            orders[coin] = Order(reason: .firstBuy,
                                 amount: max(0, value) * settings.maximumPerCoin * settings.firstBuyShare,
                                 price: tracks[coin]!.average * (1 - settings.firstBuyBelowAverage))
        }
    }

    /// Coins not held that trade enough, the ones that move most first.
    private var candidates: [String] {
        tracks.filter { account.holdings[$0.key] == nil && $0.value.isReady(settings) && $0.value.dailyTraded >= settings.minimumDailyTraded }
            .sorted { ($1.value.dailyRange, $0.key) < ($0.value.dailyRange, $1.key) }
            .map(\.key)
    }

    private mutating func decide(_ holding: Holding, of coin: String, _ bar: Bar) -> Order? {
        let target = sellPrice(holding)
        if settings.turnDown > 0 {
            if bar.close >= target {
                var highest = bar.close
                if case let .down(before) = turns[coin] { highest = max(before, bar.high) }
                turns[coin] = .down(highest: highest)
                if bar.close <= highest * (1 - settings.turnDown) {
                    return Order(reason: .gain, amount: holding.size, price: nil)
                }
                return nil
            }
            if case .down = turns[coin] { turns[coin] = nil }
        }
        if let trim = trim(holding, of: coin, bar) { return trim }
        if canBuy, let buy = laterBuy(holding, of: coin, bar) { return buy }
        return settings.turnDown > 0 ? nil : Order(reason: .gain, amount: holding.size, price: target)
    }

    /// The price at which selling everything leaves the gain after every cost.
    private func sellPrice(_ holding: Holding) -> Double {
        (holding.paid * (1 + settings.gain) + max(0, holding.costs)) / (holding.size * (1 - settings.feeRate))
    }

    private func heldShare(_ coin: String, _ price: Double) -> Double {
        let cap = max(0, value) * settings.maximumPerCoin
        return cap > 0 ? account.held(coin, at: price) / cap : 1
    }

    private mutating func laterBuy(_ holding: Holding, of coin: String, _ bar: Bar) -> Order? {
        if randomBuys != nil {
            return randomBuys!.later() ? laterOrder(holding, of: coin, bar) : nil
        }
        let step = settings.step * (1 + settings.stepPerRange * (tracks[coin]?.dailyRange ?? 0)
                                      + settings.stepPerHeld * heldShare(coin, bar.close))
        guard bar.close < holding.averagePrice * (1 - step) else {
            turns[coin] = nil
            return nil
        }
        var lowest = bar.low
        if case let .up(before) = turns[coin] { lowest = min(before, bar.low) }
        turns[coin] = .up(lowest: lowest)
        guard bar.close >= lowest * (1 + settings.turnUp) else { return nil }
        return laterOrder(holding, of: coin, bar)
    }

    private func laterOrder(_ holding: Holding, of coin: String, _ bar: Bar) -> Order? {
        let dollars = min(holding.paid * settings.laterBuyShare, room(for: coin, at: bar.close))
        guard dollars > 0, dollars >= settings.minimumOrder else { return nil }
        return Order(reason: .laterBuy, amount: dollars, price: nil)
    }

    private func trim(_ holding: Holding, of coin: String, _ bar: Bar) -> Order? {
        guard settings.trimShare > 0, trimRoom > 0,
              heldShare(coin, bar.close) >= settings.trimFromHeldShare,
              bar.close <= holding.averagePrice * (1 - settings.trimBelowPaid),
              let track = tracks[coin], bar.close < track.previousClose else { return nil }
        return Order(reason: .trim, amount: holding.size * settings.trimShare, price: nil)
    }
}

import Foundation

extension DeskState {
    /// Made-up figures for building the screen before the desk runs. Shown
    /// only with a "Sample data" banner, never as a desk's real state. The
    /// positions, account and chart all come from the made-up trades, so the
    /// figures on screen add up.
    static func sample(now: Date = .now) -> DeskState {
        let day = 86_400.0
        let start = now.addingTimeInterval(-21 * day)
        let prices = ["ETH": 3_352.0, "SOL": 194.2, "DOGE": 0.287]
        func trade(_ daysAgo: Double, _ side: Trade.Side, _ coin: String, _ size: Double, _ price: Double) -> Trade {
            Trade(at: now.addingTimeInterval((-daysAgo * day).rounded()), coin: coin, side: side, size: size, price: price)
        }
        let trades = [
            trade(20, .buy, "BTC", 0.15, 101_200), trade(18, .sell, "BTC", 0.15, 103_900),
            trade(17, .buy, "ETH", 4, 3_520), trade(15, .buy, "ETH", 4, 3_430), trade(12, .sell, "ETH", 8, 3_560),
            trade(14, .buy, "SOL", 60, 192), trade(13, .buy, "SOL", 60, 186), trade(10, .sell, "SOL", 120, 197),
            trade(11, .buy, "DOGE", 20_000, 0.312), trade(9, .buy, "DOGE", 22_000, 0.301),
            trade(8, .buy, "XRP", 4_000, 2.31), trade(6, .sell, "XRP", 4_000, 2.42),
            trade(7, .buy, "ETH", 4.1, 3_440), trade(5, .buy, "SOL", 80, 189), trade(4, .buy, "ETH", 4, 3_385),
            trade(2, .buy, "SOL", 85, 188), trade(0.5, .buy, "DOGE", 12_000, 0.291),
            trade(0.3, .sell, "SOL", 25, 196.8), trade(0.125, .buy, "ETH", 1.1, 3_361),
        ]
        let (buys, sells) = lots(trades)
        let positions = ["ETH", "SOL", "DOGE"].map { coin in
            let open = buys.filter { $0.trade.coin == coin && $0.left > 0 }
            let size = open.reduce(0) { $0 + $1.left }
            return Position(coin: coin, size: size, averagePrice: open.reduce(0) { $0 + $1.left * $1.trade.price } / size, price: prices[coin]!)
        }
        let balance = 100_000.0
        let value = balance + sells.values.reduce(0, +) + positions.reduce(0) { $0 + $1.gain }

        let steps = 126
        let history = (0...steps).map { step in
            let t = Double(step) / Double(steps)
            let swing = sin(.pi * t)
            func wave(_ a: Double, _ b: Double, _ c: Double) -> Double {
                (sin(t * a) + 0.6 * sin(t * b + 1) + 0.35 * sin(t * c + 2)) * swing
            }
            return Point(at: start.addingTimeInterval(Double(step) * 4 * 3600),
                         value: balance + (value - balance) * t + 1_900 * wave(15, 41, 97),
                         bitcoin: balance * (1 - 0.021 * t) + 3_100 * wave(12, 33, 88))
        }
        var (high, fall, fallAt) = (balance, 0.0, start)
        for point in history {
            high = max(high, point.value)
            let below = (high - point.value) / high * 100
            if below > fall { (fall, fallAt) = (below, point.at) }
        }

        let checked = now.addingTimeInterval(-40 * 60)
        return DeskState(
            schemaVersion: schema,
            updatedAt: checked,
            status: .running,
            pause: nil,
            setup: Setup(engineVersion: "1", settings: DeskAppetite.balanced.title,
                         coins: ["BTC", "ETH", "SOL", "XRP", "DOGE"], startingBalance: balance,
                         maxHeldMultiple: DeskAppetite.balanced.maxHeldMultiple, lossLimitPercent: DeskAppetite.balanced.lossLimitPercent,
                         checkEveryHours: 4, strategy: .balanced, startedAt: start),
            account: Account(value: value, highestValue: high, largestFallPercent: fall, largestFallAt: fallAt),
            positions: positions,
            bitcoinChangePercent: -2.1,
            lastCheck: Check(at: checked, notes: [
                Note(bot: DeskRole.market.name, said: "Prices moved within their usual range. The desk holds three coins, about 70% of what it may.", sources: []),
                Note(bot: DeskRole.research.name, said: "No news about the held coins that the pause rules name.", sources: [URL(string: "https://example.com/news")!]),
                Note(bot: DeskRole.risk.name, said: "Keep going: no pause rule applies.", sources: []),
                Note(bot: DeskRole.reviewer.name, said: "Week 3 stayed inside the setup you approved.", sources: []),
            ], messages: [
                Message(from: DeskRole.market.name, to: DeskRole.risk.name, said: "Three coins held, about 70% of our most."),
                Message(from: DeskRole.risk.name, to: DeskRole.research.name, said: "DOGE moved the most today. Any news behind it?"),
                Message(from: DeskRole.research.name, to: DeskRole.risk.name, said: "Nothing that explains it. It looks like the wider market."),
                Message(from: DeskRole.risk.name, to: DeskRole.lead.name, said: "Keep going: no pause rule applies."),
            ]),
            trades: trades.sorted { $0.at > $1.at },
            history: history)
    }
}

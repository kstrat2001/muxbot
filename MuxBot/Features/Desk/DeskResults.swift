import Foundation

/// What became of each simulated buy and sell, worked out from the trades.
extension DeskState {
    struct TradeResult: Equatable, Sendable {
        enum Outcome: Equatable, Sendable { case held, partlySold, sold }
        /// nil for a sell, which is final.
        var outcome: Outcome?
        /// Against its own price, before costs: what was sold at the price it
        /// sold for, the rest at today's.
        var gain: Double
    }

    /// One buy and how much of it is still held.
    struct Lot: Equatable, Sendable {
        var trade: Trade
        var left: Double
        var taken = 0.0
    }

    /// Every buy, oldest first. A sell takes the same share of each open buy
    /// of its coin, so the results add up to the coin's own gain.
    static func lots(_ trades: [Trade]) -> (buys: [Lot], sells: [Trade.ID: Double]) {
        var buys: [Lot] = []
        var sells: [Trade.ID: Double] = [:]
        for trade in trades.sorted(by: { $0.at < $1.at }) {
            guard trade.side == .sell else {
                buys.append(Lot(trade: trade, left: trade.size))
                continue
            }
            let open = buys.indices.filter { buys[$0].trade.coin == trade.coin && buys[$0].left > 0 }
            let held = open.reduce(0) { $0 + buys[$1].left }
            guard held > 0 else { continue }
            let share = min(1, trade.size / held)
            var gain = 0.0
            for index in open {
                let part = (trade.price - buys[index].trade.price) * buys[index].left * share
                buys[index].taken += part
                buys[index].left = share > 1 - 1e-9 ? 0 : buys[index].left * (1 - share)
                gain += part
            }
            sells[trade.id] = gain
        }
        return (buys, sells)
    }

    var tradeResults: [Trade.ID: TradeResult] {
        let (buys, sells) = Self.lots(trades)
        let prices = Dictionary(positions.map { ($0.coin, $0.price) }, uniquingKeysWith: { first, _ in first })
        var results = sells.mapValues { TradeResult(outcome: nil, gain: $0) }
        for lot in buys {
            let outcome: TradeResult.Outcome = lot.left == 0 ? .sold : lot.left < lot.trade.size ? .partlySold : .held
            // Held with no price today: nothing honest to show.
            guard let price = lot.left == 0 ? lot.trade.price : prices[lot.trade.coin] else { continue }
            results[lot.trade.id] = TradeResult(outcome: outcome, gain: lot.taken + (price - lot.trade.price) * lot.left)
        }
        return results
    }
}

extension DeskWords {
    /// "Still held", under a buy; "Bought and sold" would hide which it is.
    static func outcome(_ outcome: DeskState.TradeResult.Outcome) -> String {
        switch outcome {
        case .held: String(localized: "Still held")
        case .partlySold: String(localized: "Partly sold")
        case .sold: String(localized: "Sold")
        }
    }

    static func timeAgo(_ date: Date, now: Date = .now) -> String {
        now.timeIntervalSince(date) < 60
            ? String(localized: "just now")
            : date.formatted(.relative(presentation: .numeric, unitsStyle: .wide))
    }
}

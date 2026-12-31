import Foundation
import Testing
@testable import DeskEngine

/// One bar a day, round numbers and no costs unless a test sets them. For
/// tests only: nobody has shown these values to be any good.
private func plain(_ change: (inout Settings) -> Void = { _ in }) -> Settings {
    var settings = Settings(
        barMinutes: 1440, averageDays: 2, rangeDays: 2, minimumDailyTraded: 0, maximumCoins: 1,
        firstBuyBelowAverage: 0.1, firstBuyShare: 0.1, step: 0.1, stepPerRange: 0, stepPerHeld: 0,
        turnUp: 0.02, laterBuyShare: 1, gain: 0.1, turnDown: 0, maximumPerCoin: 1, maximumHeld: 1,
        trimFromHeldShare: 1, trimBelowPaid: 1, trimShare: 0, dailyTrimLoss: 0,
        lossLimit: 0.9, atLossLimit: .hold, feeRate: 0, slippage: 0, minimumOrder: 1)
    change(&settings)
    return settings
}

private func bar(_ open: Double, _ high: Double, _ low: Double, _ close: Double, volume: Double = 100_000) -> Bar {
    Bar(open: open, high: high, low: low, close: close, volume: volume)
}
private func flat(_ price: Double, volume: Double = 100_000) -> Bar { bar(price, price, price, price, volume: volume) }

/// Feeds days in order.
private struct Desk {
    var engine: Engine
    var day = 0

    init(_ settings: Settings, balance: Double = 10_000) throws { engine = try Engine(settings: settings, startingBalance: balance) }

    @discardableResult
    mutating func add(_ bars: [String: Bar], funding: [String: Double] = [:]) throws -> [Trade] {
        defer { day += 1 }
        return try engine.add(bars, funding: funding, at: day * 86_400)
    }
    @discardableResult
    mutating func add(_ one: Bar, funding: Double = 0) throws -> [Trade] { try add(["A": one], funding: ["A": funding]) }

    /// Three quiet days at 100, so a first buy rests at 90, then the buy:
    /// 1,000 dollars at 90.
    mutating func buyFirst() throws {
        for _ in 0..<3 { try add(flat(100)) }
        let trades = try add(bar(100, 100, 89, 95))
        #expect(trades.map(\.reason) == [.firstBuy])
        #expect(trades.first?.price == 90)
    }
}

private func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= 1e-6 * max(1, abs(a), abs(b)) }

struct EngineTests {
    @Test func aRestingBuyFillsOnlyWhenThePricePassesThroughIt() throws {
        var desk = try Desk(plain())
        for _ in 0..<3 { #expect(try desk.add(flat(100)).isEmpty) }
        var touched = desk
        #expect(try touched.add(bar(100, 100, 90, 95)).isEmpty, "a touch isn't a fill")
        #expect(try desk.add(bar(100, 100, 89.99, 95)).first?.price == 90)
        #expect(close(desk.engine.account.holdings["A"]!.paid, 1_000))
    }

    @Test func newSettingsKeepTheAccount() throws {
        var desk = try Desk(plain())
        try desk.buyFirst()
        let account = desk.engine.account
        try desk.engine.change(to: plain { $0.firstBuyShare = 0.5 })
        #expect(desk.engine.account == account)
        #expect(desk.engine.settings.firstBuyShare == 0.5)
        #expect(throws: Engine.Problem.self, "the bar length can't change") { try desk.engine.change(to: plain { $0.barMinutes = 60 }) }
    }

    @Test func nothingIsBoughtBeforeThereAreEnoughPrices() throws {
        var desk = try Desk(plain())
        try desk.add(flat(100))
        try desk.add(flat(100))
        #expect(try desk.add(bar(100, 100, 50, 60)).isEmpty)
    }

    @Test func aDecisionNeverUsesItsOwnBar() throws {
        // The bar that triggers a later buy fills at the next bar's open.
        var desk = try Desk(plain())
        try desk.buyFirst()
        #expect(try desk.add(bar(90, 90, 70, 75)).isEmpty)
        let trades = try desk.add(bar(77, 78, 76, 78))
        #expect(trades.map(\.reason) == [.laterBuy])
        #expect(trades.first?.price == 77)
    }

    @Test func aLaterBuyWaitsForATurnUpward() throws {
        var desk = try Desk(plain())
        try desk.buyFirst()
        #expect(try desk.add(bar(80, 80, 70, 70)).isEmpty)
        #expect(try desk.add(bar(70, 70, 60, 60)).isEmpty, "still falling")
        #expect(try desk.add(bar(60, 62, 60, 62)).isEmpty, "the turn is seen at this close")
        #expect(try desk.add(flat(62)).map(\.reason) == [.laterBuy])
        #expect(close(desk.engine.account.holdings["A"]!.paid, 2_000))
    }

    @Test func aWiderStepWaitsForAFurtherFall() throws {
        var near = try Desk(plain())
        var far = try Desk(plain { $0.stepPerHeld = 20 })   // a tenth held: three times the step
        try near.buyFirst()
        try far.buyFirst()
        try near.add(bar(80, 80, 70, 75))
        try far.add(bar(80, 80, 70, 75))
        #expect(try near.add(flat(75)).map(\.reason) == [.laterBuy])
        #expect(try far.add(flat(75)).isEmpty)
    }

    @Test func aSaleLeavesTheGainAfterEveryCost() throws {
        var desk = try Desk(plain { $0.feeRate = 0.01 })
        for _ in 0..<3 { try desk.add(flat(100)) }
        try desk.add(bar(100, 100, 89, 90), funding: 0.002)
        #expect(desk.engine.account.fundingPaid == 0, "bought after it fell due")
        try desk.add(flat(90), funding: 0.002)
        let trades = try desk.add(bar(90, 200, 90, 100))
        #expect(trades.map(\.reason) == [.gain])
        // 1,000 dollars bought, a tenth gained after both fees and funding.
        #expect(close(desk.engine.account.balance, 10_100))
        #expect(desk.engine.account.holdings.isEmpty)
        #expect(desk.engine.account.fundingPaid > 0)
    }

    @Test func aGainCanRunUntilItTurns() throws {
        var desk = try Desk(plain { $0.turnDown = 0.05 })
        try desk.buyFirst()   // paid 90, sells from 99
        #expect(try desk.add(bar(95, 120, 95, 120)).isEmpty, "past the gain, still rising")
        #expect(try desk.add(bar(120, 130, 120, 130)).isEmpty)
        #expect(try desk.add(bar(130, 130, 120, 120)).isEmpty, "the turn is seen at this close")
        let trades = try desk.add(flat(118))
        #expect(trades.map(\.reason) == [.gain] && trades.first?.price == 118)
    }

    @Test func noBuyCrossesACap() throws {
        var desk = try Desk(plain { $0.maximumPerCoin = 0.5; $0.maximumHeld = 0.6; $0.maximumCoins = 2
            $0.firstBuyShare = 1; $0.laterBuyShare = 10; $0.turnUp = 0 })
        for _ in 0..<3 { try desk.add(["A": flat(100), "B": flat(100)]) }
        let bought = try desk.add(["A": bar(100, 100, 89, 90), "B": bar(100, 100, 89, 90)])
        #expect(bought.count == 2)
        #expect(close(desk.engine.account.holdings["A"]!.paid, 5_000))
        // What A left of the account's cap, with A counted at the open.
        #expect(desk.engine.account.holdings["B"]!.paid <= 1_000.001)
        var price = 90.0
        for _ in 0..<8 {
            price *= 0.9
            #expect(try desk.add(["A": flat(price), "B": flat(price)]).allSatisfy { $0.coin == "B" }, "A is at its cap")
            let account = desk.engine.account
            #expect(account.holdings.values.reduce(0) { $0 + $1.paid } <= 6_000.001)
        }
    }

    @Test func aStuckPositionIsTrimmedWithinTheDaysAllowance() throws {
        // One bar an hour, so several trims fall on one day.
        var engine = try Engine(settings: plain {
            $0.barMinutes = 60; $0.averageDays = 1; $0.rangeDays = 1; $0.firstBuyShare = 1; $0.maximumPerCoin = 0.5
            $0.trimFromHeldShare = 0.8; $0.trimBelowPaid = 0.2; $0.trimShare = 0.02; $0.dailyTrimLoss = 0.01
        }, startingBalance: 10_000)
        var hour = 0
        func next(_ one: Bar) throws -> [Trade] {
            defer { hour += 1 }
            return try engine.add(["A": one], at: hour * 3600)
        }
        while hour < 48 { _ = try next(flat(100)) }
        #expect(try next(bar(100, 100, 89, 89)).count == 1)
        var trades: [Trade] = []
        for price in stride(from: 70.0, to: 50, by: -1) { trades += try next(flat(price)) }
        let trims = trades.filter { $0.reason == .trim }
        #expect(trims.count > 1 && trims.count == trades.count)
        let lost = -trims.reduce(0) { $0 + $1.gain }
        #expect(lost > 0 && lost <= 100, "at most 1 percent of the account in a day, lost \(lost)")
        #expect(engine.account.holdings["A"] != nil)
    }

    @Test func theLossLimitStopsBuyingAndClosesWhenChosen() throws {
        for choice in [Settings.AtLossLimit.hold, .close] {
            var desk = try Desk(plain { $0.firstBuyShare = 1; $0.lossLimit = 0.2; $0.atLossLimit = choice; $0.slippage = 0.01 })
            try desk.buyFirst()
            #expect(try desk.add(bar(90, 90, 70, 85)).isEmpty, "reached during the bar; nothing trades on that bar")
            #expect(desk.engine.state == .lossLimitReached)
            let next = try desk.add(flat(80))
            if choice == .close {
                #expect(next.map(\.reason) == [.lossLimit])
                #expect(close(next.first!.price, 79.2), "less slippage")
                #expect(desk.engine.account.holdings.isEmpty)
            } else {
                #expect(next.isEmpty)
                #expect(try desk.add(bar(80, 100, 80, 100)).map(\.reason) == [.gain], "still sold at its gain")
            }
            for _ in 0..<4 { #expect(try desk.add(bar(100, 100, 30, 100)).allSatisfy { !$0.reason.isBuy }) }
        }
    }

    @Test func aBarThatCouldBeEitherCountsTheLoss() throws {
        var desk = try Desk(plain { $0.firstBuyShare = 1; $0.lossLimit = 0.2 })
        try desk.buyFirst()
        #expect(try desk.add(bar(90, 200, 60, 90)).isEmpty)
        #expect(desk.engine.state == .lossLimitReached)
    }

    @Test func theLargestFallCountsTheLows() throws {
        var desk = try Desk(plain { $0.firstBuyShare = 1 })
        try desk.buyFirst()
        try desk.add(bar(95, 95, 45, 95))
        // Bought all in at 90; at 45 the account was worth half of 10,000,
        // against a high of 10,000 * 95 / 90.
        #expect(close(desk.engine.largestFall, 1 - 0.5 / (95.0 / 90)))
    }

    @Test func anAccountWorthNothingStaysAtZero() throws {
        var desk = try Desk(plain { $0.firstBuyShare = 1; $0.maximumPerCoin = 1.5; $0.maximumHeld = 1.5 })
        try desk.buyFirst()
        try desk.add(bar(90, 90, 20, 90))
        #expect(desk.engine.state == .wipedOut && desk.engine.value == 0)
        for _ in 0..<5 { #expect(try desk.add(bar(100, 200, 10, 100)).isEmpty) }
        #expect(desk.engine.value == 0 && desk.engine.largestFall == 1)
    }

    @Test func pausingStopsBuysOnlyIncludingOnesAlreadyWaiting() throws {
        var desk = try Desk(plain())
        for _ in 0..<3 { try desk.add(flat(100)) }
        desk.engine.pause()
        #expect(try desk.add(bar(100, 100, 80, 95)).isEmpty)
        desk.engine.resume()
        try desk.add(flat(100))
        #expect(try desk.add(bar(100, 100, 80, 95)).map(\.reason) == [.firstBuy])
        desk.engine.pause()
        #expect(try desk.add(bar(95, 150, 95, 100)).map(\.reason) == [.gain])
    }

    @Test func coinsThatMoveMostComeFirstAndThinOnesNever() throws {
        var desk = try Desk(plain { $0.minimumDailyTraded = 50_000 })
        for _ in 0..<3 {
            try desk.add(["calm": bar(100, 101, 99, 100), "lively": bar(100, 110, 90.5, 100), "thin": bar(100, 150, 91, 100, volume: 100)])
        }
        let dip = bar(100, 100, 50, 80)
        #expect(try desk.add(["calm": dip, "lively": dip, "thin": dip]).map(\.coin) == ["lively"])
    }

    @Test func aDelistedCoinIsSoldAtItsLastPrice() throws {
        var desk = try Desk(plain())
        try desk.buyFirst()
        let trade = desk.engine.delist("A", price: 0, at: desk.day * 86_400)
        #expect(trade?.reason == .delisted)
        #expect(close(desk.engine.value, 9_000), "all of what was paid is lost")
    }

    @Test func theBooksBalanceAndTheSamePricesGiveTheSameResult() throws {
        // A seeded random walk, saved and reopened half way.
        func walk(savingAt save: Int?) throws -> (Engine, [Trade]) {
            var seed: UInt64 = 42
            func random() -> Double {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(seed >> 33) / Double(1 << 31)
            }
            var engine = try Engine(settings: plain {
                $0.barMinutes = 60; $0.averageDays = 1; $0.rangeDays = 2; $0.maximumCoins = 2; $0.firstBuyBelowAverage = 0.01
                $0.step = 0.02; $0.stepPerRange = 0.1; $0.turnUp = 0.002; $0.gain = 0.01; $0.maximumPerCoin = 0.6; $0.maximumHeld = 1
                $0.trimFromHeldShare = 0.7; $0.trimBelowPaid = 0.05; $0.trimShare = 0.1; $0.dailyTrimLoss = 0.01
                $0.feeRate = 0.0005; $0.slippage = 0.001
            }, startingBalance: 10_000)
            var prices = ["A": 100.0, "B": 20, "C": 3]
            var trades: [Trade] = []
            for hour in 0..<3000 {
                var bars: [String: Bar] = [:]
                for coin in prices.keys.sorted() {
                    let open = prices[coin]!
                    let close = open * (1 + (random() - 0.5) * 0.03)
                    bars[coin] = bar(open, max(open, close) * (1 + random() * 0.005), min(open, close) * (1 - random() * 0.005), close)
                    prices[coin] = close
                }
                trades += try engine.add(bars, funding: ["A": 0.00001, "B": -0.00001], at: hour * 3600)
                if hour == save { engine = try JSONDecoder().decode(Engine.self, from: JSONEncoder().encode(engine)) }
            }
            return (engine, trades)
        }
        let (engine, trades) = try walk(savingAt: nil)
        #expect(Set(trades.map(\.reason)).isSuperset(of: [.firstBuy, .laterBuy, .gain, .trim]))
        let account = engine.account
        let open = account.holdings.reduce(0) { $0 + $1.value.size * (engine.prices[$1.key]! - $1.value.averagePrice) }
        #expect(close(engine.value, 10_000 + trades.reduce(0) { $0 + $1.gain - $1.fee } - account.fundingPaid + open))
        let (again, sameTrades) = try walk(savingAt: 1500)
        #expect(again == engine && sameTrades == trades)
    }

    @Test func pricesWithNoPatternEarnNothing() throws {
        // Random walks with no costs: any steady gain would mean the engine
        // sees prices it couldn't have known. Each bar is 20 small moves.
        var seed: UInt64 = 7
        var changes: [Double] = []
        for _ in 0..<300 {
            var engine = try Engine(settings: plain {
                $0.barMinutes = 60; $0.averageDays = 1; $0.rangeDays = 1; $0.firstBuyBelowAverage = 0.01; $0.firstBuyShare = 0.3
                $0.step = 0.02; $0.turnUp = 0.003; $0.gain = 0.01
            }, startingBalance: 10_000)
            var price = 100.0
            for hour in 0..<(20 * 24) {
                var one = flat(price)
                for _ in 0..<20 {
                    seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                    price *= seed >> 63 == 0 ? 1.002 : 0.998
                    one.high = max(one.high, price)
                    one.low = min(one.low, price)
                }
                one.close = price
                _ = try engine.add(["A": one], at: hour * 3600)
            }
            changes.append(engine.value / 10_000 - 1)
        }
        let mean = changes.reduce(0, +) / 300
        let spread = (changes.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / 299).squareRoot()
        #expect(spread > 0.02, "it did trade")
        #expect(abs(mean) < 3 * spread / 300.0.squareRoot(), "mean \(mean), spread \(spread)")
    }

    @Test func badSettingsAndTimesAreRefusedByName() throws {
        #expect(throws: Engine.Problem.settings(["step", "gain"])) {
            try Engine(settings: plain { $0.step = 0; $0.gain = -1 }, startingBalance: 1)
        }
        #expect(throws: Engine.Problem.startingBalance) { try Engine(settings: plain(), startingBalance: 0) }
        var engine = try Engine(settings: plain(), startingBalance: 1)
        _ = try engine.add([:], at: 86_400)
        #expect(throws: Engine.Problem.time(86_400)) { try engine.add([:], at: 86_400) }
        #expect(throws: Engine.Problem.time(90_000)) { try engine.add([:], at: 90_000) }
    }

    @Test func pricesThatCantBeRealAreSkipped() throws {
        var desk = try Desk(plain())
        try desk.buyFirst()
        #expect(try desk.add(bar(95, 90, 100, 95)).isEmpty)
        #expect(try desk.add(bar(95, .nan, 90, 95)).isEmpty)
        #expect(try desk.add(bar(0, 200, 0, 95)).isEmpty)
        #expect(desk.engine.prices["A"] == 95)
    }
}

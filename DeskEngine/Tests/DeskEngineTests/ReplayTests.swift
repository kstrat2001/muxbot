import Foundation
import Testing
@testable import DeskEngine

struct ReplayTests {
    private let settings = Settings(
        barMinutes: 60, averageDays: 1, rangeDays: 2, minimumDailyTraded: 0, maximumCoins: 2,
        firstBuyBelowAverage: 0.01, firstBuyShare: 0.2, step: 0.02, stepPerRange: 0, stepPerHeld: 0,
        turnUp: 0.002, laterBuyShare: 1, gain: 0.01, turnDown: 0, maximumPerCoin: 0.5, maximumHeld: 1,
        trimFromHeldShare: 1, trimBelowPaid: 1, trimShare: 0, dailyTrimLoss: 0,
        lossLimit: 0.9, atLossLimit: .hold, feeRate: 0, slippage: 0, minimumOrder: 1)
    private let day = 86_400

    private func history(_ bars: [String: [Int: Bar]]) -> History { History(bars: bars, funding: bars.mapValues { _ in [:] }) }

    /// Hourly prices that swing 4 percent around `price` every 12 hours.
    private func swinging(_ price: Double, days: Int) -> [Int: Bar] {
        var last = price
        return Dictionary(uniqueKeysWithValues: (0..<days * 24).map { hour in
            let close = price * (1 + 0.04 * sin(Double(hour) * .pi / 6))
            defer { last = close }
            return (hour * 3600, Bar(open: last, high: max(last, close), low: min(last, close), close: close, volume: 1000))
        })
    }

    @Test func itTradesOnlyBetweenTheDatesAndGivesTheSameReportTwice() async throws {
        let past = history(["BTC": swinging(100, days: 40), "ETH": swinging(10, days: 40)])
        let report = try await Replay.run(past, settings: settings, startingBalance: 10_000, from: 10 * day, to: 30 * day, randomRuns: 4)
        #expect(report.from == 10 * day && report.to == 30 * day - 3600)
        #expect(report.desk.change > 0, "prices that always come back are what the rules are for")
        #expect(report.trades["gain"] ?? 0 > 10)
        #expect(report.random.count == 4 && report.random.allSatisfy { $0 != report.desk })
        #expect(Set(report.desk.months.keys) == ["1970-01"])
        #expect(report.mostHeld <= 1.001)
        let again = try await Replay.run(past, settings: settings, startingBalance: 10_000, from: 10 * day, to: 30 * day, randomRuns: 4)
        #expect(again.desk == report.desk && again.random == report.random)
    }

    @Test func pricesAfterTheEndNeverMatter() async throws {
        let short = history(["BTC": swinging(100, days: 20)])
        var long = history(["BTC": swinging(100, days: 40)])
        for hour in 20 * 24..<40 * 24 { long.bars["BTC"]![hour * 3600]!.close *= 1.0001 }
        let a = try await Replay.run(short, settings: settings, startingBalance: 10_000, from: 5 * day, to: 20 * day, randomRuns: 0)
        let b = try await Replay.run(long, settings: settings, startingBalance: 10_000, from: 5 * day, to: 20 * day, randomRuns: 0)
        #expect(a.desk == b.desk && a.trades == b.trades)
        #expect(a.beatRandom == nil)
    }

    @Test func aCoinThatCollapsesAndStopsIsCounted() async throws {
        var gone = swinging(100, days: 12)
        // It falls 95 percent within a day, then never trades again.
        for hour in 11 * 24..<12 * 24 {
            let open: Double = 100 * pow(0.05, Double(hour - 264) / 24)
            let close: Double = 100 * pow(0.05, Double(hour - 263) / 24)
            gone[hour * 3600] = Bar(open: open, high: open, low: close, close: close, volume: 1000)
        }
        let past = history(["GONE": gone, "BTC": swinging(100, days: 30)])
        let report = try await Replay.run(past, settings: settings, startingBalance: 10_000, from: 5 * day, to: 30 * day, randomRuns: 0)
        #expect(report.trades["delisted"] == 1)
        #expect(report.losses < 0 && report.desk.worstDay < -0.05 && report.desk.worstDayStart == 11 * day)
        // Half in each: the one that stopped keeps its last price.
        let expected: Double = (report.holdingOne!.change - 0.95) / 2
        #expect(abs(report.holdingAll.change - expected) < 0.03)
    }

    @Test func missingPricesOrFundingStopTheRun() async throws {
        var past = history(["BTC": swinging(100, days: 20)])
        past.bars["BTC"]![50 * 3600] = nil
        await #expect(throws: Replay.Problem.gap("BTC", 49 * 3600)) {
            try await Replay.run(past, settings: settings, startingBalance: 1, from: 5 * day, to: 20 * day)
        }
        past = history(["BTC": swinging(100, days: 20)])
        past.bars["BTC"]![50 * 3600]!.low = 0
        await #expect(throws: Replay.Problem.price("BTC", 50 * 3600)) {
            try await Replay.run(past, settings: settings, startingBalance: 1, from: 5 * day, to: 20 * day)
        }
        past.funding = [:]
        await #expect(throws: Replay.Problem.noFunding("BTC")) {
            try await Replay.run(past, settings: settings, startingBalance: 1, from: 5 * day, to: 20 * day)
        }
    }

    @Test func holdingFollowsThePrice() async throws {
        var rising: [Int: Bar] = [:]
        for hour in 0..<240 {
            let open = 100 + Double(hour)
            rising[hour * 3600] = Bar(open: open, high: open + 1, low: open, close: open + 1, volume: 1)
        }
        let prices = rising
        let report = try await Replay.run(history(["BTC": prices]), settings: settings, startingBalance: 10_000, from: 0, to: 10 * day, randomRuns: 0)
        #expect(abs(report.holdingOne!.change - 2.4) < 1e-9)
        #expect(report.holdingOne!.largestFall == 0)
        await #expect(throws: Replay.Problem.noPrices) {
            try await Replay.run(history(["BTC": prices]), settings: settings, startingBalance: 1, from: 20 * day, to: 30 * day)
        }
    }
}

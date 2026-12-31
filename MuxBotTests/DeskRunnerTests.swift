import Foundation
import Testing
@testable import MuxBot

/// A desk trading on made-up prices, from the same reply the price source gives.
private struct WavyPrices: DeskPriceSource {
    var fails = false

    func bars(_ coin: String, from: Int, to: Int) async throws -> [Int: DeskBar] {
        if fails { throw URLError(.notConnectedToInternet) }
        func price(_ time: Int) -> Double {
            coin == "BTC" ? 100_000 : 3_000 * (1 + 0.04 * sin(Double(time / 3600) * 0.5))
        }
        let rows = stride(from: from, to: to, by: 3600).map { time in
            let (open, close) = (price(time), price(time + 3600))
            return #"{"t":\#(time * 1000),"T":0,"s":"X","i":"1h","n":1,"o":"\#(open)","c":"\#(close)","h":"\#(max(open, close) * 1.002)","l":"\#(min(open, close) * 0.998)","v":"1000000"}"#
        }
        return try HyperliquidPrices.bars(Data("[\(rows.joined(separator: ","))]".utf8), from: from, to: to)
    }

    func funding(_ coin: String, from: Int, to: Int) async throws -> [Int: Double] { [:] }
}

@Suite(.serialized) @MainActor
struct DeskRunnerTests {
    private let project = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_001_200)   // 20 minutes into an hour

    private func later(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    private func started(_ folder: URL? = nil) throws -> DeskStore {
        let store = DeskStore(folder: folder, canRun: true)
        var plan = DeskState.sample().setup.plan.onRealPrices
        plan.coins = ["BTC", "ETH"]
        _ = try store.approve(.start(plan), for: project, now: start)
        return store
    }

    private func state(_ store: DeskStore) throws -> DeskState { try #require(try store[project]?.get()) }

    @Test func itTradesOnlyAfterTheStart() async throws {
        let store = try started()
        await DeskRunner(store: store, prices: WavyPrices()).check(project, now: later(72))
        let state = try state(store)
        #expect(!state.trades.isEmpty)
        #expect(state.trades.allSatisfy { $0.at >= start && $0.coin == "ETH" })
        #expect(state.history.count == 73, "the start, then one for each finished hour")
        #expect(state.account.value == state.history.last?.value)
        #expect(state.bitcoinChangePercent == 0)
        #expect(!state.isBehind(now: later(72)))
    }

    @Test func catchingUpGivesTheSameDeskAsStayingOpen() async throws {
        let (slept, awake) = (try started(), try started())
        await DeskRunner(store: slept, prices: WavyPrices()).check(project, now: later(48))
        let runner = DeskRunner(store: awake, prices: WavyPrices())
        for hour in 1...48 { await runner.check(project, now: later(Double(hour))) }
        #expect(try state(slept) == state(awake))
    }

    @Test func aPausedDeskBuysNothingNew() async throws {
        let store = try started()
        let runner = DeskRunner(store: store, prices: WavyPrices())
        await runner.check(project, now: later(5))
        _ = try store.pause(project, by: "you", reason: "A look around.", now: later(5))
        await runner.check(project, now: later(60))
        #expect(try state(store).trades.allSatisfy { $0.side == .sell || $0.at < later(5) })
        #expect(try state(store).status == .paused)
    }

    @Test func itPicksUpAfterARelaunchAndKeepsAnEarlierRun() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try started(folder)
        await DeskRunner(store: store, prices: WavyPrices()).check(project, now: later(30))
        let relaunched = DeskStore(folder: folder, canRun: true)
        #expect(relaunched.startedProjects == [project])
        await DeskRunner(store: relaunched, prices: WavyPrices()).check(project, now: later(48))
        let whole = try started()
        await DeskRunner(store: whole, prices: WavyPrices()).check(project, now: later(48))
        #expect(try state(relaunched).trades == state(whole).trades)

        try relaunched.stop(project)
        #expect(relaunched.startedProjects.isEmpty)
        let plan = try state(relaunched).setup.plan
        _ = try relaunched.approve(.start(plan), for: project, now: later(49))
        #expect(relaunched.pastRuns(of: project).count == 1)
        #expect(DeskStore(folder: folder, canRun: true).pastRuns(of: project) == relaunched.pastRuns(of: project))
        #expect(try state(relaunched).trades.isEmpty)
    }

    @Test func withNoPricesItChangesNothingAndSaysSo() async throws {
        let store = try started()
        let before = try state(store)
        let runner = DeskRunner(store: store, prices: WavyPrices(fails: true))
        await runner.check(project, now: later(5))
        #expect(try state(store) == before)
        #expect(runner.problems[project] != nil)
    }

    @Test func figuresShowNoNeedlessDigits() {
        #expect(DeskWords.size(117.2178) == "117")
        #expect(DeskWords.size(0.15) == "0.15")
        #expect(DeskWords.size(727_696.4) == "727,696")
        #expect(DeskWords.price(60.3758) == "$60.38")
        #expect(DeskWords.price(0.0482) == "$0.0482")
        #expect(DeskWords.price(51_260) == "$51,260")
    }

    @Test func realPricesAreOffUnlessABuildAsks() {
        #expect(!DeskRunner.isAvailable)
        #expect(DeskControl.offered(.sample(), isSample: true, canRun: false).isEmpty)
        #expect(DeskControl.offered(.sample(), isSample: true, canRun: true) == [.start])
        #expect(DeskControl.offered(.sample(), isSample: false, canRun: true) == [.pause, .stop])
    }
}

import SwiftUI
import Testing
@testable import MuxBot

/// The desk's screen: what became of each trade, the team's messages, and
/// the screens themselves drawn for a look (MUXBOT_SHOTS).
@MainActor
struct DeskDashboardTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func trade(_ hour: Double, _ side: DeskState.Trade.Side, _ size: Double, _ price: Double, coin: String = "ETH") -> DeskState.Trade {
        .init(at: now.addingTimeInterval(hour * 3600), coin: coin, side: side, size: size, price: price)
    }

    @Test func eachBuySaysWhatBecameOfIt() throws {
        var state = DeskState.sample(now: now)
        let (first, second, sell, later) = (trade(0, .buy, 2, 100), trade(1, .buy, 2, 80), trade(2, .sell, 1, 110), trade(3, .buy, 1, 90))
        state.trades = [later, sell, second, first]
        state.positions = [.init(coin: "ETH", size: 4, averagePrice: 90, price: 95)]
        let results = state.tradeResults
        // The sell took a quarter of each buy: 0.5 at +10 and 0.5 at +30.
        #expect(results[sell.id] == .init(outcome: nil, gain: 20))
        #expect(results[first.id] == .init(outcome: .partlySold, gain: 5 - 7.5))
        #expect(results[second.id] == .init(outcome: .partlySold, gain: 15 + 22.5))
        #expect(results[later.id] == .init(outcome: .held, gain: 5))
    }

    @Test func aSoldBuyIsFinalWhateverThePriceDoesNext() throws {
        var state = DeskState.sample(now: now)
        let (buy, sell) = (trade(0, .buy, 2, 100), trade(1, .sell, 2, 130))
        state.trades = [buy, sell]
        for price in [1.0, 1_000] {
            state.positions = [.init(coin: "ETH", size: 0, averagePrice: 0, price: price)]
            #expect(state.tradeResults[buy.id] == .init(outcome: .sold, gain: 60))
        }
    }

    @Test func aHeldBuyWithNoPriceShowsNoFigure() {
        var state = DeskState.sample(now: now)
        let buy = trade(0, .buy, 2, 100)
        state.trades = [buy]
        state.positions = []
        #expect(state.tradeResults[buy.id] == nil)
    }

    @Test func theSampleAddsUp() throws {
        let state = DeskState.sample(now: now)
        let results = state.tradeResults
        let buys = state.trades.filter { $0.side == .buy }.compactMap { results[$0.id]?.gain }.reduce(0, +)
        #expect(abs(buys - state.change) < 0.01, "every buy's result adds up to the account's")
        #expect(abs(try #require(state.history.last).value - state.account.value) < 0.01)
        #expect(state.held < state.maxHeld)
        #expect(state.account.value > state.lossLimitValue)
    }

    @Test func theLastCheckPlaysInOrder() throws {
        let state = DeskState.sample(now: now)
        let steps = DeskTeamView.steps(state.lastCheck)
        #expect(steps.count == 2 + (try #require(state.lastCheck).messages.count))
        #expect(steps.last?.to == .bot(.lead))
        #expect(DeskTeamView.said(.risk, state: state, step: 0) == DeskRole.risk.idle)
        #expect(DeskTeamView.said(.risk, state: state, step: nil) == steps.last?.label)
        #expect(DeskTeamView.said(.lead, state: state, step: nil) == DeskRole.lead.idle)
        #expect(DeskTeamView.steps(nil).isEmpty)
    }

    @Test func aWireRunsBetweenFacingSides() {
        let wire = Wire(from: CGRect(x: 0, y: 0, width: 10, height: 10), to: CGRect(x: 50, y: 40, width: 10, height: 10))
        #expect(wire.point(at: 0) == CGPoint(x: 10, y: 5))
        #expect(wire.point(at: 1) == CGPoint(x: 55, y: 40), "into the top, from the row above")
        let level = Wire(from: CGRect(x: 0, y: 0, width: 10, height: 10), to: CGRect(x: 50, y: 0, width: 10, height: 10))
        #expect(level.point(at: 1) == CGPoint(x: 50, y: 5))
    }

    @Test func theReviewersWireStaysClearOfRiskWatch() {
        let risk = CGRect(x: 300, y: 90, width: 180, height: 76)
        let wire = Wire(from: CGRect(x: 90, y: 180, width: 180, height: 76), to: CGRect(x: 510, y: 90, width: 180, height: 76))
        for t in stride(from: 0.0, through: 1, by: 0.02) { #expect(!risk.contains(wire.point(at: t))) }
    }

    @Test func theQuickLookSaysWhatBecameOfEachTrade() {
        var state = DeskState.sample(now: now)
        let items = QuickLookItem.trades(state, now: now)
        #expect(items.count == QuickLookItem.limit)
        #expect(items.first?.title == "Bought ETH")
        #expect(items.first?.detail.hasPrefix("Still held, ") == true)
        state.status = .paused
        state.pause = .init(by: "Risk Watch", reason: "The news rule applies.", at: now)
        #expect(QuickLookItem.trades(state, now: now).first?.title == "Risk Watch paused buys")
    }

    @MainActor @Test func theQuickLookPutsWhatWaitsOnYouFirst() {
        let done = BotRun(task: "Make the header blue", crew: .coder)
        done.phase = .done
        done.changedFiles = ["a.css +1 −1", "b.css +1 −1"]
        #expect(QuickLookItem.item(done).detail.hasPrefix("2 files changed · "))
        let waiting = BotRun(task: "Add a footer", crew: .coder)
        #expect(QuickLookItem.item(waiting).detail.hasPrefix("Waiting for you · "))
        waiting.createdAt = done.createdAt.addingTimeInterval(-600)
        let store = TestStore.fresh()
        let bot = store.add(name: "Site", instructions: "")
        done.bot = bot
        waiting.bot = bot
        #expect(QuickLookItem.items(for: bot).map(\.title) == ["Add a footer", "Make the header blue"])
    }

    // MARK: Strategy

    private var plan: DeskPlan { DeskState.sample(now: now).setup.plan }

    @Test func aRiskAppetiteSetsEverythingButYourNote() {
        var plan = plan
        #expect(plan.appetite == .balanced)
        plan.strategy.note = "Watch for US rate decisions"
        for appetite in DeskAppetite.allCases {
            plan.apply(appetite)
            #expect(plan.appetite == appetite)
            #expect(plan.settings == appetite.title)
            #expect(plan.strategy.note == "Watch for US rate decisions")
        }
        plan.lossLimitPercent = 10
        #expect(plan.appetite == nil)
        #expect(DeskStrategyView.finished(plan).settings == "Custom")
    }

    @Test func theSettingsReachTheBots() {
        var new = plan
        new.strategy.askMovePercent = 2.5
        new.strategy.unclearNews = .pause
        new.strategy.note = "Watch for US rate decisions"
        let risk = DeskBrief.text(for: .risk, plan: new)
        #expect(risk.contains("more than 2.5% in a day"))
        #expect(risk.contains("pause new buys and ask the owner"))
        #expect(risk.contains("Watch for US rate decisions"))
        #expect(risk.contains("can’t trade, resume or change a limit"))
        #expect(DeskBrief.text(for: .research, plan: new).contains("Watch for US rate decisions"))
        #expect(DeskBrief.text(for: .market, plan: new) == DeskBrief.text(for: .market, plan: plan))
        #expect(plan.changes(to: new).map(\.title) == ["Ask about a coin that moves", "If news is unclear", "Your note to the team"])
    }

    #if os(macOS)
    @Test(arguments: [900.0, 400])
    func drawTheStrategy(_ width: Double) async throws {
        try await draw(DeskStrategyView(plan: DeskState.sample().setup.plan, isSample: true, isWide: width > 600),
                       width: width, height: 780, name: "desk-strategy-\(Int(width))")
    }

    @Test(arguments: ["running", "paused"], [900.0, 400])
    func drawTheDesk(_ kind: String, _ width: Double) async throws {
        var state = DeskState.sample()
        if kind == "paused" {
            state.status = .paused
            state.pause = .init(by: "Risk Watch", reason: "Withdrawals of SOL are stopped at an exchange, which your news rule names.", at: .now)
        }
        try await draw(DeskDashboard(state: state, isSample: true), width: width, height: 780, name: "desk-\(kind)-\(Int(width))")
    }

    @Test func drawTheTrades() async throws {
        try await draw(DeskTradesView(state: .sample()), width: 420, height: 700, name: "desk-trades")
    }

    private func draw(_ view: some View, width: Double, height: Double, name: String) async throws {
        let host = NSHostingView(rootView: view.frame(width: width, height: height).background(Color(nsColor: .windowBackgroundColor)))
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        // Never on screen: only so AppKit draws its controls.
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try withShotsDirectory { try png.write(to: $0.appendingPathComponent("\(name).png")) }
        Attachment.record(png, named: "\(name).png")
    }
    #endif
}

import Foundation
import Testing
@testable import MuxBot

/// The desk's bots as darkmux runs: what they're sent, what they may say,
/// and that no trade ever waits for or depends on them.
@Suite(.serialized) @MainActor
struct DeskAdvisorTests {
    private let project = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_001_200)
    private func later(_ hours: Double) -> Date { start.addingTimeInterval(hours * 3600) }

    private func started(_ folder: URL? = nil) throws -> DeskStore {
        let store = DeskStore(folder: folder, canRun: true)
        var plan = DeskState.sample().setup.plan.onRealPrices
        plan.coins = ["BTC", "ETH"]
        _ = try store.approve(.start(plan), for: project, now: start)
        return store
    }

    private func state(_ store: DeskStore) throws -> DeskState { try #require(try store[project]?.get()) }

    /// Answers by who is asked, and keeps what was sent.
    private final class Model {
        var sent: [String] = []
        var risk = "CARRY ON\nNothing in the news explains the move."
        var error: (any Error)?

        func answer(_ message: String) throws -> String {
            sent.append(message)
            if let error { throw error }
            if message.hasPrefix("You are Risk Watch") { return risk }
            return message.hasPrefix("You are the Reviewer") ? "Few trades so far." : "**ETH** leads the moves."
        }
    }

    private func desk(_ store: DeskStore, _ model: Model) -> DeskRunner {
        let runner = DeskRunner(store: store, prices: WavyPrices())
        runner.advisor = DeskAdvisor(store: store) { try model.answer($0) }
        return runner
    }

    @Test func theBotsReadEachCheckOnceAndChangeNoTrade() async throws {
        let (store, model) = (try started(), Model())
        model.risk = "PAUSE: The Fed decides tonight"
        let runner = desk(store, model)
        for hour in 40...43 {
            await runner.check(project, now: later(Double(hour)))
            await runner.advise(project, now: later(Double(hour)))
            await runner.advise(project, now: later(Double(hour)))
        }
        #expect(model.sent.count == 4 * 2 + 1, "two runs a check, and one review a day")
        let advice = try #require(store.advice(for: project))
        #expect(advice.calls.count == 4 && advice.calls.allSatisfy(\.wouldPause))
        #expect(advice.calls.last?.value == (try state(store)).account.value)
        #expect(try state(store).status == .running, "advice never pauses the desk")

        let alone = try started()
        await DeskRunner(store: alone, prices: WavyPrices()).check(project, now: later(43))
        #expect(try state(alone).trades == state(store).trades)
    }

    @Test func theirWordsShowInTheTeamViewOnlyForTheirOwnCheck() async throws {
        let (store, model) = (try started(), Model())
        let runner = desk(store, model)
        await runner.check(project, now: later(40))
        await runner.advise(project, now: later(40))
        let shown = try state(store).said(store.advice(for: project))
        #expect(DeskTeamView.said(.market, state: shown, step: nil) == "ETH leads the moves.")
        #expect(DeskTeamView.said(.risk, state: shown, step: nil) == "Carry on: Nothing in the news explains the move.")
        #expect(DeskTeamView.said(.reviewer, state: shown, step: nil) == "Few trades so far.")

        await runner.check(project, now: later(41))
        let next = try state(store)
        #expect(DeskTeamView.said(.risk, state: next.said(store.advice(for: project)), step: nil) == DeskTeamView.said(.risk, state: next, step: nil))
    }

    @Test func aFailedRunSaysSoAndIsTriedThreeTimesAtMost() async throws {
        let (store, model) = (try started(), Model())
        model.error = URLError(.cannotConnectToHost)
        let runner = desk(store, model)
        await runner.check(project, now: later(40))
        for minute in stride(from: 0.0, to: 60, by: 1) { await runner.advise(project, now: later(40 + minute / 60)) }
        #expect(model.sent.count == 3)
        let advisor = try #require(runner.advisor)
        #expect(advisor.problems[project]?.contains("darkmux isn't answering") == true)
        #expect(advisor.working[project] == nil)
        #expect(store.advice(for: project) == nil)

        model.error = nil
        await runner.check(project, now: later(41))
        await runner.advise(project, now: later(41))
        #expect(advisor.problems[project] == nil)
    }

    @Test func aStoppedDeskOrAnOldCheckAsksNothing() async throws {
        let (store, model) = (try started(), Model())
        let runner = desk(store, model)
        await runner.check(project, now: later(40))
        await runner.advise(project, now: later(44))
        try store.stop(project)
        await runner.advise(project, now: later(40))
        #expect(model.sent.isEmpty)
    }

    @Test func aChangeOfAdviceIsToldOnce() async throws {
        let (store, model) = (try started(), Model())
        let runner = desk(store, model)
        var told: [DeskRole] = []
        runner.advisor?.tell = { _, role, _ in told.append(role) }
        for (hour, risk) in [(40, "CARRY ON\nQuiet."), (41, "PAUSE\nA rate decision is due."), (42, "PAUSE\nStill due."), (43, "CARRY ON\nIt passed.")] {
            model.risk = risk
            await runner.check(project, now: later(Double(hour)))
            await runner.advise(project, now: later(Double(hour)))
        }
        #expect(told == [.reviewer, .risk, .risk])
    }

    @Test func riskWatchsAnswerIsReadStrictly() {
        #expect(DeskAdvice.answer("PAUSE\nThe news is unclear")?.wouldPause == true)
        #expect(DeskAdvice.answer("**CARRY ON**\nNo reason to stop.")?.reason == "No reason to stop.")
        #expect(DeskAdvice.answer("Carry on: all quiet")?.reason == "all quiet.")
        #expect(DeskAdvice.answer("I think we should wait and see.") == nil)
        #expect(DeskAdvice.answer("PAUSE") == nil, "an answer without its reason isn't shown")
        #expect(DeskAdvice.answer("") == nil)
    }

    @Test func theMessagesHoldTheFiguresAndTheSettings() throws {
        let state = DeskState.sample()
        let headline = DeskHeadline(source: .fed, title: "Rates stay the same", link: URL(string: "https://www.federalreserve.gov/x")!, at: state.updatedAt)
        let risk = DeskMessage.risk(state, moves: ["ETH": -4.25], news: [headline], market: "ETH fell most.")
        for part in ["ETH -4.2", "Rates stay the same", "ETH fell most.", "more than 3% in a day", DeskWords.money(state.account.value), "You only advise"] {
            #expect(risk.contains(part), "\(part)")
        }
        let chat = DeskMessage.chat("Why ETH?", role: .lead, name: "My desk", state: state, isSample: true, news: [], advice: nil, talk: [(true, "Hi"), (false, "Hello")])
        #expect(chat.contains("made-up example figures"))
        #expect(chat.contains("Owner: Hi\nYou: Hello\nOwner: Why ETH?"))
    }

    /// Market Analyst once held the total in coins against the one-coin limit.
    @Test func eachLimitSitsBesideItsOwnFigure() throws {
        var state = DeskState.sample()
        state.account.value = 1_000
        state.positions = [.init(coin: "ETH", size: 1, averagePrice: 200, price: 200), .init(coin: "SOL", size: 1, averagePrice: 150, price: 150)]
        let figures = DeskMessage.figures(state)
        #expect(figures.contains("All coins together: \(DeskWords.money(350)). The limit for all coins together is "))
        #expect(figures.contains("Largest single coin: ETH, \(DeskWords.share(20)) of the account. The limit for any one coin is "))
    }

    @Test func theReviewerIsToldWhatTheResultRestsOn() {
        var state = DeskState.sample()
        let at = state.updatedAt
        state.trades = [.init(at: at, coin: "SOL", side: .sell, size: 10, price: 60), .init(at: at.addingTimeInterval(-60), coin: "SOL", side: .buy, size: 10, price: 50),
                        .init(at: at.addingTimeInterval(-90), coin: "ETH", side: .buy, size: 1, price: 1_000)]
        state.positions = [.init(coin: "ETH", size: 1, averagePrice: 1_000, price: 1_025)]
        #expect(DeskMessage.byCoin(state).contains("SOL +$100, ETH +$25. Total +$125.\nSOL alone is 80% of the total."))
        #expect(DeskMessage.review(state, calls: []).contains("SOL alone is 80%"))
    }

    @Test func movesAreOverTheLastDay() {
        func bar(_ open: Double, _ close: Double) -> DeskBar { DeskBar(open: open, high: max(open, close), low: min(open, close), close: close, volume: 1) }
        let to = 1_800_000_000
        let bars = ["ETH": [to - 86_400: bar(100, 101), to - 3600: bar(104, 105)], "NEW": [to - 3600: bar(1, 2)]]
        #expect(DeskRunner.moves(bars, to: to)["ETH"].map { abs($0 - 5) < 1e-9 } == true)
        #expect(DeskRunner.moves(bars, to: to)["NEW"] == nil, "no price a day ago, no figure")
    }

    @Test func theAdviceIsKeptAndGoesWithTheDesk() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let (store, model) = (try started(folder), Model())
        let runner = desk(store, model)
        await runner.check(project, now: later(40))
        await runner.advise(project, now: later(40))
        let relaunched = DeskStore(folder: folder, canRun: true)
        #expect(relaunched.advice(for: project)?.calls.count == 1)
        relaunched.remove(project)
        #expect(relaunched.advice(for: project) == nil)
    }

    @Test func chattingWithADeskBotGoesThroughDarkmux() async throws {
        let store = TestStore.fresh()
        let desk = store.addSampleDesk()
        let brain = BotBrain()
        var sent: [String] = []
        brain.runs.advisorSource = { sent.append($0); return "It bought the dip." }
        await brain.send("Why did it buy ETH?", in: .bot(desk.id), store: store)
        #expect(sent.count == 1 && sent[0].contains("Owner: Why did it buy ETH?"))
        let thread = store.conversation(for: .bot(desk.id))
        #expect((thread.messages ?? []).contains { $0.role == .assistant && $0.content == "It bought the dip." })

        brain.runs.advisorSource = { _ in throw RunCoordinator.AdvisorError.needsNewerDarkmux }
        await brain.send("And SOL?", in: .bot(desk.id), store: store)
        #expect((thread.messages ?? []).contains { $0.content.contains("darkmux on this Mac needs an update") })
    }
}

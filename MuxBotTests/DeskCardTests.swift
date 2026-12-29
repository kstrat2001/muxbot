import Foundation
import Testing
@testable import MuxBot

/// The desk's cards: starting, resuming and changing wait for Approve and
/// are checked again then; pausing and stopping never wait.
@Suite(.serialized) @MainActor
struct DeskCardTests {
    private let project = UUID()
    private let now = Date(timeIntervalSince1970: 1_800_000_000.4)

    private func plan(_ change: (inout DeskPlan) -> Void = { _ in }) -> DeskPlan {
        var plan = DeskPlan(engineVersion: "1", settings: "Test settings", coins: ["BTC", "ETH"], startingBalance: 10_000,
                            maxHeldMultiple: 1.5, lossLimitPercent: 25, checkEveryHours: 4)
        change(&plan)
        return plan
    }

    private func desk(_ store: DeskStore) throws -> DeskState { try #require(try store[project]?.get()) }

    @Test func startingMakesAnEmptyRunningDeskOnce() throws {
        let store = DeskStore(folder: nil, canRun: true)
        _ = try store.approve(.start(plan()), for: project, now: now)
        #expect(try desk(store).status == .running)
        #expect(try desk(store).account.value == 10_000)
        #expect(try desk(store).setup.plan == plan())
        #expect(throws: DeskStore.Refusal.self) { try store.approve(.start(plan()), for: project, now: now) }
    }

    @Test func anAppThatCantRunADeskStartsNothingAndSaysSo() {
        let store = DeskStore(folder: nil, canRun: false)
        #expect(throws: DeskStore.Refusal("This Mux Bot can't run a trading desk yet, so nothing was started.")) {
            try store.approve(.start(plan()), for: project)
        }
        #expect(store[project] == nil)
    }

    @Test func aBotsPauseIsImmediateAndOnlyItsOwnResumeCardEndsIt() throws {
        let store = DeskStore(folder: nil, canRun: true)
        _ = try store.approve(.start(plan()), for: project, now: now)
        let first = try store.pause(project, by: "Risk Watch", reason: "The news rule applies.", now: now)
        #expect(try desk(store).status == .paused)
        #expect(throws: DeskStore.Refusal.self) { try store.pause(project, by: "you", reason: "Again.", now: now) }

        _ = try store.approve(.resume(first), for: project)
        #expect(try desk(store).status == .running && desk(store).pause == nil)

        _ = try store.pause(project, by: "Risk Watch", reason: "The price rule applies.", now: now)
        #expect(throws: DeskStore.Refusal.self, "an old card can't end a newer pause") { try store.approve(.resume(first), for: project) }
        #expect(try desk(store).status == .paused)
    }

    @Test func aChangeKeepsTheAccountUnlessTheBalanceChanges() throws {
        let store = DeskStore(folder: nil, canRun: true)
        _ = try store.approve(.start(plan()), for: project, now: now)
        var state = try desk(store)
        state.account.value = 9_000
        try store.save(state, for: project)
        _ = try store.pause(project, by: "Risk Watch", reason: "The news rule applies.", now: now)

        let tighter = plan { $0.lossLimitPercent = 20 }
        #expect(plan().changes(to: tighter).map(\.title) == ["Loss limit"])
        _ = try store.approve(.change(from: plan(), to: tighter), for: project, now: now)
        #expect(try desk(store).account.value == 9_000)
        #expect(try desk(store).setup.lossLimitPercent == 20)
        #expect(throws: DeskStore.Refusal.self, "made for an earlier setup") {
            try store.approve(.change(from: plan(), to: plan { $0.coins = ["BTC"] }), for: project)
        }

        var bigger = tighter
        bigger.startingBalance = 50_000
        #expect(DeskWords.approval(of: .change(from: tighter, to: bigger)).contains("starts the simulated account over"))
        _ = try store.approve(.change(from: tighter, to: bigger), for: project, now: now)
        #expect(try desk(store).account.value == 50_000)
        #expect(try desk(store).status == .paused, "a change never ends a pause")
    }

    @Test func aStoppedDeskStartsOnlyWithANewApproval() throws {
        let store = DeskStore(folder: nil, canRun: true)
        #expect(throws: DeskStore.Refusal.self) { try store.stop(project) }
        _ = try store.approve(.start(plan()), for: project, now: now)
        let pause = try store.pause(project, by: "you", reason: "A break.", now: now)
        try store.stop(project)
        #expect(throws: DeskStore.Refusal.self) { try store.approve(.resume(pause), for: project) }
        #expect(throws: DeskStore.Refusal.self) { try store.approve(.change(from: plan(), to: plan { $0.coins = ["BTC"] }), for: project) }
        _ = try store.approve(.start(plan()), for: project, now: now)
        #expect(try desk(store).status == .running)
    }

    @Test func aDeskSurvivesARelaunchAndAnUnreadableOneIsNeverWrittenOver() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desks-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DeskStore(folder: folder, canRun: true)
        _ = try store.approve(.start(plan()), for: project, now: now)
        let pause = try store.pause(project, by: "Risk Watch", reason: "The news rule applies.", now: now)

        let relaunched = DeskStore(folder: folder, canRun: true)
        #expect(try desk(relaunched) == desk(store))
        _ = try relaunched.approve(.resume(pause), for: project)

        let file = folder.appendingPathComponent("\(project.uuidString)/desk-state.json")
        try Data(#"{"schema_version": 99}"#.utf8).write(to: file)
        let newer = DeskStore(folder: folder, canRun: true)
        #expect(throws: DeskState.ReadError.newerSchema(99)) { try newer[project]?.get() }
        #expect(throws: DeskStore.Refusal.self) { try newer.approve(.start(plan()), for: project) }
        #expect(try String(contentsOf: file, encoding: .utf8) == #"{"schema_version": 99}"#)
        newer.remove(project)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func theCardsSayWhatApprovingMeansAndPromiseNothing() {
        let pause = DeskState.Pause(by: "Risk Watch", reason: "The news rule applies.", at: now)
        let start = DeskWords.approval(of: .start(plan()), botsMayPause: true)
        #expect(start.contains("every simulated trade until you stop"))
        #expect(start.contains("may pause new buys on their own. Only you can resume."))
        #expect(!DeskWords.approval(of: .start(plan()), botsMayPause: false).contains("on their own"))
        let proposals: [DeskProposal] = [.start(plan()), .resume(pause), .change(from: plan(), to: plan { $0.startingBalance = 1 })]
        for proposal in proposals {
            let words = (proposal.title + " " + DeskWords.approval(of: proposal)).lowercased()
            #expect(words.contains("simulat"))
            for banned in ["profit", "proven", "safe", "passive income", "win rate", "guarantee"] {
                #expect(!words.contains(banned), "\(banned)")
            }
        }
    }
}

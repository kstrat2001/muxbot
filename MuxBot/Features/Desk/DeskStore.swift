import Foundation
import Observation

/// Each desk's state on this Mac: one `desk-state.json` per project, in the
/// app's own container, never in the synced store (a desk runs in one place).
@MainActor @Observable
final class DeskStore {
    /// Why nothing was done, as one sentence for the thread.
    struct Refusal: Error, Equatable {
        var sentence: String
        init(_ sentence: String) { self.sentence = sentence }
    }

    @ObservationIgnored private let folder: URL?
    /// Whether this app can trade a desk. False until it can, so an approved
    /// Start never shows a desk that does nothing as running.
    @ObservationIgnored let canRun: Bool
    private var states: [UUID: Result<DeskState, DeskState.ReadError>] = [:]

    /// `nil` keeps it in memory only (tests).
    init(folder: URL?, canRun: Bool) {
        self.folder = folder
        self.canRun = canRun
        guard let folder else { return }
        let projects = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in projects {
            let file = url.appendingPathComponent("desk-state.json")
            guard let id = UUID(uuidString: url.lastPathComponent), FileManager.default.fileExists(atPath: file.path) else { continue }
            if let runs = try? Data(contentsOf: url.appendingPathComponent("past-runs.json")) {
                past[id] = try? DeskState.decoder.decode([DeskPastRun].self, from: runs)
            }
            if let said = try? Data(contentsOf: url.appendingPathComponent(Self.adviceFile)) {
                advice[id] = try? DeskState.decoder.decode(DeskAdvice.self, from: said)
            }
            guard let data = try? Data(contentsOf: file) else { states[id] = .failure(.notJSON); continue }
            do throws(DeskState.ReadError) { states[id] = .success(try DeskState.read(data)) } catch { states[id] = .failure(error) }
        }
    }

    static let shared: DeskStore = {
        if TestIsolation.isTesting { return DeskStore(folder: nil, canRun: false) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return DeskStore(folder: support.appendingPathComponent("MuxBot/desks"), canRun: DeskRunner.isAvailable)
    }()

    @ObservationIgnored private var traders: [UUID: DeskTrader] = [:]
    private var past: [UUID: [DeskPastRun]] = [:]
    private var advice: [UUID: DeskAdvice] = [:]
    private static let adviceFile = "desk-advice.json"

    /// Strategy changes tried on a project's sample figures: in memory only.
    var samplePlans: [UUID: DeskPlan] = [:]

    /// nil when this project has no desk here.
    subscript(project: UUID) -> Result<DeskState, DeskState.ReadError>? { states[project] }

    func save(_ state: DeskState, for project: UUID) throws(Refusal) {
        if let folder {
            let directory = folder.appendingPathComponent(project.uuidString)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try DeskState.encoder.encode(state).write(to: directory.appendingPathComponent("desk-state.json"), options: .atomic)
            } catch {
                throw Refusal(String(localized: "The desk couldn't be saved on this Mac, so nothing changed."))
            }
        }
        states[project] = .success(state)
    }

    /// Desks that are on, paused ones included.
    var startedProjects: [UUID] {
        states.compactMap { id, state in (try? state.get()).flatMap { $0.status == .stopped ? nil : id } }
    }

    // MARK: Its trading

    /// The desk's trading as it was left; nil before its first check. One
    /// that can't be read is never guessed at or started over on its own.
    func trader(for project: UUID) throws(Refusal) -> DeskTrader? {
        guard case let .success(state)? = states[project] else { return nil }
        if let trader = traders[project], trader.startedAt == state.setup.startedAt { return trader }
        if let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("\(project.uuidString)/desk-engine.json")),
           let trader = try? JSONDecoder().decode(DeskTrader.self, from: data), trader.schemaVersion == DeskTrader.schema,
           trader.startedAt == state.setup.startedAt {
            traders[project] = trader
            return trader
        }
        guard state.history.count <= 1 else {
            throw Refusal(String(localized: "The desk’s account couldn’t be read, so it stays as it was. Stop it to start a new one."))
        }
        return nil
    }

    func save(_ trader: DeskTrader, for project: UUID) throws(Refusal) {
        if let folder {
            do {
                try JSONEncoder().encode(trader).write(to: folder.appendingPathComponent("\(project.uuidString)/desk-engine.json"), options: .atomic)
            } catch {
                throw Refusal(String(localized: "The desk couldn't be saved on this Mac, so nothing changed."))
            }
        }
        traders[project] = trader
    }

    // MARK: What its bots said

    /// Words, not figures: one that can't be read or saved costs nothing.
    func advice(for project: UUID) -> DeskAdvice? { advice[project] }

    func save(_ new: DeskAdvice, for project: UUID) {
        advice[project] = new
        if let folder {
            try? DeskState.encoder.encode(new).write(to: folder.appendingPathComponent("\(project.uuidString)/\(Self.adviceFile)"), options: .atomic)
        }
    }

    // MARK: Earlier runs

    /// Runs that ended when you started over, newest first.
    func pastRuns(of project: UUID) -> [DeskPastRun] {
        past[project] ?? []
    }

    private func keep(_ state: DeskState, of project: UUID) {
        // Nothing to compare before its first hour.
        guard state.history.count > 1 else { return }
        let runs = [DeskPastRun(state)] + pastRuns(of: project)
        past[project] = runs
        if let folder {
            try? DeskState.encoder.encode(runs).write(to: folder.appendingPathComponent("\(project.uuidString)/past-runs.json"), options: .atomic)
        }
    }

    func remove(_ project: UUID) {
        states[project] = nil
        traders[project] = nil
        past[project] = nil
        advice[project] = nil
        if let folder { try? FileManager.default.removeItem(at: folder.appendingPathComponent(project.uuidString)) }
    }

    // MARK: What you approve

    /// Carries out an approved card, checked again now. Returns what to say.
    func approve(_ proposal: DeskProposal, for project: UUID, now: Date = .now) throws(Refusal) -> String {
        // The file keeps whole seconds.
        let now = Self.wholeSecond(now)
        switch proposal {
        case let .start(plan):
            guard canRun else { throw Refusal(String(localized: "This Mux Bot can't run a trading desk yet, so nothing was started.")) }
            let before = try state(of: project)
            if let before, before.status != .stopped {
                throw Refusal(String(localized: "The desk is already set up, so nothing was started."))
            }
            try save(.fresh(plan, now: now), for: project)
            if let before { keep(before, of: project) }
            return String(localized: "The simulated desk is on. You can stop it at any time.")
        case let .resume(pause):
            guard var state = try state(of: project), state.status == .paused, state.pause == pause else { throw Self.movedOn }
            state.status = .running
            state.pause = nil
            try save(state, for: project)
            return String(localized: "New simulated buys are on again.")
        case let .change(from, to):
            guard var state = try state(of: project), state.status != .stopped, state.setup.plan == from else { throw Self.movedOn }
            if from.startingBalance == to.startingBalance {
                state.setup = .init(to, startedAt: state.setup.startedAt)
            } else {
                // A pause outlives the change: only Resume ends it.
                let (status, pause) = (state.status, state.pause)
                keep(state, of: project)
                state = .fresh(to, now: now)
                (state.status, state.pause) = (status, pause)
            }
            try save(state, for: project)
            return String(localized: "The desk's setup is changed.")
        }
    }

    // MARK: What never waits

    /// Stops new buys at once. Returns the pause, for its Resume card.
    func pause(_ project: UUID, by: String, reason: String, now: Date = .now) throws(Refusal) -> DeskState.Pause {
        guard var state = try state(of: project), state.status == .running else {
            throw Refusal(String(localized: "The desk isn't buying, so there's nothing to pause."))
        }
        let pause = DeskState.Pause(by: by, reason: reason, at: Self.wholeSecond(now))
        state.status = .paused
        state.pause = pause
        try save(state, for: project)
        return pause
    }

    func stop(_ project: UUID) throws(Refusal) {
        guard var state = try state(of: project), state.status != .stopped else {
            throw Refusal(String(localized: "The desk isn't running, so there's nothing to stop."))
        }
        state.status = .stopped
        state.pause = nil
        try save(state, for: project)
    }

    /// An unreadable desk is never written over.
    private func state(of project: UUID) throws(Refusal) -> DeskState? {
        switch states[project] {
        case nil: return nil
        case let .success(state): return state
        case let .failure(error): throw Refusal(error.sentence + " " + String(localized: "Nothing was changed."))
        }
    }

    private static let movedOn = Refusal(String(localized: "The desk changed since I asked, so nothing was done."))

    private static func wholeSecond(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }
}

/// A run that ended, to compare strategies by.
struct DeskPastRun: Codable, Equatable, Sendable, Identifiable {
    var settings: String
    var startedAt: Date
    var endedAt: Date
    var changePercent: Double
    var bitcoinChangePercent: Double?
    var largestFallPercent: Double
    var trades: Int

    var id: Date { startedAt }

    init(_ state: DeskState) {
        settings = state.setup.settings
        startedAt = state.setup.startedAt
        endedAt = state.updatedAt
        changePercent = state.changePercent
        bitcoinChangePercent = state.bitcoinChangePercent
        largestFallPercent = state.account.largestFallPercent
        trades = state.trades.count
    }
}

extension DeskState {
    /// A desk that has just started and holds nothing.
    static func fresh(_ plan: DeskPlan, now: Date) -> DeskState {
        DeskState(schemaVersion: schema, updatedAt: now, status: .running, pause: nil,
                  setup: Setup(plan, startedAt: now),
                  account: Account(value: plan.startingBalance, highestValue: plan.startingBalance, largestFallPercent: 0, largestFallAt: nil),
                  positions: [], bitcoinChangePercent: nil, lastCheck: nil, trades: [],
                  history: [Point(at: now, value: plan.startingBalance, bitcoin: plan.startingBalance)])
    }
}

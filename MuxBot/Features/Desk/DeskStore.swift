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
            guard let data = try? Data(contentsOf: file) else { states[id] = .failure(.notJSON); continue }
            do throws(DeskState.ReadError) { states[id] = .success(try DeskState.read(data)) } catch { states[id] = .failure(error) }
        }
    }

    static let shared: DeskStore = {
        if TestIsolation.isTesting { return DeskStore(folder: nil, canRun: false) }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return DeskStore(folder: support.appendingPathComponent("MuxBot/desks"), canRun: false)
    }()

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

    func remove(_ project: UUID) {
        states[project] = nil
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
            if let existing = try state(of: project), existing.status != .stopped {
                throw Refusal(String(localized: "The desk is already set up, so nothing was started."))
            }
            try save(.fresh(plan, now: now), for: project)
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

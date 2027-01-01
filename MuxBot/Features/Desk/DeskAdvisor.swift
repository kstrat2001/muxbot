import Foundation
import Observation

/// Puts the desk's bots to work after a check: Market Analyst, then Risk
/// Watch, and once a day the Reviewer, each one a darkmux run. The trading
/// rules never wait for them and never read what they say.
@MainActor @Observable
final class DeskAdvisor {
    /// One run: the message in, the answer out.
    typealias Ask = @MainActor (String) async throws -> String

    /// Who is working for a project now.
    private(set) var working: [UUID: DeskRole] = [:]
    /// Why the bots said nothing at a project's last check, in one sentence.
    private(set) var problems: [UUID: String] = [:]
    /// Something worth a line in a bot's own thread.
    @ObservationIgnored var tell: ((_ project: UUID, _ role: DeskRole, _ text: String) -> Void)?

    @ObservationIgnored private let store: DeskStore
    @ObservationIgnored private let ask: Ask
    @ObservationIgnored private var tries: [UUID: (check: Date, count: Int, next: Date)] = [:]

    private static let maximumTries = 3
    private static let retryAfter: TimeInterval = 300
    private static let reviewEvery: TimeInterval = 86_400

    init(store: DeskStore, ask: @escaping Ask) {
        self.store = store
        self.ask = ask
    }

    /// A check they haven't read yet, and recent enough to matter: catching
    /// up after a sleep asks them about the newest hour only.
    func isDue(_ project: UUID, now: Date = .now) -> Bool {
        guard working[project] == nil, case let .success(state)? = store[project], state.status != .stopped,
              let check = state.lastCheck?.at, now.timeIntervalSince(check) < 2 * 3600, kept(project, state).calls.last?.at != check else { return false }
        guard let last = tries[project], last.check == check else { return true }
        return last.count < Self.maximumTries && now >= last.next
    }

    func work(_ project: UUID, moves: DeskMessage.Moves, news: [DeskHeadline], now: Date = .now) async {
        guard isDue(project, now: now), case let .success(state)? = store[project], let check = state.lastCheck?.at else { return }
        let count = (tries[project].flatMap { $0.check == check ? $0.count : nil } ?? 0) + 1
        tries[project] = (check, count, now.addingTimeInterval(Self.retryAfter))
        defer { working[project] = nil }
        do {
            var advice = kept(project, state)
            working[project] = .market
            let market = DeskAdvice.plain(try await ask(DeskMessage.market(state, moves: moves)))
            working[project] = .risk
            guard let answer = DeskAdvice.answer(try await ask(DeskMessage.risk(state, moves: moves, news: news, market: market))) else {
                throw Unclear()
            }
            let call = DeskAdvice.Call(at: check, wouldPause: answer.wouldPause, reason: answer.reason,
                                       value: state.account.value, bitcoin: state.history.last?.bitcoin)
            let changed = advice.calls.last?.wouldPause ?? false != call.wouldPause
            advice.market = market
            advice.calls.append(call)
            guard save(advice, project) else { return }
            problems[project] = nil
            if changed { tell?(project, .risk, call.said) }

            guard !state.trades.isEmpty, check.timeIntervalSince(advice.review?.at ?? .distantPast) >= Self.reviewEvery else { return }
            working[project] = .reviewer
            let review = DeskAdvice.Review(at: check, said: DeskAdvice.plain(try await ask(DeskMessage.review(state, calls: advice.calls)), limit: 600))
            advice.review = review
            if save(advice, project) { tell?(project, .reviewer, review.said) }
        } catch {
            problems[project] = String(localized: "The bots had nothing to say at this check. \(DarkmuxPlain.sentence(error)) The trading rules carry on without them.")
        }
    }

    private struct Unclear: LocalizedError {
        var errorDescription: String? { String(localized: "Risk Watch’s answer wasn’t clear.") }
    }

    private func kept(_ project: UUID, _ state: DeskState) -> DeskAdvice {
        store.advice(for: project).flatMap { $0.startedAt == state.setup.startedAt ? $0 : nil } ?? DeskAdvice(startedAt: state.setup.startedAt)
    }

    /// Not once you've stopped the desk or started over meanwhile.
    private func save(_ advice: DeskAdvice, _ project: UUID) -> Bool {
        guard case let .success(state)? = store[project], state.status != .stopped, state.setup.startedAt == advice.startedAt else { return false }
        store.save(advice, for: project)
        return true
    }
}

import DeskEngine
import Foundation
import Observation

/// Keeps the started desks trading, in simulation, while the app is open:
/// each finished hour's prices go through the desk's own trading code. After
/// a sleep or a quit it runs the hours it missed, with the same result.
@MainActor @Observable
final class DeskRunner {
    static let shared = DeskRunner(store: .shared, prices: isAvailable ? HyperliquidPrices() : nil, news: .shared)

    /// Real prices only in a Debug build for the Mac that asks for them
    /// (MUXBOT_DESK_REAL_PRICES in Config/Local.xcconfig). Off for everyone
    /// else until a price source an app may show to other people is settled.
    static let isAvailable: Bool = {
        #if DEBUG && os(macOS)
        return !TestIsolation.isTesting && (Bundle.main.object(forInfoDictionaryKey: "MuxBotDeskRealPrices") as? String) == "YES"
        #else
        return false
        #endif
    }()

    /// What went wrong at a project's last check, as one sentence.
    private(set) var problems: [UUID: String] = [:]

    /// The bots at work after each check, as darkmux runs.
    var advisor: DeskAdvisor?

    @ObservationIgnored private let store: DeskStore
    @ObservationIgnored private let prices: (any DeskPriceSource)?
    @ObservationIgnored private let news: DeskNews?
    @ObservationIgnored private var busy: Set<UUID> = []
    @ObservationIgnored private var retryAt: [UUID: Date] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(store: DeskStore, prices: (any DeskPriceSource)?, news: DeskNews? = nil) {
        self.news = news
        self.store = store
        self.prices = prices
    }

    /// Once per launch. A look each minute costs nothing until an hour ends.
    func start() {
        guard prices != nil, loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for project in self.store.startedProjects {
                    await self.check(project)
                    // Never waited for: the next check goes ahead without them.
                    Task { await self.advise(project) }
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func check(_ project: UUID, now: Date = .now) async {
        guard let prices, !busy.contains(project), now >= retryAt[project] ?? .distantPast,
              case let .success(state)? = store[project], state.status != .stopped else { return }
        busy.insert(project)
        defer { busy.remove(project) }
        do {
            let trader = try store.trader(for: project) ?? DeskTrader(state.setup)
            // An hour is whole a minute after it ends.
            let to = DeskTrader.hourStart(now.addingTimeInterval(-60))
            let from = trader.nextBar
            var bars: [String: [Int: DeskBar]] = [:], funding: [String: [Int: Double]] = [:]
            if from < to {
                (bars, funding) = try await Self.fetch(Set(state.setup.coins + [DeskTrader.bitcoin]), from: from, to: to, prices)
                guard bars[DeskTrader.bitcoin]?[to - DeskTrader.hour] != nil else { throw URLError(.resourceUnavailable) }
            }
            await news?.refresh(now: now)
            // You may have stopped, paused or started over meanwhile.
            guard case let .success(current)? = store[project], current.status != .stopped,
                  current.setup.startedAt == trader.startedAt else { return }
            var (next, after) = (current, trader)
            try after.run(bars, funding: funding, news: news?.brief(now: now) ?? .off, state: &next)
            if next != current { try store.save(next, for: project) }
            if after != trader { try store.save(after, for: project) }
            problems[project] = nil
        } catch let refusal as DeskStore.Refusal {
            problems[project] = refusal.sentence
        } catch is Engine.Problem {
            problems[project] = String(localized: "The desk couldn’t trade by this setup, so nothing was bought or sold.")
        } catch {
            retryAt[project] = now.addingTimeInterval(240)
            problems[project] = String(localized: "The latest prices couldn’t be loaded. The desk keeps trying and catches up.")
        }
    }

    /// Puts the bots to work on a check they haven't read.
    func advise(_ project: UUID, now: Date = .now) async {
        guard let advisor, advisor.isDue(project, now: now), case let .success(state)? = store[project], let prices else { return }
        let to = DeskTrader.hourStart(state.updatedAt)
        let bars = try? await Self.fetch(Set(state.setup.coins), from: to - 86_400, to: to, prices).0
        await advisor.work(project, moves: Self.moves(bars ?? [:], to: to), news: news?.headlines ?? [], now: now)
    }

    /// Each coin's change over the day to `to`, in percent.
    nonisolated static func moves(_ bars: [String: [Int: DeskBar]], to: Int) -> DeskMessage.Moves {
        bars.compactMapValues { its in
            guard let open = its[to - 86_400]?.open, open > 0, let close = its[to - DeskTrader.hour]?.close else { return nil }
            return (close / open - 1) * 100
        }
    }

    nonisolated private static func fetch(_ coins: Set<String>, from: Int, to: Int, _ prices: any DeskPriceSource) async throws
        -> ([String: [Int: DeskBar]], [String: [Int: Double]]) {
        try await withThrowingTaskGroup(of: (String, [Int: DeskBar], [Int: Double]).self) { group in
            for coin in coins {
                group.addTask {
                    let bars = try await prices.bars(coin, from: from, to: to)
                    return (coin, bars, try await prices.funding(coin, from: from, to: to))
                }
            }
            var bars: [String: [Int: DeskBar]] = [:], funding: [String: [Int: Double]] = [:]
            for try await (coin, its, rates) in group {
                bars[coin] = its
                funding[coin] = rates
            }
            return (bars, funding)
        }
    }
}

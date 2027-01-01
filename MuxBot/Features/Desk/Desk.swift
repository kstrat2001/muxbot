import SwiftData
import SwiftUI

/// A trading desk bot: made from the trading desk use case. Its status is
/// on the shelf above the chat bar (`DeskButton`), read-only.
enum Desk {
    static let useCaseId = "trading-desk"

    static func isDesk(_ bot: Bot) -> Bool { bot.useCaseId == useCaseId }

    /// The desk a bot works on: its own, or its project's when it's on the
    /// team. nil for every other bot, and an archived one.
    @MainActor static func desk(of bot: Bot, in store: BotStore) -> Bot? {
        guard !bot.isArchived, let lead = store.team(of: bot).first, isDesk(lead), !lead.isTeamMember else { return nil }
        return lead
    }

    /// Whether a bot may pause new buys on its own. Off: the bots only
    /// advise, and what they'd have paused is kept to judge later (Kain
    /// 2027-01-01).
    static let botsMayPause = false

    enum Shown {
        case state(DeskState, isSample: Bool)
        case unreadable(DeskState.ReadError)
    }

    /// The sample figures, with a strategy you tried on them.
    static func sample(_ plan: DeskPlan?) -> DeskState {
        var state = DeskState.sample()
        if let plan { state.setup = .init(plan, startedAt: state.setup.startedAt) }
        return state
    }

    /// What the status screen shows for this bot: its project's desk on this
    /// Mac, or sample figures (said so on screen) when it has none.
    @MainActor static func shown(for bot: Bot, in store: DeskStore = .shared) -> Shown {
        switch store[bot.projectKey] {
        case let .success(state)?: .state(state.said(store.advice(for: bot.projectKey)), isSample: false)
        case let .failure(error)?: .unreadable(error)
        case nil: .state(sample(store.samplePlans[bot.projectKey]), isSample: true)
        }
    }
}

/// What you can do to the desk from its screen.
enum DeskControl: Identifiable {
    case start, pause, resume, stop
    var id: Self { self }

    static func offered(_ state: DeskState, isSample: Bool, canRun: Bool) -> [DeskControl] {
        guard canRun else { return [] }
        if isSample { return [.start] }
        switch state.status {
        case .running: return [.pause, .stop]
        // Past its loss limit it never buys again.
        case .paused: return state.pause?.reason == DeskWords.limitReached ? [.stop] : [.resume, .stop]
        case .stopped: return [.start]
        }
    }

    var title: String {
        switch self {
        case .start: String(localized: "Start on real prices")
        case .pause: String(localized: "Pause new buys")
        case .resume: String(localized: "Resume buys")
        case .stop: String(localized: "Stop the desk")
        }
    }

    var systemImage: String {
        switch self {
        case .start, .resume: "play.fill"
        case .pause: "pause.fill"
        case .stop: "stop.fill"
        }
    }
}

extension DeskPlan {
    /// The same strategy on every coin the desk can trade, checked hourly.
    var onRealPrices: DeskPlan {
        var plan = self
        plan.engineVersion = DeskTrader.engineVersion
        plan.coins = DeskTrader.coins
        plan.checkEveryHours = 1
        return plan
    }
}

/// What the desk's screen shows for a bot: its figures, or why they can't be read.
struct DeskScreen: View {
    let bot: Bot
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router

    var body: some View {
        switch Desk.shown(for: bot) {
        case let .state(state, isSample):
            DeskDashboard(state: state, isSample: isSample, bots: BotStore(context: context).team(of: bot),
                          talkingTo: router.context.botId, problem: isSample ? nil : DeskRunner.shared.problems[bot.projectKey] ?? DeskRunner.shared.advisor?.problems[bot.projectKey],
                          working: isSample ? nil : DeskRunner.shared.advisor?.working[bot.projectKey],
                          controls: DeskControl.offered(state, isSample: isSample, canRun: DeskStore.shared.canRun),
                          pastRuns: DeskStore.shared.pastRuns(of: bot.projectKey)) { member in
                router.showDeskSheet = false
                router.navigate(to: .bot(member.id))
            } change: { plan in
                change(to: plan, from: state, isSample: isSample)
            } control: { control in
                carryOut(control, state)
            }
        case let .unreadable(error):
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(error.sentence).font(AppFont.body())
                TechnicalDetails(text: error.details)
            }
            .padding(Spacing.lg)
        }
    }

    /// A real desk's change waits on a card in its thread; the sample's is
    /// tried at once, since nothing runs by it.
    private func change(to plan: DeskPlan, from state: DeskState, isSample: Bool) {
        if isSample {
            DeskStore.shared.samplePlans[bot.projectKey] = plan
        } else {
            propose(state.status == .stopped ? .start(plan) : .change(from: state.setup.plan, to: plan))
        }
    }

    /// The card waits in the project's own thread, which opens.
    private func propose(_ proposal: DeskProposal) {
        BotStore(context: context).proposeAction(.desk(proposal), in: .bot(bot.projectKey))
        router.showDeskSheet = false
        router.navigate(to: .bot(bot.projectKey))
    }

    /// Starting and resuming wait on a card; pausing and stopping never do.
    private func carryOut(_ control: DeskControl, _ state: DeskState) {
        let project = bot.projectKey
        let note: String
        do throws(DeskStore.Refusal) {
            switch control {
            case .start:
                return propose(.start(state.setup.plan.onRealPrices))
            case .resume:
                if let pause = state.pause { propose(.resume(pause)) }
                return
            case .pause:
                _ = try DeskStore.shared.pause(project, by: "you", reason: String(localized: "You asked to."))
                note = String(localized: "New simulated buys are paused.")
            case .stop:
                try DeskStore.shared.stop(project)
                note = String(localized: "The simulated desk is stopped.")
            }
        } catch { note = error.sentence }
        let store = BotStore(context: context)
        store.append(.system, note, to: store.conversation(for: .bot(project)))
    }
}

/// The shelf's Desk button. On the Mac it shows or hides the desk beside
/// the chat; on iPhone and iPad it opens the desk on its own screen.
struct DeskButton: View {
    let bot: Bot
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var router = router
        #if os(macOS)
        Toggle("Desk", systemImage: "chart.line.uptrend.xyaxis", isOn: $router.showDesk)
            .toggleStyle(.button)
            .help(router.showDesk ? "Hide the trading desk" : "Show the trading desk (simulated)")
        #else
        Button("Desk", systemImage: "chart.line.uptrend.xyaxis") { router.showDeskSheet = true }
            .buttonStyle(.bordered)
            .sheet(isPresented: $router.showDeskSheet) {
                NavigationStack {
                    DeskScreen(bot: bot)
                        .navigationTitle(bot.name)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { router.showDeskSheet = false } }
                        }
                }
            }
        #endif
    }
}

/// A bot's thread and, for a trading desk's team on the Mac, the desk beside
/// it. The desk stays as it is while you go from one of its bots to another:
/// only the chat changes.
struct DeskSplit: View {
    let botId: UUID

    #if os(macOS)
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Environment(BotBrain.self) private var brain
    @Query private var bots: [Bot]

    private var bot: Bot? { bots.first { $0.id == botId } }
    private var desk: Bot? { bot.flatMap { Desk.desk(of: $0, in: BotStore(context: context)) } }

    /// A site preview takes the desk's place while it's open.
    private var showsPreview: Bool {
        guard router.showPreview, let bot else { return false }
        return brain.runs.previewURL(for: bot) != nil || brain.runs.livePreviews[bot.id] != nil
    }

    var body: some View {
        if let desk, let bot {
            let showsDesk = router.showDesk && !showsPreview
            // The chat keeps its place in the split, so showing or hiding
            // the desk never rebuilds it.
            HSplitView {
                if showsDesk {
                    DeskScreen(bot: desk).id(desk.id)
                        .frame(minWidth: 380, idealWidth: 860, maxWidth: .infinity, maxHeight: .infinity)
                        .layoutPriority(1)   // a wide window's room goes to the desk
                }
                VStack(spacing: 0) {
                    if showsDesk { chatHeader(bot) }
                    BotThreadView(context: .bot(botId)).id(botId)
                }
                .frame(minWidth: showsDesk ? 340 : 300, idealWidth: showsDesk ? 340 : 900, maxWidth: showsDesk ? 700 : .infinity, maxHeight: .infinity)
            }
        } else {
            BotThreadView(context: .bot(botId)).id(botId)
        }
    }

    /// Who the chat beside the desk is with.
    private func chatHeader(_ bot: Bot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.sm) {
                BotAvatarView(look: bot.look, mood: AvatarMood(NeedsYou.shownState(bot)), size: 28, blinkId: bot.id)
                Text(bot.name).font(AppFont.headline()).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            Divider()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
    #else
    var body: some View { BotThreadView(context: .bot(botId)).id(botId) }
    #endif
}

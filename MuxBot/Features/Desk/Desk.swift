import SwiftUI

/// A trading desk bot: made from the trading desk use case. Its status is
/// on the shelf above the chat bar (`DeskButton`), read-only.
enum Desk {
    static let useCaseId = "trading-desk"

    static func isDesk(_ bot: Bot) -> Bool { bot.useCaseId == useCaseId }

    /// A bot may pause new buys at once; only you can resume. False makes
    /// the bots ask first.
    static let botsMayPause = true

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
        case let .success(state)?: .state(state, isSample: false)
        case let .failure(error)?: .unreadable(error)
        case nil: .state(sample(store.samplePlans[bot.projectKey]), isSample: true)
        }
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
            DeskDashboard(state: state, isSample: isSample, bots: BotStore(context: context).team(of: bot)) { member in
                router.showDeskSheet = false
                router.navigate(to: .bot(member.id))
            } change: { plan in
                change(to: plan, from: state, isSample: isSample)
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
            let store = BotStore(context: context)
            store.proposeAction(.desk(.change(from: state.setup.plan, to: plan)), in: .bot(bot.projectKey))
            router.showDeskSheet = false
        }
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

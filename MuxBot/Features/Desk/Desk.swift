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

    /// What the status screen shows for this bot: its project's desk on this
    /// Mac, or sample figures (said so on screen) when it has none.
    @MainActor static func shown(for bot: Bot, in store: DeskStore = .shared) -> Shown {
        switch store[bot.projectKey] {
        case let .success(state)?: .state(state, isSample: false)
        case let .failure(error)?: .unreadable(error)
        case nil: .state(.sample(), isSample: true)
        }
    }
}

/// The shelf's Desk button: the desk's status in a sheet.
struct DeskButton: View {
    let bot: Bot
    @State private var showing = false

    var body: some View {
        Button("Desk", systemImage: "chart.line.uptrend.xyaxis") { showing = true }
            .buttonStyle(.bordered)
            .help("The trading desk's status (simulated)")
            .sheet(isPresented: $showing) {
                NavigationStack {
                    status
                        .navigationTitle(bot.name)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 560)
                #endif
            }
    }

    @ViewBuilder private var status: some View {
        switch Desk.shown(for: bot) {
        case let .state(state, isSample): DeskStatusView(state: state, isSample: isSample)
        case let .unreadable(error):
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(error.sentence).font(AppFont.body())
                TechnicalDetails(text: error.details)
            }
            .padding(Spacing.lg)
        }
    }
}

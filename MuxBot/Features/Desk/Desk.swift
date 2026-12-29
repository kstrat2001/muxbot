import SwiftUI

/// A trading desk bot: made from the trading desk use case. Its status is
/// on the shelf above the chat bar (`DeskButton`), read-only.
enum Desk {
    static let useCaseId = "trading-desk"

    static func isDesk(_ bot: Bot) -> Bool { bot.useCaseId == useCaseId }

    /// What the status screen shows for this bot, and whether it's sample
    /// figures. Until the desk's own state is read from this Mac, it's the
    /// sample, said so on screen.
    @MainActor static func state(for bot: Bot, now: Date = .now) -> (state: DeskState, isSample: Bool) {
        (.sample(now: now), true)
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
                let shown = Desk.state(for: bot)
                NavigationStack {
                    DeskStatusView(state: shown.state, isSample: shown.isSample)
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
}

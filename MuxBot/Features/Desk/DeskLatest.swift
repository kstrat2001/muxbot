import SwiftUI

extension Desk {
    /// Under the desk's name in the sidebar.
    @MainActor static func line(for bot: Bot) -> String? {
        guard isDesk(bot), !bot.isTeamMember, case let .state(state, isSample) = shown(for: bot) else { return nil }
        if isSample { return String(localized: "Sample data") }
        return state.status == .running
            ? String(localized: "\(DeskWords.money(state.account.value)), simulated")
            : DeskWords.title(state)
    }
}

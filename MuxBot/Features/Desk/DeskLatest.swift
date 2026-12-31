import SwiftUI

/// The desk's newest events, for the sidebar: trades with what became of
/// them, and a pause that's still on.
struct DeskEvent: Identifiable, Equatable {
    enum Kind: Equatable { case bought, sold, paused }
    var id: String
    var kind: Kind
    var title: String
    /// "Still held, -$58", nil when there's no figure to show.
    var detail: String?
    var at: Date

    static func latest(_ state: DeskState, limit: Int = 5) -> [DeskEvent] {
        let results = state.tradeResults
        var events = state.trades.map { trade in
            let result = results[trade.id]
            let gain = result.map { DeskWords.signedMoney($0.gain) }
            let detail = result?.outcome.flatMap { outcome in gain.map { "\(DeskWords.outcome(outcome)), \($0)" } } ?? gain
            return DeskEvent(id: trade.id, kind: trade.side == .buy ? .bought : .sold,
                             title: trade.side == .buy ? String(localized: "Bought \(trade.coin)") : String(localized: "Sold \(trade.coin)"),
                             detail: detail, at: trade.at)
        }
        if state.status == .paused, let pause = state.pause {
            events.append(DeskEvent(id: "pause", kind: .paused, title: String(localized: "\(DeskWords.who(pause)) paused buys"), detail: nil, at: pause.at))
        }
        return Array(events.sorted { $0.at > $1.at }.prefix(limit))
    }
}

/// One event in the sidebar.
struct DeskEventRow: View {
    let event: DeskEvent

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: icon).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.title).font(AppFont.footnote(.semibold)).lineLimit(1)
                if let detail = event.detail { Text(detail).font(AppFont.caption()).monospacedDigit().lineLimit(1) }
                Text(DeskWords.timeAgo(event.at)).font(AppFont.caption()).foregroundStyle(Color.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var icon: String {
        switch event.kind {
        case .bought: "arrow.down.circle"
        case .sold: "arrow.up.circle"
        case .paused: "pause.circle.fill"
        }
    }

    private var tint: Color { event.kind == .paused ? .brandRed : .secondaryText }
}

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

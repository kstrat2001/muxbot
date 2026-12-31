import SwiftUI

/// A bot's quick look: what opens under its row in the sidebar. What waits on
/// you and what's running come first, then the newest finished work, or the
/// newest trades for a trading desk. A project's quick look also opens its team.
struct QuickLookItem: Identifiable, Equatable {
    enum Icon: Equatable { case status(StatusKind), bought, sold, paused }
    enum Target: Equatable { case run(UUID), desk }
    var id: String
    var icon: Icon
    var title: String
    var detail: String
    var target: Target

    static let limit = 3

    @MainActor static func items(for bot: Bot, now: Date = .now) -> [QuickLookItem] {
        let runs = (bot.runs ?? []).sorted { $0.createdAt > $1.createdAt }
        let open = runs.filter { NeedsYou.isWaiting($0) } + runs.filter { $0.phase.isActive }
        if Desk.isDesk(bot), !bot.isTeamMember, case let .state(state, _) = Desk.shown(for: bot), !state.trades.isEmpty {
            return Array(open.prefix(limit)).map { item($0, now: now) } + trades(state, now: now)
        }
        let finished = runs.filter { run in !open.contains { $0.id == run.id } }
        return (open + finished).prefix(limit).map { item($0, now: now) }
    }

    /// The desk's newest trades and what became of them, and a pause that's still on.
    static func trades(_ state: DeskState, now: Date = .now) -> [QuickLookItem] {
        let results = state.tradeResults
        var items = state.trades.sorted { $0.at > $1.at }.prefix(limit).map { trade in
            let result = results[trade.id]
            let parts = [result?.outcome.map(DeskWords.outcome), result.map { DeskWords.signedMoney($0.gain) }].compactMap(\.self)
            return QuickLookItem(id: trade.id, icon: trade.side == .buy ? .bought : .sold,
                                 title: trade.side == .buy ? String(localized: "Bought \(trade.coin)") : String(localized: "Sold \(trade.coin)"),
                                 detail: line(parts.joined(separator: ", "), trade.at, now), target: .desk)
        }
        if state.status == .paused, let pause = state.pause {
            items.insert(QuickLookItem(id: "pause", icon: .paused, title: String(localized: "\(DeskWords.who(pause)) paused buys"),
                                       detail: DeskWords.timeAgo(pause.at, now: now), target: .desk), at: 0)
        }
        return items
    }

    @MainActor static func item(_ run: BotRun, now: Date = .now) -> QuickLookItem {
        let kind = ActivityRow.kind(of: run)
        let what = switch run.phase {
        case _ where kind == .needsYou: String(localized: "Waiting for you")
        case .running: String(localized: "Running")
        case .failed: String(localized: "Didn’t finish")
        case .canceled: String(localized: "Canceled")
        case .discarded: String(localized: "Undone")
        default: run.changedFiles.isEmpty ? String(localized: "Done")
            : run.changedFiles.count == 1 ? String(localized: "1 file changed") : String(localized: "\(run.changedFiles.count) files changed")
        }
        return QuickLookItem(id: run.id.uuidString, icon: .status(kind), title: run.task,
                             detail: line(what, run.finishedAt ?? run.startedAt ?? run.createdAt, now), target: .run(run.id))
    }

    private static func line(_ what: String, _ at: Date, _ now: Date) -> String {
        what.isEmpty ? DeskWords.timeAgo(at, now: now) : "\(what) · \(DeskWords.timeAgo(at, now: now))"
    }
}

/// One line of a quick look.
struct QuickLookRow: View {
    let item: QuickLookItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            icon.font(AppFont.footnote()).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(AppFont.footnote(.semibold))
                Text(item.detail).font(AppFont.caption()).foregroundStyle(Color.secondaryText).monospacedDigit().minimumScaleFactor(0.8)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .help(item.title)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var icon: some View {
        switch item.icon {
        case let .status(kind): StatusBadge(kind: kind)
        case .bought: Image(systemName: "arrow.down.circle").foregroundStyle(Color.secondaryText).accessibilityHidden(true)
        case .sold: Image(systemName: "arrow.up.circle").foregroundStyle(Color.secondaryText).accessibilityHidden(true)
        case .paused: Image(systemName: "pause.circle.fill").foregroundStyle(Color.brandRed).accessibilityHidden(true)
        }
    }
}

/// The arrow on a bot's row that opens and closes its quick look, with "+4"
/// while a team is folded under it.
struct QuickLookArrow: View {
    let name: String
    let folded: Int
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Spacing.xs) {
                if folded > 0 { Text("+\(folded)").font(AppFont.caption(.semibold)).monospacedDigit() }
                Image(systemName: "chevron.right")
                    .font(AppFont.caption(.semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(isOpen ? "Close the quick look" : "Quick look")
        .accessibilityLabel(isOpen ? "Close \(name)’s quick look" : "Quick look at \(name)")
    }
}

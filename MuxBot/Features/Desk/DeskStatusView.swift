import SwiftUI

/// The trading desk's status: read-only, like Activity. Every money figure
/// says it's simulated, and the losses (the open loss, the largest fall,
/// the distance to the loss limit) are as large on screen as the gain,
/// since most of this kind of trading wins small and loses rarely and big.
struct DeskStatusView: View {
    let state: DeskState
    /// Sample figures: a banner says so above everything else.
    var isSample = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                if isSample {
                    Label("Sample data. This isn't a real desk.", systemImage: "eye")
                        .font(AppFont.footnote(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(Spacing.sm)
                        .background(Color.brandOrange.opacity(0.18), in: RoundedRectangle(cornerRadius: CornerRadius.sm))
                }
                header
                account
                exposure
                if let check = state.lastCheck { checkNotes(check) }
                trades
                Text(DeskWords.riskNotice)
                    .font(AppFont.footnote())
                    .foregroundStyle(Color.secondaryText)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Status

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                StatusBadge(kind: DeskWords.kind(state))
                Text("Trading desk").font(AppFont.title2())
                SimulatedTag()
                Spacer()
            }
            if let sentence = DeskWords.statusSentence(state) {
                Text(sentence).font(AppFont.body())
            }
            Text("\(state.setup.settings) · \(state.setup.coins.joined(separator: ", ")) · checked every \(DeskWords.hours(state.setup.checkEveryHours))")
                .font(AppFont.footnote())
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: Account

    private var account: some View {
        CardView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(title: "Simulated account")
                Grid(alignment: .leading, horizontalSpacing: Spacing.xl, verticalSpacing: Spacing.md) {
                    GridRow {
                        Figure(title: "Worth now", value: DeskWords.money(state.account.value),
                               detail: "Started at \(DeskWords.money(state.setup.startingBalance))")
                        Figure(title: "Since the start", value: DeskWords.signedMoney(state.change),
                               detail: DeskWords.signedPercent(state.changePercent), tone: DeskWords.tone(state.change))
                    }
                    GridRow {
                        Figure(title: "Largest fall so far", value: DeskWords.percent(-state.account.largestFallPercent),
                               detail: state.account.largestFallAt.map { "Lowest \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "",
                               tone: state.account.largestFallPercent > 0 ? .loss : .neutral)
                        Figure(title: "Can still fall before the loss limit", value: DeskWords.percent(state.percentToLossLimit, signed: false),
                               detail: "New buys stop at \(DeskWords.money(state.lossLimitValue))",
                               tone: state.percentToLossLimit < state.setup.lossLimitPercent / 3 ? .loss : .neutral)
                    }
                }
                if let bitcoin = state.bitcoinChangePercent {
                    Text("Holding Bitcoin over the same dates: \(DeskWords.signedPercent(bitcoin)).")
                        .font(AppFont.footnote())
                        .foregroundStyle(Color.secondaryText)
                }
            }
        }
    }

    // MARK: Exposure

    private var exposure: some View {
        CardView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(title: "Held now", count: state.positions.count)
                ProgressView(value: min(state.held, state.maxHeld), total: max(state.maxHeld, 1)) {
                    Text("\(DeskWords.money(state.held)) of the most it may hold, \(DeskWords.money(state.maxHeld))")
                        .font(AppFont.footnote())
                }
                .tint(state.held > state.maxHeld * 0.8 ? Color.brandOrange : Color.brandBlue)
                Text("Open gain or loss: \(DeskWords.signedMoney(state.openGain)) (simulated, not yet taken)")
                    .font(AppFont.body(.semibold))
                    .foregroundStyle(DeskWords.tone(state.openGain).color)
                ForEach(state.positions) { position in
                    HStack(alignment: .firstTextBaseline) {
                        Text(position.coin).font(AppFont.body(.semibold)).frame(minWidth: 56, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(DeskWords.number(position.size)) at \(DeskWords.price(position.averagePrice)) average")
                            Text("Now \(DeskWords.price(position.price)) · \(DeskWords.money(position.held)) held")
                                .foregroundStyle(Color.secondaryText)
                        }
                        .font(AppFont.footnote())
                        Spacer()
                        Text(DeskWords.signedMoney(position.gain))
                            .font(AppFont.body())
                            .foregroundStyle(DeskWords.tone(position.gain).color)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Checks

    private func checkNotes(_ check: DeskState.Check) -> some View {
        CardView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                SectionHeader(title: "Last check")
                Text(check.at.formatted(.relative(presentation: .named)))
                    .font(AppFont.footnote())
                    .foregroundStyle(Color.secondaryText)
                ForEach(check.notes) { note in
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(note.bot).font(AppFont.subheadline(.semibold))
                        Text(note.said).font(AppFont.body())
                        ForEach(note.sources, id: \.self) { source in
                            Link(source.host() ?? source.absoluteString, destination: source)
                                .font(AppFont.footnote())
                        }
                    }
                }
            }
        }
    }

    // MARK: Trades

    /// Dozens a day: behind a tap, never a card or a notification each.
    private var trades: some View {
        DisclosureGroup("\(state.trades.count) simulated trades") {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(state.trades.sorted { $0.at > $1.at }) { trade in
                    HStack {
                        Text(trade.side == .buy ? "Bought" : "Sold")
                        Text("\(DeskWords.number(trade.size)) \(trade.coin) at \(DeskWords.price(trade.price))")
                        Spacer()
                        Text(trade.at.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(Color.secondaryText)
                    }
                    .font(AppFont.footnote())
                }
            }
            .padding(.top, Spacing.sm)
        }
        .font(AppFont.body())
    }
}

/// "Simulated", next to the title and every money figure's heading.
struct SimulatedTag: View {
    var body: some View {
        Text("Simulated")
            .font(AppFont.caption(.semibold))
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, 2)
            .background(Color.secondaryText.opacity(0.15), in: Capsule())
    }
}

/// One figure: its heading, the number, and a line under it. A loss is as
/// large as a gain.
private struct Figure: View {
    let title: String
    let value: String
    var detail: String = ""
    var tone: DeskWords.Tone = .neutral

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            Text(value).font(AppFont.title2()).foregroundStyle(tone.color).monospacedDigit()
            if !detail.isEmpty {
                Text(detail).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), simulated: \(value). \(detail)")
    }
}

/// The desk's words and numbers, kept apart from the view so tests can read them.
enum DeskWords {
    enum Tone {
        case gain, loss, neutral
        var color: Color {
            switch self {
            case .gain: .accentText
            case .loss: .brandRed
            case .neutral: .primary
            }
        }
    }

    static let riskNotice = "Every trade here is simulated: no real money is used and no order is placed. Simulated results leave out costs a real account pays and don't predict future results. This isn't financial advice, and any real trade you make is your own responsibility."

    static func tone(_ amount: Double) -> Tone { amount > 0 ? .gain : amount < 0 ? .loss : .neutral }

    static func kind(_ state: DeskState, now: Date = .now) -> StatusKind {
        if state.isBehind(now: now) { return .failed }
        switch state.status {
        case .running: return .running
        case .paused: return .needsYou
        case .stopped: return .idle
        }
    }

    /// One sentence when the desk isn't simply running.
    static func statusSentence(_ state: DeskState, now: Date = .now) -> String? {
        if state.isBehind(now: now) {
            let age = state.updatedAt.formatted(.relative(presentation: .named, unitsStyle: .wide))
            return "The desk is behind: its prices were last updated \(age). It may have been asleep."
        }
        switch state.status {
        case .running:
            return nil
        case .paused:
            guard let pause = state.pause else { return "New buys are paused." }
            return "New buys are paused. \(who(pause)) paused them: \(pause.reason) Resuming needs your Approve."
        case .stopped:
            return "The desk is stopped. Nothing is bought or sold."
        }
    }

    static func who(_ pause: DeskState.Pause) -> String {
        pause.by.lowercased() == "you" ? "You" : pause.by
    }

    static func hours(_ value: Double) -> String {
        value == 1 ? "hour" : "\(number(value)) hours"
    }

    static func money(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(0)))
    }

    static func signedMoney(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(0)).sign(strategy: .always(showZero: false)))
    }

    static func price(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.significantDigits(2...6)))
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)))
    }

    static func percent(_ value: Double, signed: Bool = true) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(1))
        return (value / 100).formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style)
    }

    static func signedPercent(_ value: Double) -> String { percent(value) }
}

#Preview("Running") {
    DeskStatusView(state: .sample(), isSample: true)
}

#Preview("Paused") {
    var state = DeskState.sample()
    state.status = .paused
    state.pause = .init(by: "Risk Watch", reason: "The pause rule on exchange news applies to two held coins.", at: .now)
    return DeskStatusView(state: state, isSample: true)
}

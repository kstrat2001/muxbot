import Charts
import SwiftUI

/// The trading desk on one screen: the simulated account, what it holds and
/// the team at work. Read-only. Every money figure says it's simulated, and
/// the losses (the open loss, the largest fall, the room to the loss limit)
/// are as large as the gain, since most of this kind of trading wins small
/// and loses rarely and big.
struct DeskDashboard: View {
    let state: DeskState
    /// Sample figures: a tag says so beside the title.
    var isSample = false
    var bots: [Bot] = []
    /// The bot the chat is with, outlined in the team.
    var talkingTo: UUID?
    /// What went wrong at the last check, in one sentence.
    var problem: String?
    var controls: [DeskControl] = []
    var pastRuns: [DeskPastRun] = []
    var openBot: (Bot) -> Void = { _ in }
    /// A new strategy you want: a card to approve, or tried on the sample.
    var change: (DeskPlan) -> Void = { _ in }
    var control: (DeskControl) -> Void = { _ in }

    @State private var confirmsStop = false
    @State private var width: CGFloat = 0
    @State private var section = Section.account
    @State private var showingStrategy = false

    enum Section: CaseIterable, Identifiable {
        case account, coins, team
        var id: Self { self }
        var title: String {
            switch self {
            case .account: String(localized: "Account")
            case .coins: String(localized: "Coins")
            case .team: String(localized: "Team")
            }
        }
    }

    /// The narrowest that fits the whole desk side by side.
    static let wideWidth: CGFloat = 660

    var body: some View {
        Group {
            if showingStrategy {
                DeskStrategyView(plan: state.setup.plan, isSample: isSample, isWide: width >= Self.wideWidth, bots: bots, pastRuns: pastRuns, change: change) {
                    showingStrategy = false
                }
            } else if width >= Self.wideWidth {
                // A tall window lists the latest trades under the team,
                // as many as fit; a shorter one keeps them beside the chart.
                ViewThatFits(in: .vertical) {
                    ForEach([14, 11, 8, 6, 4], id: \.self) { tall(trades: $0) }
                    wide
                    ScrollView { wide }
                }
            } else {
                compact
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var wide: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header(isWide: true)
            DeskFigures(state: state, columns: 4)
            HStack(alignment: .top, spacing: Spacing.xl) {
                DeskChart(state: state).frame(minWidth: 300)
                heldAndLatest.frame(width: max(240, min(330, width * 0.36)))
            }
            .frame(minHeight: 200, idealHeight: 230, maxHeight: 620)
            DeskTeamView(state: state, bots: bots, talkingTo: talkingTo, openBot: openBot)
            notice
        }
        .padding(Spacing.lg)
    }

    private func tall(trades: Int) -> some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            header(isWide: true)
            DeskFigures(state: state, columns: 4)
            HStack(alignment: .top, spacing: Spacing.xl) {
                DeskChart(state: state).frame(minWidth: 300)
                DeskHeld(state: state).frame(width: max(240, min(330, width * 0.36)))
            }
            .frame(minHeight: 260, idealHeight: 300, maxHeight: 340)
            DeskTeamView(state: state, bots: bots, talkingTo: talkingTo, openBot: openBot)
            DeskLatestTrades(state: state, count: trades)
            notice
        }
        .padding(Spacing.lg)
    }

    /// What's held, and as many of the latest trades as fit under it.
    private var heldAndLatest: some View {
        ViewThatFits(in: .vertical) {
            ForEach([4, 3, 2, 1], id: \.self) { count in
                VStack(alignment: .leading, spacing: Spacing.md) {
                    DeskHeld(state: state)
                    DeskLatestTrades(state: state, count: count)
                }
            }
            DeskHeld(state: state)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var compact: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                header(isWide: false)
                Picker("Section", selection: $section) {
                    ForEach(Section.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                switch section {
                case .account:
                    DeskFigures(state: state, columns: 2)
                    DeskChart(state: state).frame(height: 260)
                case .coins:
                    DeskHeld(state: state)
                    DeskLatestTrades(state: state, count: 6)
                case .team:
                    DeskTeamView(state: state, bots: bots, talkingTo: talkingTo, isCompact: true, openBot: openBot)
                }
                notice
            }
            .padding(Spacing.lg)
        }
    }

    @ViewBuilder private var strategyButton: some View {
        HStack(spacing: Spacing.sm) {
            Button("Strategy: \(state.setup.plan.appetite?.title ?? String(localized: "Custom"))", systemImage: "slider.horizontal.3") { showingStrategy = true }
                .buttonStyle(.bordered)
                .fixedSize()
                .help("How much risk the desk takes, and what its bots are told")
            ForEach(controls) { item in
                if item == .start {
                    Button(item.title, systemImage: item.systemImage) { control(item) }
                        .buttonStyle(.borderedProminent).tint(Color.brandGreen)
                        .fixedSize()
                        .help("Trades stay simulated. A card asks you first.")
                } else {
                    Button(item.title, systemImage: item.systemImage) { if item == .stop { confirmsStop = true } else { control(item) } }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.bordered)
                        .help(item.title)
                }
            }
        }
        .confirmationDialog("Stop the simulated desk?", isPresented: $confirmsStop) {
            Button("Stop", role: .destructive) { control(.stop) }
            Button("Keep running", role: .cancel) {}
        } message: {
            Text("Its results stay here. You can start a new one with the same or another strategy.")
        }
    }

    private func header(isWide: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                if isSample {
                    Text("Example desk").font(AppFont.headline())
                } else {
                    StatusBadge(kind: DeskWords.kind(state))
                    Text(DeskWords.title(state)).font(AppFont.headline())
                }
                SimulatedTag()
                if isSample {
                    Text("Sample data")
                        .font(AppFont.caption(.semibold))
                        .padding(.horizontal, Spacing.sm).padding(.vertical, 2)
                        .background(Color.brandBlue.opacity(0.18), in: Capsule())
                        .help("Made-up figures. This isn’t a real desk.")
                } else {
                    Text("Real prices")
                        .font(AppFont.caption(.semibold))
                        .padding(.horizontal, Spacing.sm).padding(.vertical, 2)
                        .background(Color.brandGreen.opacity(0.18), in: Capsule())
                        .help("Hourly prices from Hyperliquid. Every trade is simulated.")
                }
                Spacer(minLength: 0)
                if isWide { strategyButton }
            }
            .lineLimit(1)
            if !isWide { strategyButton }
            if let sentence = DeskWords.statusSentence(state) {
                Text(sentence).font(AppFont.body())
            }
            if let problem { Text(problem).font(AppFont.footnote()).foregroundStyle(Color.secondaryText) }
        }
    }

    private var notice: some View {
        Text(DeskWords.riskNotice)
            .font(AppFont.footnote())
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Figures

private struct DeskFigures: View {
    let state: DeskState
    let columns: Int

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Spacing.md, alignment: .topLeading), count: columns),
                  alignment: .leading, spacing: Spacing.md) {
            figure("Worth now", DeskWords.money(state.account.value), "Started at \(DeskWords.money(state.setup.startingBalance))")
            figure("Since the start", DeskWords.signedMoney(state.change), DeskWords.signedPercent(state.changePercent), DeskWords.tone(state.change))
            figure("Largest fall so far", DeskWords.percent(-state.account.largestFallPercent),
                   state.account.largestFallAt.map { "Lowest \(DeskWords.timeAgo($0))" } ?? " ",
                   state.account.largestFallPercent > 0 ? .loss : .neutral)
            figure("Room to the loss limit", DeskWords.percent(state.percentToLossLimit, signed: false),
                   "Buys stop at \(DeskWords.money(state.lossLimitValue))",
                   state.percentToLossLimit < state.setup.lossLimitPercent / 3 ? .loss : .neutral)
        }
    }

    private func figure(_ title: LocalizedStringKey, _ value: String, _ detail: String, _ tone: DeskWords.Tone = .neutral) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AppFont.footnote()).foregroundStyle(Color.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(AppFont.title2()).foregroundStyle(tone.color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(detail).font(AppFont.footnote()).foregroundStyle(Color.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Simulated")
    }
}

// MARK: - Chart

enum DeskRange: CaseIterable, Identifiable {
    case day, week, all
    var id: Self { self }

    var title: String {
        switch self {
        case .day: String(localized: "1 day")
        case .week: String(localized: "7 days")
        case .all: String(localized: "All")
        }
    }

    /// The part of the history it shows, counted back from the newest point.
    func points(_ history: [DeskState.Point]) -> [DeskState.Point] {
        guard let last = history.last?.at else { return [] }
        switch self {
        case .day: return history.filter { last.timeIntervalSince($0.at) <= 86_400 }
        case .week: return history.filter { last.timeIntervalSince($0.at) <= 7 * 86_400 }
        case .all: return history
        }
    }
}

private struct DeskChart: View {
    let state: DeskState
    @State private var range = DeskRange.week

    var body: some View {
        let points = range.points(state.history)
        let values = points.flatMap { [$0.value, $0.bitcoin] }
        let low = values.min() ?? 0, high = values.max() ?? 1
        let room = max(high - low, high * 0.004) * 0.08
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Simulated account").font(AppFont.headline()).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(DeskRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            if points.count < 2 {
                Text("The chart starts after the next check.").font(AppFont.body()).foregroundStyle(Color.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart {
                    ForEach(points) { point in
                        LineMark(x: .value("Time", point.at), y: .value("Worth", point.bitcoin), series: .value("Line", "bitcoin"))
                            .foregroundStyle(Color.secondaryText)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    }
                    ForEach(points) { point in
                        LineMark(x: .value("Time", point.at), y: .value("Worth", point.value), series: .value("Line", "desk"))
                            .foregroundStyle(Color.brandBlue)
                            .lineStyle(StrokeStyle(lineWidth: 2.5))
                    }
                    if state.lossLimitValue >= low - room {
                        RuleMark(y: .value("Loss limit", state.lossLimitValue)).foregroundStyle(Color.brandRed)
                    }
                }
                .chartYScale(domain: (low - room)...(high + room))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisValueLabel { if let amount = value.as(Double.self) { Text(DeskWords.shortMoney(amount)) } }
                    }
                }
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) }
                .accessibilityLabel(Text("The simulated account over time"))
                legend(points)
            }
        }
    }

    private func legend(_ points: [DeskState.Point]) -> some View {
        func change(_ value: KeyPath<DeskState.Point, Double>) -> String {
            guard let first = points.first?[keyPath: value], let last = points.last?[keyPath: value], first > 0 else { return "" }
            return DeskWords.signedPercent((last / first - 1) * 100)
        }
        return HStack(spacing: Spacing.lg) {
            Label("The desk \(change(\.value))", systemImage: "minus").labelStyle(.tintedIcon(.brandBlue))
            Label("Holding Bitcoin \(change(\.bitcoin))", systemImage: "ellipsis").labelStyle(.tintedIcon(.secondaryText))
        }
        .font(AppFont.footnote())
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

// MARK: - Held

private struct DeskHeld: View {
    let state: DeskState

    static let colors: [Color] = [.brandBlue, .brandGreen, .brandOrange, Color(hex: "7b5fc7"), Color(hex: "c96b9b")]

    private func color(_ coin: String) -> Color {
        Self.colors[(state.setup.coins.firstIndex(of: coin) ?? 0) % Self.colors.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Held now").font(AppFont.headline()).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(DeskWords.money(state.held)) of at most \(DeskWords.money(state.maxHeld))")
                    .font(AppFont.footnote()).foregroundStyle(Color.secondaryText).lineLimit(1).minimumScaleFactor(0.8)
            }
            GeometryReader { proxy in
                HStack(spacing: 2) {
                    ForEach(state.positions) { position in
                        Rectangle().fill(color(position.coin))
                            .frame(width: proxy.size.width * min(1, position.held / max(state.maxHeld, state.held, 1)))
                    }
                    Spacer(minLength: 0)
                }
            }
            .frame(height: 10)
            .background(Color.secondaryText.opacity(0.15))
            .clipShape(Capsule())
            .accessibilityHidden(true)
            Text("Open gain or loss: \(Text(DeskWords.signedMoney(state.openGain)).foregroundStyle(DeskWords.tone(state.openGain).color))")
                .font(AppFont.body(.semibold))
            if state.positions.isEmpty {
                Text("Nothing held.").font(AppFont.body()).foregroundStyle(Color.secondaryText)
            }
            ForEach(state.positions) { position in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
                    Circle().fill(color(position.coin)).frame(width: 8, height: 8).accessibilityHidden(true)
                    Text(position.coin).font(AppFont.body(.semibold))
                    Text("paid \(DeskWords.price(position.averagePrice)), now \(DeskWords.price(position.price))")
                        .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                        .lineLimit(1).minimumScaleFactor(0.75)
                    Spacer(minLength: 0)
                    Text(DeskWords.signedMoney(position.gain)).font(AppFont.body()).monospacedDigit()
                        .foregroundStyle(DeskWords.tone(position.gain).color)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Latest trades

/// The newest trades and what became of them.
private struct DeskLatestTrades: View {
    let state: DeskState
    let count: Int
    @State private var showingAll = false

    var body: some View {
        let results = state.tradeResults
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("Latest trades").font(AppFont.headline()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("See all") { showingAll = true }
                    .buttonStyle(.borderless)
                    .popover(isPresented: $showingAll) { DeskTradesView(state: state) }
            }
            if state.trades.isEmpty {
                Text("No trades yet.").font(AppFont.body()).foregroundStyle(Color.secondaryText)
            }
            ForEach(state.trades.sorted { $0.at > $1.at }.prefix(count)) { trade in
                DeskTradeRow(trade: trade, result: results[trade.id]).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
    }
}

#Preview("Running") { DeskDashboard(state: .sample(), isSample: true).frame(width: 900, height: 760) }

#Preview("Paused, narrow") {
    var state = DeskState.sample()
    state.status = .paused
    state.pause = .init(by: "Risk Watch", reason: "The pause rule on exchange news applies to two held coins.", at: .now)
    return DeskDashboard(state: state, isSample: true).frame(width: 390, height: 760)
}

import SwiftUI

/// The desk's strategy: how much risk it takes, the rules it trades by, and
/// what its bots are told. Nothing changes here until you approve the card
/// (or, on sample figures, until you try it).
struct DeskStrategyView: View {
    let plan: DeskPlan
    var isSample = false
    var isWide = true
    var bots: [Bot] = []
    var pastRuns: [DeskPastRun] = []
    var change: (DeskPlan) -> Void = { _ in }
    var close: () -> Void = {}

    @State private var draft: DeskPlan

    init(plan: DeskPlan, isSample: Bool = false, isWide: Bool = true, bots: [Bot] = [], pastRuns: [DeskPastRun] = [],
         change: @escaping (DeskPlan) -> Void = { _ in }, close: @escaping () -> Void = {}) {
        self.plan = plan
        self.isSample = isSample
        self.isWide = isWide
        self.bots = bots
        self.pastRuns = pastRuns
        self.change = change
        self.close = close
        _draft = State(initialValue: plan)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Strategy").font(AppFont.title2()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Close", action: close).buttonStyle(.bordered).keyboardShortcut(.cancelAction)
            }
            .padding(Spacing.lg)
            ScrollView {
                Group {
                    if isWide {
                        HStack(alignment: .top, spacing: Spacing.xxl) {
                            settings.frame(maxWidth: .infinity)
                            briefs.frame(maxWidth: .infinity)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: Spacing.xl) { settings; briefs }
                    }
                }
                .padding([.horizontal, .bottom], Spacing.lg)
            }
            Divider()
            HStack(spacing: Spacing.md) {
                Text(footnote).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                Spacer(minLength: 0)
                Button(isSample ? "Try it on the sample" : "Review the change") {
                    change(finished)
                    close()
                }
                .buttonStyle(.borderedProminent).tint(Color.brandGreen)
                .disabled(finished == plan)
            }
            .padding(Spacing.lg)
        }
    }

    private var footnote: String {
        if finished == plan { return String(localized: "Nothing changed yet.") }
        return isSample ? String(localized: "Sample figures only. No desk runs by this.") : String(localized: "It becomes a card you approve.")
    }

    /// The draft as it would be saved: a trimmed note, and the name of the
    /// choice its values match.
    private var finished: DeskPlan { Self.finished(draft) }

    static func finished(_ draft: DeskPlan) -> DeskPlan {
        var plan = draft
        plan.strategy.note = String(draft.strategy.note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        plan.settings = plan.appetite?.title ?? String(localized: "Custom")
        return plan
    }

    // MARK: Settings

    private var settings: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                heading("Risk appetite")
                HStack(spacing: Spacing.sm) {
                    ForEach(DeskAppetite.allCases) { choice in
                        Toggle(choice.title, isOn: Binding(get: { draft.appetite == choice }, set: { _ in draft.apply(choice) }))
                            .toggleStyle(.button)
                    }
                    if draft.appetite == nil { Text("Custom").font(AppFont.footnote()).foregroundStyle(Color.secondaryText) }
                }
                Text("Example values. Each still needs testing.").font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            }
            VStack(alignment: .leading, spacing: Spacing.md) {
                heading("Trading rules")
                knob("Most it may hold", $draft.maxHeldMultiple, 0.5...1.5, 0.25) { "\(DeskWords.share($0 * 100)) of the account" }
                knob("Most in one coin", $draft.strategy.maxPerCoinPercent, 10...60, 5) { "\(DeskWords.share($0)) of the account" }
                knob("First buy after a dip of", $draft.strategy.firstBuyDipPercent, 0.5...4, 0.5) { DeskWords.share($0) }
                knob("Loss limit", $draft.lossLimitPercent, 10...30, 5) { "\(DeskWords.share($0)) below its highest value" }
            }
            VStack(alignment: .leading, spacing: Spacing.md) {
                heading("How the bots decide")
                knob("Ask about a coin that moves", $draft.strategy.askMovePercent, 1.5...6, 0.5) { "\(DeskWords.share($0)) in a day" }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("If news is unclear").font(AppFont.body())
                    Picker("If news is unclear", selection: $draft.strategy.unclearNews) {
                        ForEach(DeskStrategy.UnclearNews.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("Your note to the team").font(AppFont.body())
                    TextField("Your note to the team", text: $draft.strategy.note, prompt: Text("Watch for US rate decisions"), axis: .vertical)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                }
            }
        }
    }

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title).font(AppFont.headline()).accessibilityAddTraits(.isHeader)
    }

    private func knob(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double,
                      _ words: @escaping (Double) -> String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(AppFont.body())
                Spacer()
                Text(words(value.wrappedValue)).font(AppFont.body(.semibold)).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range) { Text(title) }
                .labelsHidden()
                .accessibilityValue(words(value.wrappedValue))
                .onChange(of: value.wrappedValue) { _, new in
                    // Snapped here, since a stepped slider draws tick marks.
                    let snapped = (new / step).rounded() * step
                    if snapped != new { value.wrappedValue = snapped }
                }
        }
    }

    // MARK: What the bots are told

    private var briefs: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            heading("What the bots are told")
            ForEach(DeskRole.allCases.filter { $0 != .lead }) { role in
                let text = DeskBrief.text(for: role, plan: finished)
                let changed = text != DeskBrief.text(for: role, plan: plan)
                HStack(alignment: .top, spacing: Spacing.sm) {
                    BotAvatarView(look: bots.first { $0.isTeamMember && $0.name == role.name }?.look ?? role.look, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Spacing.xs) {
                            Text(role.name).font(AppFont.footnote(.semibold))
                            if changed { Text("changed").font(AppFont.caption()).foregroundStyle(Color.secondaryText) }
                        }
                        Text(text).font(AppFont.footnote()).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(Spacing.sm)
                .background(changed ? Color.brandGreen.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: CornerRadius.md))
                .accessibilityElement(children: .combine)
            }
            Text("The app’s own code enforces the limits. A bot can pause new buys, never raise a limit, trade or resume.")
                .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            if !isSample {
                Text("On real prices the Research Analyst reads official news, but it doesn’t change what the desk buys, and the bots don’t pause buys yet. The trading rules and limits do apply.")
                    .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            }
            if !pastRuns.isEmpty { earlierRuns.padding(.top, Spacing.lg) }
        }
    }

    /// What each strategy you tried did, beside holding Bitcoin.
    private var earlierRuns: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            heading("Earlier runs")
            ForEach(pastRuns) { run in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(run.settings).font(AppFont.footnote(.semibold))
                        Text("\(run.startedAt.formatted(date: .abbreviated, time: .omitted)) to \(run.endedAt.formatted(date: .abbreviated, time: .omitted))")
                            .font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                        Spacer(minLength: 0)
                        Text(DeskWords.signedPercent(run.changePercent)).font(AppFont.footnote(.semibold)).monospacedDigit()
                            .foregroundStyle(DeskWords.tone(run.changePercent).color)
                    }
                    Text("Largest fall \(DeskWords.percent(run.largestFallPercent, signed: false)), \(run.trades) trades, Bitcoin \(run.bitcoinChangePercent.map(DeskWords.signedPercent) ?? "–")")
                        .font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Simulated, over different days. A few days say little about a strategy.")
                .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
        }
    }
}

#Preview { DeskStrategyView(plan: DeskState.sample().setup.plan, isSample: true).frame(width: 900, height: 720) }

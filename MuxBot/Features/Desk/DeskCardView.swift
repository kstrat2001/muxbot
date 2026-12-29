import SwiftUI

/// The inside of a desk card; `ActionCardView` adds Approve and Cancel.
struct DeskCardView: View {
    let proposal: DeskProposal

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Label(proposal.title, systemImage: "chart.line.uptrend.xyaxis").font(AppFont.headline())
            SimulatedTag()
        }
        switch proposal {
        case let .start(plan): lines(plan.lines)
        case let .resume(pause): Text("\(DeskWords.who(pause)) paused them: \(pause.reason)").font(AppFont.body())
        case let .change(from, to): lines(from.changes(to: to))
        }
        Text(DeskWords.approval(of: proposal)).font(AppFont.body())
        Text(DeskWords.riskNotice).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
    }

    private func lines(_ lines: [DeskPlan.Line]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            ForEach(lines) { line in
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.title).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                    Text(line.value).font(AppFont.body(.semibold))
                    if let was = line.was {
                        Text("Now: \(was)").font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

#Preview("Start") {
    CardView { VStack(alignment: .leading) { DeskCardView(proposal: .start(DeskState.sample().setup.plan)) } }
}

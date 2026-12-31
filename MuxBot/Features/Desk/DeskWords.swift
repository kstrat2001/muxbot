import SwiftUI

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

    static func title(_ state: DeskState) -> String {
        switch state.status {
        case .running: String(localized: "Running")
        case .paused: String(localized: "Buys paused")
        case .stopped: String(localized: "Stopped")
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
            if pause.reason == limitReached { return limitReached + " " + String(localized: "What it holds stays until it can be sold at its gain. Stop it to start a new one.") }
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

    /// "$98K", for a chart's axis.
    static func shortMoney(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").notation(.compactName).precision(.fractionLength(0...1)))
    }

    static func signedMoney(_ value: Double) -> String {
        value.formatted(.currency(code: "USD").precision(.fractionLength(0)).sign(strategy: .always(showZero: false)))
    }

    static func price(_ value: Double) -> String {
        value < 1
            ? value.formatted(.currency(code: "USD").precision(.significantDigits(2...4)))
            : value.formatted(.currency(code: "USD").precision(.fractionLength(value < 1_000 ? 2 : 0)))
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...4)))
    }

    /// How much of a coin: enough digits to tell sizes apart, no more.
    static func size(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...(value < 1_000 ? 3 : max(3, Int(log10(value)) + 1)))))
    }

    static func percent(_ value: Double, signed: Bool = true) -> String {
        let style = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(1))
        return (value / 100).formatted(signed ? style.sign(strategy: .always(includingZero: false)) : style)
    }

    /// A setting: "1.5%", "20%".
    static func share(_ value: Double) -> String {
        (value / 100).formatted(.percent.precision(.fractionLength(0...1)))
    }

    static func signedPercent(_ value: Double) -> String { percent(value) }
}

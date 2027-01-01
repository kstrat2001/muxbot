import Foundation

/// What you approve on the Start card, and again for any change to it.
struct DeskPlan: Codable, Equatable, Sendable {
    /// The version of the desk's trading code; a new one is a change.
    var engineVersion: String
    /// The name of the settings it trades by.
    var settings: String
    var coins: [String]
    var startingBalance: Double
    /// The most it may hold, as a multiple of what the account is worth.
    var maxHeldMultiple: Double
    var lossLimitPercent: Double
    var checkEveryHours: Double
    var strategy = DeskStrategy.balanced

    struct Line: Equatable, Sendable, Identifiable {
        var title: String
        var value: String
        /// Before a change; nil on the Start card.
        var was: String? = nil
        var id: String { title }
    }

    var lines: [Line] {
        [
            Line(title: String(localized: "Settings"), value: settings),
            Line(title: String(localized: "Trading code"), value: String(localized: "Version \(engineVersion)")),
            Line(title: String(localized: "Coins"), value: coins.joined(separator: ", ")),
            Line(title: String(localized: "Simulated balance"), value: DeskWords.money(startingBalance)),
            Line(title: String(localized: "Most it may hold"), value: String(localized: "\(DeskWords.share(maxHeldMultiple * 100)) of the account")),
            Line(title: String(localized: "Loss limit"), value: String(localized: "\(DeskWords.percent(lossLimitPercent, signed: false)) below its highest value")),
            Line(title: String(localized: "Checked every"), value: DeskWords.hours(checkEveryHours)),
            Line(title: String(localized: "Most in one coin"), value: String(localized: "\(DeskWords.share(strategy.maxPerCoinPercent)) of the account")),
            Line(title: String(localized: "First buy after a dip of"), value: DeskWords.share(strategy.firstBuyDipPercent)),
            Line(title: String(localized: "Ask about a coin that moves"), value: String(localized: "\(DeskWords.share(strategy.askMovePercent)) in a day")),
            Line(title: String(localized: "If news is unclear"), value: strategy.unclearNews.title),
            Line(title: String(localized: "Your note to the team"), value: strategy.note.isEmpty ? String(localized: "None") : strategy.note),
        ]
    }

    /// Only what differs, each with what it was.
    func changes(to new: DeskPlan) -> [Line] {
        zip(lines, new.lines).filter { $0.value != $1.value }.map { Line(title: $1.title, value: $1.value, was: $0.value) }
    }
}

extension DeskState.Setup {
    var plan: DeskPlan {
        DeskPlan(engineVersion: engineVersion, settings: settings, coins: coins, startingBalance: startingBalance,
                 maxHeldMultiple: maxHeldMultiple, lossLimitPercent: lossLimitPercent, checkEveryHours: checkEveryHours, strategy: strategy)
    }

    init(_ plan: DeskPlan, startedAt: Date) {
        self.init(engineVersion: plan.engineVersion, settings: plan.settings, coins: plan.coins,
                  startingBalance: plan.startingBalance, maxHeldMultiple: plan.maxHeldMultiple,
                  lossLimitPercent: plan.lossLimitPercent, checkEveryHours: plan.checkEveryHours, strategy: plan.strategy, startedAt: startedAt)
    }
}

/// What a desk card asks you to approve. Pausing and stopping are never
/// here: neither waits for you.
enum DeskProposal: Codable, Equatable, Sendable {
    case start(DeskPlan)
    /// The pause it ends, so an old card can't end a newer one.
    case resume(DeskState.Pause)
    case change(from: DeskPlan, to: DeskPlan)

    var title: String {
        switch self {
        case .start: String(localized: "Start the simulated desk")
        case .resume: String(localized: "Resume simulated buys")
        case .change: String(localized: "Change the simulated desk")
        }
    }
}

extension DeskWords {
    /// What approving means, in one or two sentences under the card's figures.
    static func approval(of proposal: DeskProposal, botsMayPause: Bool = Desk.botsMayPause) -> String {
        switch proposal {
        case .start:
            let once = String(localized: "This one approval covers every simulated trade until you stop the desk.")
            let limit = String(localized: "At the loss limit it stops new buys. What it holds can keep falling.")
            let pause = botsMayPause
                ? String(localized: "Its bots may pause new buys on their own. Only you can resume.")
                : String(localized: "Its bots only advise, as runs on this Mac’s darkmux after each check. They can’t trade or pause.")
            return [once, limit, pause].joined(separator: " ")
        case .resume:
            return String(localized: "The desk starts buying again, in simulation, by the setup you approved.")
        case let .change(from, to):
            return from.startingBalance == to.startingBalance
                ? String(localized: "The simulated account and what it holds carry on.")
                : String(localized: "A new balance starts the simulated account over. Its figures and trades so far are removed.")
        }
    }
}

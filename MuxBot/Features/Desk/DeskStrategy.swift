import Foundation

/// The part of a desk's setup you tune beyond its two main limits. The first
/// two are rules the trading code follows; the rest is what the bots are told.
struct DeskStrategy: Codable, Equatable, Sendable {
    enum UnclearNews: String, Codable, CaseIterable, Identifiable, Sendable {
        case keepBuying = "keep_buying"
        case pause
        var id: Self { self }

        var title: String {
            switch self {
            case .keepBuying: String(localized: "Keep buying")
            case .pause: String(localized: "Advise a pause")
            }
        }
    }

    /// The most in one coin, in percent of what the account is worth.
    var maxPerCoinPercent: Double
    /// How far a coin must dip before the first buy.
    var firstBuyDipPercent: Double
    /// Risk Watch asks about a coin that moves more than this in a day.
    var askMovePercent: Double
    var unclearNews: UnclearNews
    /// Your own words to the team.
    var note: String = ""

    static let balanced = DeskAppetite.balanced.strategy
}

/// How much risk the desk takes, as one choice that sets every value. The
/// values are examples until each has been tested.
enum DeskAppetite: CaseIterable, Identifiable, Sendable {
    case careful, balanced, bold
    var id: Self { self }

    var title: String {
        switch self {
        case .careful: String(localized: "Careful")
        case .balanced: String(localized: "Balanced")
        case .bold: String(localized: "Bold")
        }
    }

    var strategy: DeskStrategy {
        switch self {
        case .careful: DeskStrategy(maxPerCoinPercent: 25, firstBuyDipPercent: 2, askMovePercent: 2, unclearNews: .pause)
        case .balanced: DeskStrategy(maxPerCoinPercent: 35, firstBuyDipPercent: 1.5, askMovePercent: 3, unclearNews: .keepBuying)
        case .bold: DeskStrategy(maxPerCoinPercent: 50, firstBuyDipPercent: 1, askMovePercent: 4.5, unclearNews: .keepBuying)
        }
    }

    var maxHeldMultiple: Double {
        switch self {
        case .careful: 0.75
        case .balanced: 1
        case .bold: 1.5
        }
    }

    var lossLimitPercent: Double {
        switch self {
        case .careful: 15
        case .balanced: 20
        case .bold: 25
        }
    }
}

extension DeskPlan {
    /// Sets every value of the choice; your note stays.
    mutating func apply(_ appetite: DeskAppetite) {
        let note = strategy.note
        strategy = appetite.strategy
        strategy.note = note
        maxHeldMultiple = appetite.maxHeldMultiple
        lossLimitPercent = appetite.lossLimitPercent
        settings = appetite.title
    }

    /// The choice whose values these are, or nil once you've changed one.
    var appetite: DeskAppetite? {
        DeskAppetite.allCases.first { choice in
            var plan = self
            plan.apply(choice)
            return plan.strategy == strategy && plan.maxHeldMultiple == maxHeldMultiple && plan.lossLimitPercent == lossLimitPercent
        }
    }
}

/// What each bot is told about the setup, with its values filled in. The
/// limits are enforced by code, never by these words.
enum DeskBrief {
    static func text(for role: DeskRole, plan: DeskPlan) -> String {
        let strategy = plan.strategy
        let note = strategy.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let owner = note.isEmpty ? "" : " The owner adds: “\(note)”"
        switch role {
        case .market:
            return "Watch the prices, and how close the desk is to its limits: \(DeskWords.share(plan.maxHeldMultiple * 100)) of the account for all coins together, \(DeskWords.share(strategy.maxPerCoinPercent)) for any one coin."
        case .research:
            return "Read the news on \(plan.coins.joined(separator: ", ")), and answer Risk Watch’s questions with sources.\(owner)"
        case .risk:
            let unclear = strategy.unclearNews == .pause ? "advise pausing new buys" : "carry on"
            return "Check any coin that moves more than \(DeskWords.share(strategy.askMovePercent)) in a day against the news. If the news is unclear, \(unclear).\(owner) You only advise: you can’t trade, pause, resume or change a limit."
        case .reviewer:
            return "Judge the trades against these limits, not by the gain. The loss limit is \(DeskWords.share(plan.lossLimitPercent)) below the highest value."
        case .lead:
            return "Explain what the desk did in plain words. Changing its setup, starting and resuming need the owner’s Approve."
        }
    }
}

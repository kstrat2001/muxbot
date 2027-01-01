import SwiftUI

/// The five jobs on a trading desk's team. A bot is matched to its job by
/// name; the lead is the project's own bot, whatever you named it.
enum DeskRole: String, CaseIterable, Identifiable, Sendable {
    case market, research, risk, reviewer, lead

    var id: Self { self }

    /// The name used in the desk's state file, and shown when the project
    /// has no such bot.
    var name: String {
        switch self {
        case .market: "Market Analyst"
        case .research: "Research Analyst"
        case .risk: "Risk Watch"
        case .reviewer: "Reviewer"
        case .lead: "Trading desk"
        }
    }

    init?(name: String) {
        guard let role = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = role
    }

    var look: BotLook {
        switch self {
        case .market: BotLook(animal: .cat, bodyHex: "7b5fc7", eyeHex: "3fdcff")
        case .research: BotLook(animal: .raccoon, bodyHex: "7c8494", eyeHex: "5cf28a")
        case .risk: BotLook(animal: .dog, bodyHex: "8a5a3c", eyeHex: "ffc23d")
        case .reviewer: BotLook(animal: .penguin, bodyHex: "2f6fb5", eyeHex: "ffffff")
        case .lead: BotLook(animal: .fox, bodyHex: "e0732d", eyeHex: "3fdcff")
        }
    }

    var idle: String {
        switch self {
        case .market: String(localized: "Reads prices at each check.")
        case .research: String(localized: "Reads the news at each check.")
        case .risk: String(localized: "Advises at each check. Can’t trade or pause.")
        case .reviewer: String(localized: "Reviews the trades each day.")
        case .lead: String(localized: "Talks to you.")
        }
    }
}

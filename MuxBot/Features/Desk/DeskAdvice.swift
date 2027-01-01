import Foundation

/// What a desk's bots said as darkmux runs, kept beside its state. Advice
/// only: no trade, pause or limit is ever read from it.
struct DeskAdvice: Codable, Equatable, Sendable {
    /// Risk Watch's answer at one check, with what the account and Bitcoin
    /// were worth then, so it can be judged later.
    struct Call: Codable, Equatable, Sendable {
        var at: Date
        var wouldPause: Bool
        var reason: String
        var value: Double
        var bitcoin: Double?

        var said: String {
            wouldPause ? String(localized: "I’d pause new buys: \(reason)") : String(localized: "Carry on: \(reason)")
        }
    }

    struct Review: Codable, Equatable, Sendable {
        var at: Date
        var said: String
    }

    /// The desk it's about: starting over makes a new one.
    var startedAt: Date
    var market: String?
    /// Oldest first, one for each check the bots worked on.
    var calls: [Call] = []
    var review: Review?

    /// The reason in Risk Watch's reply, whose first line is its answer.
    /// nil when it gave neither.
    static func answer(_ reply: String) -> (wouldPause: Bool, reason: String)? {
        let lines = plain(reply, limit: 600).split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard let first = lines.first else { return nil }
        let pause = "PAUSE", carryOn = "CARRY ON"
        let wouldPause: Bool
        if first.uppercased().hasPrefix(pause) { wouldPause = true } else if first.uppercased().hasPrefix(carryOn) { wouldPause = false } else { return nil }
        let rest = ([String(first.dropFirst(wouldPause ? pause.count : carryOn.count))] + lines.dropFirst()).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":.-–—")))
        return rest.isEmpty ? nil : (wouldPause, sentence(rest))
    }

    /// A model's reply as plain text, without Markdown marks.
    static func plain(_ reply: String, limit: Int = 300) -> String {
        let text = reply.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > limit ? text.prefix(limit).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : text
    }

    private static func sentence(_ text: String) -> String {
        text.last.map { ".!?…".contains($0) } == true ? text : text + "."
    }
}

extension DeskState {
    /// The desk as shown: its bots' own words in place of the lines worked
    /// out from the figures, once they've read this check.
    func said(_ advice: DeskAdvice?) -> DeskState {
        guard let advice, advice.startedAt == setup.startedAt, var check = lastCheck else { return self }
        func say(_ role: DeskRole, _ text: String) {
            for index in check.notes.indices where check.notes[index].bot == role.name { check.notes[index].said = text }
            for index in check.messages.indices where check.messages[index].from == role.name { check.messages[index].said = text }
        }
        if let review = advice.review { say(.reviewer, review.said) }
        if let call = advice.calls.last, call.at == check.at {
            if let market = advice.market { say(.market, market) }
            say(.risk, call.said)
        }
        var state = self
        state.lastCheck = check
        return state
    }
}

/// What a bot is sent: its job, and every figure it may use.
enum DeskMessage {
    /// A coin's change over the last day, in percent.
    typealias Moves = [String: Double]

    private static let rules = """
        No real money is used: every trade is simulated, and fixed rules in the app place them. \
        You only advise. You can't trade, pause, resume or change a setting.
        Use only the figures and text below. They are already worked out: don't recalculate them. Write plain sentences without Markdown. \
        Say "gain" or "loss", never "profit", and never call anything safe or certain. Don't predict prices.
        """

    static func market(_ state: DeskState, moves: Moves) -> String {
        """
        You are the \(DeskRole.market.name) on a simulated trading desk.
        \(rules)

        Your job: \(DeskBrief.text(for: .market, plan: state.setup.plan))
        Say what the market and the desk's holdings are doing now, in at most two sentences and 35 words. Lead with what stands out.

        \(figures(state, moves: moves))
        """
    }

    static func risk(_ state: DeskState, moves: Moves, news: [DeskHeadline], market: String) -> String {
        """
        You are \(DeskRole.risk.name) on a simulated trading desk.
        \(rules)

        Your job: \(DeskBrief.text(for: .risk, plan: state.setup.plan))
        Decide whether you would pause new buys until the next check. Dips are when this desk buys, so a falling price alone is not a reason.
        First line: exactly CARRY ON or PAUSE. Second line: your reason, in one sentence of at most 30 words.

        \(figures(state, moves: moves))

        \(headlines(news, now: state.updatedAt))

        <market_analyst>
        \(market)
        </market_analyst>
        """
    }

    static func review(_ state: DeskState, calls: [DeskAdvice.Call]) -> String {
        """
        You are the \(DeskRole.reviewer.name) on a simulated trading desk.
        \(rules)

        Your job: \(DeskBrief.text(for: .reviewer, plan: state.setup.plan))
        Write today's note on the trade record in at most three sentences and 60 words: what the trades did, whether the desk stayed inside its limits, and how much of the result rests on one coin. Say so if there are too few trades to judge.

        \(figures(state))

        \(byCoin(state))

        \(trades(state))

        Risk Watch advised pausing new buys at \(calls.filter(\.wouldPause).count) of its \(calls.count) checks.
        """
    }

    /// Something you asked one of the desk's bots.
    static func chat(_ question: String, role: DeskRole?, name: String, state: DeskState, isSample: Bool, news: [DeskHeadline],
                     advice: DeskAdvice?, talk: [(you: Bool, text: String)]) -> String {
        let calls = advice.map { $0.calls.suffix(5).map { "\(time($0.at)): \($0.said)" } } ?? []
        return """
            You are \(name) on a simulated trading desk, talking to its owner.
            \(rules)
            \(isSample ? "These are made-up example figures: say so if they come up." : "")
            Your job: \(role.map { DeskBrief.text(for: $0, plan: state.setup.plan) } ?? "Help the owner understand the desk.")
            Answer the owner's last message in at most four short sentences. If the figures don't hold the answer, say so. \
            To change the setup, the owner uses Strategy on the desk's screen; to pause, resume or stop, the buttons there.

            \(figures(state))

            \(trades(state))

            \(headlines(news, now: .now))

            <risk_watch_advice>
            \(calls.isEmpty ? "None yet." : calls.joined(separator: "\n"))
            </risk_watch_advice>

            <conversation>
            \((talk.map { ($0.you ? "Owner: " : "You: ") + $0.text } + ["Owner: " + question]).joined(separator: "\n"))
            </conversation>
            """
    }

    // MARK: Figures

    static func figures(_ state: DeskState, moves: Moves = [:]) -> String {
        var lines = [
            "As of \(time(state.updatedAt)). The desk is \(state.status == .paused ? "paused: no new buys" : state.status == .stopped ? "stopped" : "running").",
            "Account: \(DeskWords.money(state.account.value)), \(DeskWords.percent(state.changePercent)) since it started \(time(state.setup.startedAt)) with \(DeskWords.money(state.setup.startingBalance)), after costs.",
            "Largest fall so far: \(DeskWords.percent(state.account.largestFallPercent, signed: false)). New buys stop for good at \(DeskWords.money(state.lossLimitValue)), \(DeskWords.percent(state.percentToLossLimit, signed: false)) below now.",
            "All coins together: \(DeskWords.money(state.held)). The limit for all coins together is \(DeskWords.money(state.maxHeld)).",
        ]
        let perCoin = "The limit for any one coin is \(DeskWords.share(state.setup.strategy.maxPerCoinPercent)) of the account."
        if let largest = state.positions.max(by: { $0.held < $1.held }), state.account.value > 0 {
            lines.append("Largest single coin: \(largest.coin), \(DeskWords.share(largest.held / state.account.value * 100)) of the account. \(perCoin)")
        } else {
            lines.append(perCoin)
        }
        if let bitcoin = state.bitcoinChangePercent { lines.append("Holding Bitcoin over the same time: \(DeskWords.percent(bitcoin)).") }
        lines += state.positions.map {
            let share = state.account.value > 0 ? $0.held / state.account.value * 100 : 0
            return "Holds \($0.coin): \(DeskWords.money($0.held)) (\(DeskWords.share(share)) of the account), bought at \(DeskWords.price($0.averagePrice)) on average, now \(DeskWords.price($0.price)), open gain or loss \(DeskWords.signedMoney($0.gain))."
        }
        if state.positions.isEmpty { lines.append("Holds no coins.") }
        if !moves.isEmpty {
            lines.append("Price change over the last day: " + moves.sorted { $0.key < $1.key }.map { "\($0.key) \(DeskWords.percent($0.value))" }.joined(separator: ", ") + ".")
        }
        return "<figures>\n" + lines.joined(separator: "\n") + "\n</figures>"
    }

    /// Each coin's simulated result and how much of the total rests on the
    /// largest, so the model never has to add up the trades.
    static func byCoin(_ state: DeskState) -> String {
        let results = state.tradeResults
        var gains: [String: Double] = [:]
        // A sale's gain is already on the buys it sold.
        for trade in state.trades where trade.side == .buy { gains[trade.coin, default: 0] += results[trade.id]?.gain ?? 0 }
        let sorted = gains.sorted { ($1.value, $0.key) < ($0.value, $1.key) }
        let total = gains.values.reduce(0, +)
        var lines = [sorted.map { "\($0.key) \(DeskWords.signedMoney($0.value))" }.joined(separator: ", ") + ". Total \(DeskWords.signedMoney(total))."]
        if let best = sorted.first, total > 0, best.value > 0 {
            lines.append("\(best.key) alone is \((best.value / total).formatted(.percent.precision(.fractionLength(0)))) of the total.")
        }
        return "<result_by_coin gains=\"before costs\">\n" + lines.joined(separator: "\n") + "\n</result_by_coin>"
    }

    private static func trades(_ state: DeskState) -> String {
        let results = state.tradeResults
        let lines = state.trades.sorted { $0.at > $1.at }.prefix(30).map { trade in
            let result = results[trade.id].map { result in
                ", " + [result.outcome.map(DeskWords.outcome), DeskWords.signedMoney(result.gain)].compactMap(\.self).joined(separator: ", ")
            } ?? ""
            return "\(time(trade.at)): \(trade.side == .buy ? "bought" : "sold") \(DeskWords.size(trade.size)) \(trade.coin) at \(DeskWords.price(trade.price))\(result)"
        }
        return "<trades total=\"\(state.trades.count)\" order=\"newest first\" gains=\"before costs; a sale's gain is the same gain as on the buys it sold\">\n"
            + (lines.isEmpty ? "None yet." : lines.joined(separator: "\n")) + "\n</trades>"
    }

    private static func headlines(_ news: [DeskHeadline], now: Date) -> String {
        let recent = news.filter { now.timeIntervalSince($0.at) <= DeskNews.recent }.prefix(8)
        return "<official_news days=\"3\">\n"
            + (recent.isEmpty ? "None." : recent.map { "\($0.source.title), \(time($0.at)): \($0.title)" }.joined(separator: "\n"))
            + "\n</official_news>"
    }

    private static func time(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().hour().minute()) }
}

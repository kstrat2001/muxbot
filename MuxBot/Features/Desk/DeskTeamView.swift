import SwiftUI

/// The team at work: who told whom what at the last check, played along the
/// wires between them. The bots only read and advise; fixed rules trade.
struct DeskTeamView: View {
    let state: DeskState
    /// The project's bots, for their names and looks and to open their threads.
    var bots: [Bot] = []
    var talkingTo: UUID?
    /// Stacked for a narrow screen.
    var isCompact = false
    var isSample = false
    /// The bot at work on darkmux now.
    var working: DeskRole?
    var openBot: (Bot) -> Void = { _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The message on its way, and since when. nil when the check is played.
    @State private var playing: (step: Int, since: Date)?
    @State private var replays = 0
    @State private var showingTrades = false
    @State private var showingNews = false

    static let travel: TimeInterval = 1.1
    static let pause: TimeInterval = 1.0

    /// Where a message starts or ends.
    enum Place: Hashable { case prices, news, trades, bot(DeskRole) }

    struct Step: Equatable {
        var from: Place
        var to: Place
        var label: String
    }

    static let wires: [(Place, Place)] = [
        (.prices, .bot(.market)), (.news, .bot(.research)), (.trades, .bot(.reviewer)),
        (.bot(.market), .bot(.risk)), (.bot(.research), .bot(.risk)),
        (.bot(.risk), .bot(.lead)), (.bot(.reviewer), .bot(.lead)),
    ]

    /// The last check, read in and then said, in order.
    static func steps(_ check: DeskState.Check?) -> [Step] {
        guard let check else { return [] }
        return [Step(from: .prices, to: .bot(.market), label: String(localized: "Prices")),
                Step(from: .news, to: .bot(.research), label: String(localized: "News"))]
            + check.messages.compactMap { message in
                guard let from = DeskRole(name: message.from), let to = DeskRole(name: message.to) else { return nil }
                return Step(from: .bot(from), to: .bot(to), label: message.said)
            }
    }

    private var steps: [Step] { Self.steps(state.lastCheck) }
    private var current: Step? { playing.flatMap { steps.indices.contains($0.step) ? steps[$0.step] : nil } }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack {
                Text("The team at work").font(AppFont.headline()).accessibilityAddTraits(.isHeader)
                Spacer()
                if let check = state.lastCheck {
                    Text(playing == nil ? String(localized: "Last check \(DeskWords.timeAgo(check.at))") : String(localized: "Playing the last check"))
                        .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                    if !reduceMotion {
                        Button("Play the last check again", systemImage: "arrow.clockwise") { replays += 1 }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                            .help("Play the last check again")
                    }
                }
            }
            board
        }
        .task(id: PlayKey(at: state.lastCheck?.at, said: state.lastCheck?.messages.map(\.said) ?? [], replays: replays)) { await play() }
    }

    private struct PlayKey: Hashable { var at: Date?; var said: [String]; var replays: Int }

    private func play() async {
        playing = nil
        guard !reduceMotion else { return }
        for step in steps.indices {
            playing = (step, .now)
            try? await Task.sleep(for: .seconds(Self.travel + Self.pause))
            if Task.isCancelled { return }
        }
        playing = nil
    }

    // MARK: Board

    private var board: some View {
        Group {
            if isCompact {
                Grid(horizontalSpacing: Spacing.md, verticalSpacing: Spacing.xl) {
                    GridRow { source(.prices); source(.news) }
                    GridRow { node(.market); node(.research) }
                    GridRow { node(.risk).gridCellColumns(2) }
                    GridRow { node(.lead).gridCellColumns(2) }
                    GridRow { node(.reviewer); source(.trades) }
                }
            } else {
                Grid(horizontalSpacing: Spacing.xxl, verticalSpacing: Spacing.sm) {
                    GridRow { source(.prices); node(.market); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    GridRow { source(.news); node(.research); node(.risk); node(.lead) }
                    GridRow { source(.trades); node(.reviewer); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]); Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
        .backgroundPreferenceValue(PlacesKey.self) { places in
            GeometryReader { proxy in
                let frames = places.mapValues { proxy[$0] }
                ForEach(Self.wires.indices, id: \.self) { index in
                    let wire = Self.wires[index]
                    if let from = frames[wire.0], let to = frames[wire.1] {
                        let live = current.map { ($0.from, $0.to) == wire || ($0.to, $0.from) == wire } ?? false
                        Wire(from: from, to: to).path
                            .stroke(live ? Color.brandBlue : Color.secondaryText.opacity(0.35), lineWidth: live ? 2 : 1.5)
                    }
                }
            }
            .accessibilityHidden(true)
        }
        .overlayPreferenceValue(PlacesKey.self) { places in
            GeometryReader { proxy in
                if let playing, let step = current, let from = places[step.from], let to = places[step.to] {
                    // An answer runs back along the same wire.
                    let isAnswer = Self.wires.contains { $0 == (step.to, step.from) }
                    let wire = isAnswer ? Wire(from: proxy[to], to: proxy[from]) : Wire(from: proxy[from], to: proxy[to])
                    TimelineView(.animation) { timeline in
                        let t = min(1, timeline.date.timeIntervalSince(playing.since) / Self.travel)
                        Circle().fill(Color.brandBlue)
                            .frame(width: 12, height: 12)
                            .shadow(color: .brandBlue.opacity(0.6), radius: 4)
                            .position(wire.point(at: isAnswer ? 1 - Self.ease(t) : Self.ease(t)))
                            .opacity(t < 1 ? 1 : 0)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private static func ease(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    private func source(_ place: Place) -> some View {
        Group {
            switch place {
            case .prices: Text("Prices")
            case .news:
                Button("News") { showingNews = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentText)
                    .help("Official headlines, and which sources the desk reads")
                    .popover(isPresented: $showingNews) { DeskNewsView(news: .shared, isSample: isSample) }
            default:
                Button("\(state.trades.count) trades") { showingTrades = true }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentText)
                    .help("Every simulated trade and what became of it")
                    .popover(isPresented: $showingTrades) { DeskTradesView(state: state) }
            }
        }
        .font(AppFont.footnote(.semibold))
        .lineLimit(1)
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: CornerRadius.sm))
        .overlay(RoundedRectangle(cornerRadius: CornerRadius.sm).stroke(Color.secondaryText.opacity(0.3)))
        .anchorPreference(key: PlacesKey.self, value: .bounds) { [place: $0] }
    }

    // MARK: Bots

    private func bot(_ role: DeskRole) -> Bot? {
        role == .lead ? bots.first { !$0.isTeamMember } : bots.first { $0.isTeamMember && $0.name == role.name }
    }

    /// What a bot last said, as far as the playing has got.
    static func said(_ role: DeskRole, state: DeskState, step: Int?) -> String {
        if role == .risk || role == .lead, state.status == .paused, step == nil {
            return role == .risk ? String(localized: "Buys are paused. Waiting for you to resume.") : String(localized: "I need your answer in the chat.")
        }
        guard let check = state.lastCheck else { return role.idle }
        let all = steps(check)
        let heard = step.map { Array(all.prefix($0 + 1)) } ?? all
        if let line = heard.last(where: { $0.from == .bot(role) }) { return line.label }
        if step != nil, let last = heard.last, last.to == .bot(role) { return String(localized: "Reading…") }
        if step != nil, all.contains(where: { $0.from == .bot(role) }) { return role.idle }
        return check.notes.first { $0.bot == role.name }?.said ?? role.idle
    }

    private func node(_ role: DeskRole) -> some View {
        let member = bot(role)
        let isWorking = working == role && playing == nil
        let isLive = isWorking || current.map { $0.from == .bot(role) || $0.to == .bot(role) } ?? false
        let waits = state.status == .paused && playing == nil && (role == .risk || role == .lead)
        let isOpen = member != nil && member?.id == talkingTo
        let mood: AvatarMood = waits ? .needsYou : isWorking || current?.to == .bot(role) ? .thinking : isLive ? .running : .idle
        return Button { if let member { openBot(member) } } label: {
            HStack(spacing: Spacing.sm) {
                BotAvatarView(look: member?.look ?? role.look, mood: mood, size: 36, blinkId: member?.id)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member?.name ?? role.name).font(AppFont.footnote(.semibold)).lineLimit(1)
                    Text(isWorking ? String(localized: "Working on this check…") : Self.said(role, state: state, step: playing?.step))
                        .font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                        .lineLimit(3, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: CornerRadius.md))
            .overlay(RoundedRectangle(cornerRadius: CornerRadius.md)
                .stroke(waits ? Color.brandRed : isLive ? Color.brandBlue : isOpen ? Color.brandGreen : Color.secondaryText.opacity(0.3),
                        lineWidth: waits || isLive || isOpen ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Not `disabled`, which would dim what the bot says.
        .allowsHitTesting(member != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .anchorPreference(key: PlacesKey.self, value: .bounds) { [.bot(role): $0] }
    }

    struct PlacesKey: PreferenceKey {
        static var defaultValue: [Place: Anchor<CGRect>] { [:] }
        static func reduce(value: inout [Place: Anchor<CGRect>], nextValue: () -> [Place: Anchor<CGRect>]) {
            value.merge(nextValue()) { $1 }
        }
    }
}

/// The line between two boxes, from the sides that face each other.
struct Wire {
    var a: CGPoint, b: CGPoint, c1: CGPoint, c2: CGPoint

    init(from: CGRect, to: CGRect) {
        if from.maxX <= to.minX, from.minY > to.maxY || from.maxY < to.minY {
            // Another row: along its own row, then into the top or bottom,
            // so it never runs behind the boxes between.
            a = CGPoint(x: from.maxX, y: from.midY)
            b = CGPoint(x: to.midX, y: from.minY > to.maxY ? to.maxY : to.minY)
            let corner = CGPoint(x: b.x, y: a.y)
            (c1, c2) = (corner, corner)
        } else if from.maxX <= to.minX || to.maxX <= from.minX {
            let right = from.maxX <= to.minX
            a = CGPoint(x: right ? from.maxX : from.minX, y: from.midY)
            b = CGPoint(x: right ? to.minX : to.maxX, y: to.midY)
            let mid = (a.x + b.x) / 2
            (c1, c2) = (CGPoint(x: mid, y: a.y), CGPoint(x: mid, y: b.y))
        } else {
            let down = from.midY < to.midY
            a = CGPoint(x: from.midX, y: down ? from.maxY : from.minY)
            b = CGPoint(x: to.midX, y: down ? to.minY : to.maxY)
            let mid = (a.y + b.y) / 2
            (c1, c2) = (CGPoint(x: a.x, y: mid), CGPoint(x: b.x, y: mid))
        }
    }

    var path: Path {
        Path { path in
            path.move(to: a)
            path.addCurve(to: b, control1: c1, control2: c2)
        }
    }

    func point(at t: Double) -> CGPoint {
        let u = 1 - t
        func mix(_ p: KeyPath<CGPoint, CGFloat>) -> CGFloat {
            let start = u * u * u * a[keyPath: p] + 3 * u * u * t * c1[keyPath: p]
            return start + 3 * u * t * t * c2[keyPath: p] + t * t * t * b[keyPath: p]
        }
        return CGPoint(x: mix(\.x), y: mix(\.y))
    }
}

/// Every simulated trade, newest first, and what became of it.
struct DeskTradesView: View {
    let state: DeskState

    var body: some View {
        let results = state.tradeResults
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                HStack {
                    Text("Simulated trades").font(AppFont.headline())
                    SimulatedTag()
                }
                ForEach(state.trades.sorted { $0.at > $1.at }) { trade in
                    DeskTradeRow(trade: trade, result: results[trade.id])
                    Divider()
                }
                Text("Each buy’s gain or loss is against its own price, before costs. A buy still held keeps moving with the price. A sale’s figure is the same gain as on the buys it sold, so count only one of them.")
                    .font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
            }
            .padding(Spacing.lg)
        }
        .frame(minWidth: 320, idealWidth: 400, minHeight: 320, idealHeight: 480)
    }
}

struct DeskTradeRow: View {
    let trade: DeskState.Trade
    let result: DeskState.TradeResult?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(trade.side == .buy ? String(localized: "Bought") : String(localized: "Sold")) \(DeskWords.size(trade.size)) \(trade.coin) at \(DeskWords.price(trade.price))")
                    .font(AppFont.footnote(.semibold))
                Text(DeskWords.timeAgo(trade.at)).font(AppFont.caption()).foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: Spacing.md)
            if let result {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(DeskWords.signedMoney(result.gain)).monospacedDigit()
                        .font(AppFont.footnote(.semibold)).foregroundStyle(DeskWords.tone(result.gain).color)
                    if let outcome = result.outcome {
                        Text(DeskWords.outcome(outcome)).font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

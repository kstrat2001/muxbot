import Foundation
import Observation
import SwiftUI

/// The official news a desk reads: public feeds with no account or key,
/// whose publishers let anyone copy the text with credit. It informs the
/// bots and you; no headline ever places, changes or stops a trade.
enum DeskNewsSource: String, CaseIterable, Identifiable, Sendable {
    case fed, sec

    var id: Self { self }

    var title: String {
        switch self {
        case .fed: String(localized: "Federal Reserve")
        case .sec: String(localized: "SEC")
        }
    }

    var detail: String {
        switch self {
        case .fed: String(localized: "US rate decisions and bank rules")
        case .sec: String(localized: "US rules and cases, crypto included")
        }
    }

    var feeds: [URL] {
        switch self {
        case .fed: [URL(string: "https://www.federalreserve.gov/feeds/press_monetary.xml")!,
                    URL(string: "https://www.federalreserve.gov/feeds/press_bcreg.xml")!]
        case .sec: [URL(string: "https://www.sec.gov/news/pressreleases.rss")!]
        }
    }

    /// Where its headlines may lead.
    var host: String {
        switch self {
        case .fed: "federalreserve.gov"
        case .sec: "sec.gov"
        }
    }
}

struct DeskHeadline: Equatable, Identifiable, Sendable {
    var source: DeskNewsSource
    var title: String
    var link: URL
    var at: Date

    var id: URL { link }
}

/// What the Research Analyst says about the news at a check.
struct DeskNewsBrief: Equatable, Sendable {
    var said: String
    var sources: [URL] = []

    static let off = DeskNewsBrief(said: String(localized: "The news is switched off."))
}

@MainActor @Observable
final class DeskNews {
    typealias Load = @Sendable (DeskNewsSource) async throws -> [DeskHeadline]

    /// Tests never reach the network.
    static let shared = DeskNews { source in
        guard !TestIsolation.isTesting else { throw URLError(.notConnectedToInternet) }
        return try await fetch(source)
    }

    /// The feeds change a few times a day at most.
    private static let every: TimeInterval = 30 * 60
    private static let afterFailure: TimeInterval = 10 * 60
    nonisolated static let recent: TimeInterval = 3 * 86_400
    private static let offKey = "desk.newsOff"

    /// Kept as what's off, so a source is on until you switch it off.
    private var off: Set<String>
    private var read: [DeskNewsSource: [DeskHeadline]] = [:]
    private(set) var failed: Set<DeskNewsSource> = []
    @ObservationIgnored private var nextRead: [DeskNewsSource: Date] = [:]
    @ObservationIgnored private let load: Load
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = TestIsolation.defaults, load: @escaping Load) {
        self.defaults = defaults
        self.load = load
        off = Set(defaults.stringArray(forKey: Self.offKey) ?? [])
    }

    func isOn(_ source: DeskNewsSource) -> Bool { !off.contains(source.rawValue) }

    func set(_ source: DeskNewsSource, on: Bool) {
        if on { off.remove(source.rawValue) } else { off.insert(source.rawValue) }
        defaults.set(off.sorted(), forKey: Self.offKey)
    }

    private var on: [DeskNewsSource] { DeskNewsSource.allCases.filter(isOn) }

    /// Newest first, from the sources that are on.
    var headlines: [DeskHeadline] {
        on.flatMap { read[$0] ?? [] }.sorted { $0.at > $1.at }
    }

    /// Reads the sources that are on and due. One that fails keeps what it had.
    func refresh(now: Date = .now) async {
        for source in on where now >= nextRead[source] ?? .distantPast {
            nextRead[source] = now.addingTimeInterval(Self.every)
            do {
                read[source] = try await load(source)
                failed.remove(source)
            } catch {
                failed.insert(source)
                nextRead[source] = now.addingTimeInterval(Self.afterFailure)
            }
        }
    }

    func brief(now: Date = .now) -> DeskNewsBrief {
        guard !on.isEmpty else { return .off }
        let recent = headlines.filter { now.timeIntervalSince($0.at) <= Self.recent }
        if let newest = recent.first {
            return DeskNewsBrief(said: "\(newest.source.title): \(newest.title)", sources: recent.prefix(5).map(\.link))
        }
        if on.contains(where: { read[$0] == nil }) { return DeskNewsBrief(said: String(localized: "The news couldn’t be read just now.")) }
        return DeskNewsBrief(said: String(localized: "Nothing new from \(on.map(\.title).formatted(.list(type: .and))) in the last 3 days."))
    }

    // MARK: Asked in the chat

    private static let questionWords: Set<String> = [
        "news", "headline", "headlines", "what", "whats", "what's", "is", "are", "the", "any", "new", "newest", "latest", "today", "today's",
        "recent", "there", "show", "me", "tell", "about", "anything", "in", "from", "of", "on", "fed", "sec", "federal", "reserve", "do",
        "you", "have", "read", "got", "give", "a", "and", "or", "please", "official", "this", "week",
    ]

    /// Only asks for the news: every word is about that, so "add a news
    /// page" goes its usual way.
    static func isAsked(_ text: String) -> Bool {
        let words = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && $0 != "'" }.map(String.init)
        return words.contains { ["news", "headline", "headlines"].contains($0) } && words.allSatisfy(questionWords.contains)
    }

    /// The newest headlines as published, never a model's telling of them.
    func answer(now: Date = .now) -> String {
        let shown = headlines.prefix(5)
        guard !shown.isEmpty else { return brief(now: now).said }
        let lines = shown.map { "\($0.title) (\($0.source.title), \(DeskWords.timeAgo($0.at, now: now)))\n\($0.link.absoluteString)" }
        return String(localized: "The newest official news:") + "\n\n" + lines.joined(separator: "\n\n") + "\n\n"
            + String(localized: "It doesn’t change what the desk buys or sells.")
    }

    // MARK: Reading a feed

    /// A few plain requests an hour, well under the SEC's ten a second, and
    /// it says it's an app, as the SEC asks.
    nonisolated static func fetch(_ source: DeskNewsSource) async throws -> [DeskHeadline] {
        var all: [DeskHeadline] = []
        for feed in source.feeds {
            var request = URLRequest(url: feed, timeoutInterval: 20)
            request.setValue("MuxBot/1.0 (news reader)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            all += try headlines(data, source: source)
        }
        var seen: Set<URL> = []
        return Array(all.sorted { $0.at > $1.at }.filter { seen.insert($0.link).inserted }.prefix(20))
    }

    /// Titles, links and dates only. A link to anywhere but the publisher's
    /// own site is left out.
    nonisolated static func headlines(_ data: Data, source: DeskNewsSource) throws -> [DeskHeadline] {
        let reader = FeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { throw URLError(.cannotParseResponse) }
        let dates = DateFormatter()
        dates.locale = Locale(identifier: "en_US_POSIX")
        dates.dateFormat = "EEE, d MMM yyyy HH:mm:ss zzz"
        return reader.items.compactMap { item in
            let title = plain(item["title"] ?? "")
            guard !title.isEmpty, let at = dates.date(from: plain(item["pubDate"] ?? "")),
                  var parts = URLComponents(string: plain(item["link"] ?? "")), let host = parts.host?.lowercased(),
                  host == source.host || host.hasSuffix(".\(source.host)") else { return nil }
            parts.scheme = "https"
            return parts.url.map { DeskHeadline(source: source, title: title, link: $0, at: at) }
        }
    }

    /// One line of plain text.
    nonisolated private static func plain(_ text: String) -> String {
        String(text.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(400))
    }
}

/// An RSS feed's items, each as its own elements' text.
private final class FeedReader: NSObject, XMLParserDelegate {
    private(set) var items: [[String: String]] = []
    private(set) var isFeed = false
    private var item: [String: String]?
    private var element = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if name == "rss" { isFeed = true }
        if name == "item" { item = [:] }
        element = name
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item", let done = item {
            items.append(done)
            item = nil
        }
        element = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { add(string) }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { add(String(decoding: block, as: UTF8.self)) }

    private func add(_ text: String) {
        guard item != nil, !element.isEmpty else { return }
        item?[element, default: ""] += text
    }
}

// MARK: - The list

/// The headlines, and a switch for each source.
struct DeskNewsView: View {
    @Bindable var news: DeskNews
    var isSample = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Text("Official news").font(AppFont.headline()).accessibilityAddTraits(.isHeader)
                ForEach(DeskNewsSource.allCases) { source in
                    Toggle(isOn: Binding(get: { news.isOn(source) }, set: { news.set(source, on: $0) })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.title).font(AppFont.body())
                            Text(news.isOn(source) && news.failed.contains(source) ? String(localized: "Couldn’t be read just now.") : source.detail)
                                .font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                }
                Text(credit).font(AppFont.footnote()).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Divider()
                ForEach(news.headlines.prefix(12)) { headline in
                    Link(destination: headline.link) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(headline.title).font(AppFont.footnote(.semibold)).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(headline.source.title), \(DeskWords.timeAgo(headline.at))")
                                .font(AppFont.caption()).foregroundStyle(Color.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
            .padding(Spacing.lg)
        }
        .frame(minWidth: 320, idealWidth: 400, minHeight: 320, idealHeight: 480)
        // Read again when a source is switched on.
        .task(id: DeskNewsSource.allCases.map(news.isOn)) { await news.refresh() }
    }

    private var credit: String {
        let source = String(localized: "From the publishers’ own public feeds. They have no connection to this app. News doesn’t change what the desk buys or sells.")
        return isSample ? String(localized: "These headlines are real; the example desk’s own news is made up.") + " " + source : source
    }
}

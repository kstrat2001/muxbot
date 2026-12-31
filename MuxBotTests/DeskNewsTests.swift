import Foundation
import Testing
@testable import MuxBot

/// The desk's official news: read from a feed, switched per source, told to
/// the team and never traded on.
@Suite(.serialized) @MainActor
struct DeskNewsTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)   // 15 January 2027, 08:00 UTC

    private func fresh() -> UserDefaults {
        let name = "desk-news-tests-\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    private func headline(_ source: DeskNewsSource, _ title: String, hoursAgo: Double) -> DeskHeadline {
        DeskHeadline(source: source, title: title, link: URL(string: "https://www.\(source.host)/\(title.count)-\(Int(hoursAgo))")!,
                     at: now.addingTimeInterval(-hoursAgo * 3600))
    }

    @Test func aFeedIsReadWithEitherKindOfDateAndOnlyItsOwnLinks() throws {
        let feed = """
        <?xml version="1.0" encoding="utf-8"?><rss version="2.0"><channel><title>All</title><link>https://www.sec.gov</link>
        <item><title><![CDATA[SEC Proposes
          a Rule]]></title><link><![CDATA[http://www.sec.gov/newsroom/a]]></link><pubDate>Thu, 14 Jan 2027 16:15:00 -0500</pubDate></item>
        <item><title>Second &amp; last</title><link>https://www.sec.gov/newsroom/b</link><pubDate>Thu, 14 Jan 2027 21:15:00 GMT</pubDate></item>
        <item><title>Elsewhere</title><link>https://example.com/sec.gov</link><pubDate>Thu, 14 Jan 2027 21:15:00 GMT</pubDate></item>
        <item><title>No date</title><link>https://www.sec.gov/newsroom/c</link></item>
        </channel></rss>
        """
        let read = try DeskNews.headlines(Data(feed.utf8), source: .sec)
        #expect(read.map(\.title) == ["SEC Proposes a Rule", "Second & last"])
        #expect(read.map(\.link.absoluteString) == ["https://www.sec.gov/newsroom/a", "https://www.sec.gov/newsroom/b"])
        #expect(read.first?.at == read.last?.at)
        #expect(throws: (any Error).self) { try DeskNews.headlines(Data("<html><body>Denied</body></html>".utf8), source: .sec) }
    }

    @Test func eachSourceIsOnUntilYouSwitchItOffAndStaysOff() async {
        let defaults = fresh()
        let (fed, sec) = (headline(.fed, "Minutes", hoursAgo: 5), headline(.sec, "A new rule", hoursAgo: 2))
        let news = DeskNews(defaults: defaults) { $0 == .fed ? [fed] : [sec] }
        await news.refresh(now: now)
        #expect(news.headlines == [sec, fed])
        #expect(news.brief(now: now).said == "SEC: A new rule")
        news.set(.sec, on: false)
        #expect(news.headlines == [fed])
        #expect(!DeskNews(defaults: defaults) { _ in [] }.isOn(.sec))
        news.set(.fed, on: false)
        #expect(news.brief(now: now) == .off)
    }

    @Test func aFeedThatFailsIsSaidAndKeepsWhatItHad() async {
        let failing = DeskNews(defaults: fresh()) { _ in throw URLError(.timedOut) }
        await failing.refresh(now: now)
        #expect(failing.failed == [.fed, .sec])
        #expect(failing.brief(now: now).said == "The news couldn’t be read just now.")
        let old = DeskNews(defaults: fresh()) { [now] in [DeskHeadline(source: $0, title: "Old", link: $0.feeds[0], at: now.addingTimeInterval(-9 * 86_400))] }
        await old.refresh(now: now)
        #expect(old.brief(now: now).sources.isEmpty)
        #expect(old.brief(now: now).said.contains("last 3 days"))
    }

    @Test func onlyAskingForTheNewsIsAnsweredWithIt() {
        for text in ["Any news?", "What’s the latest news?", "show me the headlines", "news from the Fed today"] { #expect(DeskNews.isAsked(text)) }
        for text in ["add a news page", "change the headline to Hello", "what do you hold?", "build a site for local news"] { #expect(!DeskNews.isAsked(text)) }
    }

    @Test func theNewsIsToldToTheTeamAndChangesNoTrade() async throws {
        let start = Date(timeIntervalSince1970: 1_800_001_200)
        let later = start.addingTimeInterval(48 * 3600)
        func run(_ news: DeskNews?) async throws -> DeskState {
            let (store, project) = (DeskStore(folder: nil, canRun: true), UUID())
            var plan = DeskState.sample().setup.plan.onRealPrices
            plan.coins = ["BTC", "ETH"]
            _ = try store.approve(.start(plan), for: project, now: start)
            await DeskRunner(store: store, prices: WavyPrices(), news: news).check(project, now: later)
            return try #require(try store[project]?.get())
        }
        let item = DeskHeadline(source: .fed, title: "Rates stay the same", link: URL(string: "https://www.federalreserve.gov/x")!, at: later.addingTimeInterval(-3600))
        let news = DeskNews(defaults: fresh()) { $0 == .fed ? [item] : [] }
        let (with, without) = (try await run(news), try await run(nil))
        #expect(!with.trades.isEmpty && with.trades == without.trades && with.account == without.account)
        #expect(with.lastCheck?.notes.first { $0.bot == DeskRole.research.name }?.sources == [item.link])
        #expect(DeskTeamView.said(.research, state: with, step: nil) == "Federal Reserve: Rates stay the same")
        #expect(DeskTeamView.said(.research, state: without, step: nil) == "The news is switched off.")
    }
}

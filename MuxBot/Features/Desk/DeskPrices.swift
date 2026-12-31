import DeskEngine
import Foundation

typealias DeskBar = Bar

/// Where a desk's prices come from: finished hourly bars, and the funding
/// due in each hour. Times are seconds since 1970, `to` isn't included.
protocol DeskPriceSource: Sendable {
    func bars(_ coin: String, from: Int, to: Int) async throws -> [Int: DeskBar]
    func funding(_ coin: String, from: Int, to: Int) async throws -> [Int: Double]
}

/// Hyperliquid's public market data: read-only, no account, no key, and no
/// order call. Off unless you build Mux Bot yourself and turn it on
/// (`DeskRunner.isAvailable`): you then use it under its own terms, from your
/// own connection. It allows 1,200 points a minute; a request costs 20 or more.
struct HyperliquidPrices: DeskPriceSource {
    private static let url = URL(string: "https://api.hyperliquid.xyz/info")!

    private struct Candle: Decodable {
        var t: Int
        var o, h, l, c, v: String
    }
    private struct Rate: Decodable {
        var time: Int
        var fundingRate: String
    }

    static func bars(_ data: Data, from: Int, to: Int) throws -> [Int: DeskBar] {
        var bars: [Int: DeskBar] = [:]
        for candle in try JSONDecoder().decode([Candle].self, from: data) {
            let time = candle.t / 1000
            guard time >= from, time < to, time % DeskTrader.hour == 0,
                  let open = Double(candle.o), let high = Double(candle.h), let low = Double(candle.l),
                  let close = Double(candle.c), let volume = Double(candle.v) else { continue }
            // Its volume is in coins; the engine counts dollars.
            bars[time] = Bar(open: open, high: high, low: low, close: close, volume: volume * close)
        }
        return bars
    }

    static func funding(_ data: Data) throws -> (rates: [Int: Double], last: Int?) {
        let rows = try JSONDecoder().decode([Rate].self, from: data)
        var rates: [Int: Double] = [:]
        for row in rows {
            let time = row.time / 1000
            rates[time - time % DeskTrader.hour] = Double(row.fundingRate)
        }
        return (rates, rows.map(\.time).max())
    }

    func bars(_ coin: String, from: Int, to: Int) async throws -> [Int: DeskBar] {
        let request: [String: Any] = ["coin": coin, "interval": "1h", "startTime": from * 1000, "endTime": to * 1000 - 1]
        return try Self.bars(await ask(["type": "candleSnapshot", "req": request]), from: from, to: to)
    }

    func funding(_ coin: String, from: Int, to: Int) async throws -> [Int: Double] {
        var rates: [Int: Double] = [:]
        var start = from * 1000
        let end = to * 1000
        // It answers 500 hours at a time.
        while start < end {
            let page = try Self.funding(await ask(["type": "fundingHistory", "coin": coin, "startTime": start, "endTime": end - 1]))
            rates.merge(page.rates) { $1 }
            guard let last = page.last, last >= start else { break }
            start = last + 1
        }
        return rates
    }

    private func ask(_ body: [String: Any]) async throws -> Data {
        var request = URLRequest(url: Self.url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("price-reader/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

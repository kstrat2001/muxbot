import DeskEngine
import Foundation

// desk-replay <prices folder> <settings.json> <from> <to> <output folder> [balance] [random runs]
//
// Dates are YYYY-MM-DD, UTC; `to` isn't included. The folder has two files
// per coin: BTC.csv, with time,open,high,low,close,volume, and
// BTC.funding.csv, with time,rate. Time is when the bar opens, in
// milliseconds since 1970; volume is in dollars. Prices from before `from`
// only teach the averages. Writes report.json and equity.csv.

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

/// The numbers on each line; a first line that isn't numbers is a heading.
func rows(_ file: URL, columns: Int) throws -> [(time: Int, values: [Double])] {
    let lines = try String(contentsOf: file, encoding: .utf8).split(whereSeparator: \.isNewline)
    return lines.enumerated().compactMap { index, line in
        let numbers = line.split(separator: ",", omittingEmptySubsequences: false).map { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard numbers.count >= columns, !numbers.prefix(columns).contains(nil) else {
            if index == 0 { return nil }
            fail("\(file.lastPathComponent) line \(index + 1): expected \(columns) numbers")
        }
        let time = Int(numbers[0]!)
        return (time / 1000, numbers.dropFirst().prefix(columns - 1).map { $0! })
    }
}

func date(_ text: String) -> Int {
    guard let date = try? Date(text, strategy: .iso8601.year().month().day()) else { fail("Not a date: \(text)") }
    return Int(date.timeIntervalSince1970)
}

let arguments = Array(CommandLine.arguments.dropFirst())
guard (5...7).contains(arguments.count) else {
    fail("desk-replay <prices folder> <settings.json> <from YYYY-MM-DD> <to YYYY-MM-DD> <output folder> [balance] [random runs]")
}
guard let balance = arguments.count > 5 ? Double(arguments[5]) : 100_000 else { fail("Not a balance: \(arguments[5])") }
guard let randomRuns = arguments.count > 6 ? Int(arguments[6]) : 200, randomRuns >= 0 else { fail("Not a number of runs: \(arguments[6])") }

do {
    let settings = try JSONDecoder().decode(Settings.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
    var history = History(bars: [:])
    for file in try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: arguments[0]), includingPropertiesForKeys: nil)
    where file.pathExtension == "csv" {
        let name = file.deletingPathExtension().lastPathComponent
        if name.hasSuffix(".funding") {
            let rates = try rows(file, columns: 2).map { ($0.time, $0.values[0]) }
            history.funding[String(name.dropLast(8))] = Dictionary(rates) { $1 }
        } else {
            let bars = try rows(file, columns: 6).map { ($0.time, Bar(open: $0.values[0], high: $0.values[1], low: $0.values[2], close: $0.values[3], volume: $0.values[4])) }
            history.bars[name] = Dictionary(bars) { $1 }
        }
    }
    var report = try await Replay.run(history, settings: settings, startingBalance: balance,
                                      from: date(arguments[2]), to: date(arguments[3]), randomRuns: randomRuns)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    let output = URL(fileURLWithPath: arguments[4])
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let lines = report.values.map { "\($0.time * 1000),\($0.value),\($0.held)" }
    try Data((["time,value,held"] + lines).joined(separator: "\n").appending("\n").utf8).write(to: output.appendingPathComponent("equity.csv"))
    report.values = []
    try encoder.encode(report).write(to: output.appendingPathComponent("report.json"))
} catch let problem as Replay.Problem {
    switch problem {
    case .noPrices: fail("No prices between those dates.")
    case let .gap(coin, time): fail("\(coin) has a gap after \(Date(timeIntervalSince1970: Double(time)).ISO8601Format()).")
    case let .price(coin, time): fail("\(coin) has a price that can't be real at \(Date(timeIntervalSince1970: Double(time)).ISO8601Format()).")
    case let .noFunding(coin): fail("\(coin).funding.csv is missing.")
    }
} catch {
    fail("\(error)")
}

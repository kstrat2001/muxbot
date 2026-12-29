import Foundation
import Testing
@testable import MuxBot

/// The trading desk's state file: read strictly, figured plainly, and
/// worded without promises.
struct DeskStateTests {
    private func json(_ state: DeskState) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: DeskState.encoder.encode(state)) as? [String: Any])
    }

    private func data(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    @Test func theSampleReadsBackAsWritten() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sample = DeskState.sample(now: now)
        let read = try DeskState.read(DeskState.encoder.encode(sample))
        #expect(read == sample)
    }

    @Test func aNewerOrMissingSchemaIsRefused() throws {
        var object = try json(.sample())
        object["schema_version"] = DeskState.schema + 1
        #expect(throws: DeskState.ReadError.newerSchema(DeskState.schema + 1)) { try DeskState.read(data(object)) }
        object["schema_version"] = nil
        #expect(throws: DeskState.ReadError.missingSchema) { try DeskState.read(data(object)) }
    }

    @Test func anUnknownKeyIsRefusedByItsPath() throws {
        var object = try json(.sample())
        var setup = try #require(object["setup"] as? [String: Any])
        setup["leverage"] = 10
        object["setup"] = setup
        #expect(throws: DeskState.ReadError.unknownKey("setup.leverage")) { try DeskState.read(data(object)) }

        object = try json(.sample())
        var positions = try #require(object["positions"] as? [[String: Any]])
        positions[0]["stop"] = 1
        object["positions"] = positions
        #expect(throws: DeskState.ReadError.unknownKey("positions[].stop")) { try DeskState.read(data(object)) }
    }

    @Test func aMissingFigureIsRefusedNotGuessed() throws {
        var object = try json(.sample())
        var account = try #require(object["account"] as? [String: Any])
        account["value"] = nil
        object["account"] = account
        #expect(throws: DeskState.ReadError.missing("account.value")) { try DeskState.read(data(object)) }
    }

    @Test func figuresComeFromTheStateAlone() {
        var state = DeskState.sample()
        state.setup.startingBalance = 100_000
        state.setup.maxHeldMultiple = 1.5
        state.setup.lossLimitPercent = 20
        state.account.value = 90_000
        state.account.highestValue = 100_000
        state.positions = [.init(coin: "ETH", size: 10, averagePrice: 3_000, price: 2_500)]
        #expect(state.change == -10_000)
        #expect(state.changePercent == -10)
        #expect(state.maxHeld == 135_000)
        #expect(state.held == 25_000)
        #expect(state.openGain == -5_000)
        #expect(state.lossLimitValue == 80_000)
        #expect(abs(state.percentToLossLimit - 100.0 / 9) < 1e-9)
        state.account.highestValue = 110_000
        #expect(state.lossLimitValue == 88_000, "measured from the highest value, not the start")
        state.account.value = 70_000
        #expect(state.percentToLossLimit == 0, "never below zero once the limit is reached")
    }

    @Test func aRunningDeskWithOldPricesIsBehind() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = DeskState.sample(now: now)
        state.setup.checkEveryHours = 4
        state.updatedAt = now.addingTimeInterval(-5 * 3600)
        #expect(!state.isBehind(now: now))
        state.updatedAt = now.addingTimeInterval(-7 * 3600)
        #expect(state.isBehind(now: now))
        #expect(DeskWords.kind(state, now: now) == .failed)
        #expect(DeskWords.statusSentence(state, now: now)?.contains("behind") == true)
        state.status = .stopped
        #expect(!state.isBehind(now: now), "a stopped desk isn't behind")
    }

    @Test func aPauseSaysWhoAndWhyAndThatResumingNeedsYou() throws {
        var state = DeskState.sample()
        state.status = .paused
        state.pause = .init(by: "Risk Watch", reason: "The exchange news rule applies.", at: .now)
        let sentence = try #require(DeskWords.statusSentence(state))
        #expect(sentence.contains("Risk Watch"))
        #expect(sentence.contains("The exchange news rule applies."))
        #expect(sentence.contains("Approve"))
    }

    @Test func theWordsMakeNoPromises() {
        let words = [DeskWords.riskNotice, DeskWords.statusSentence(.sample()) ?? ""].joined(separator: " ").lowercased()
        for banned in ["profit", "proven", "safe", "passive income", "win rate", "guarantee"] {
            #expect(!words.contains(banned), "\(banned)")
        }
        #expect(DeskWords.riskNotice.contains("simulated"))
        #expect(DeskWords.riskNotice.contains("isn't financial advice"))
        #expect(DeskWords.riskNotice.contains("your own responsibility"))
    }
}

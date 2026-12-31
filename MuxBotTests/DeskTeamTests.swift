import Foundation
import SwiftData
import Testing
@testable import MuxBot

/// The desk stays beside the chat for every bot on its team.
@Suite(.serialized) @MainActor
struct DeskTeamTests {
    @Test func everyBotOnTheTeamShowsTheSameDesk() throws {
        let container = try SharedModelContainer.inMemory()
        let store = BotStore(context: container.mainContext)
        let desk = store.addSampleDesk()
        let team = store.team(of: desk)
        #expect(team.count == DeskRole.allCases.count)
        for bot in team { #expect(Desk.desk(of: bot, in: store)?.id == desk.id) }

        let site = store.add(name: "Portfolio site", instructions: "")
        let helper = store.addMember(name: DeskRole.risk.name, instructions: "", to: site)
        #expect(Desk.desk(of: site, in: store) == nil)
        #expect(Desk.desk(of: helper, in: store) == nil, "another project's bot, whatever its name")

        store.archive(desk)
        for bot in team { #expect(Desk.desk(of: bot, in: store) == nil) }
    }
}

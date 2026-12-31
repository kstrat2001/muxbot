import Foundation
import SwiftData
import Testing
@testable import MuxBot

/// Teams are a feature of a project: the project's own bot leads, and its
/// members have their own threads and share its work copy.
@Suite(.serialized) @MainActor
struct TeamTests {
    @Test func membersShareTheProjectsWorkCopyAndKeepTheirOwnThreads() {
        let store = TestStore.fresh()
        let desk = store.add(name: "Desk", instructions: "Trading desk")
        let analyst = store.addMember(name: "Market Analyst", instructions: "Reads prices", to: desk)
        #expect(analyst.projectId == desk.id && analyst.isTeamMember)
        #expect(desk.projectKey == desk.id && !desk.isTeamMember)

        desk.workspaceName = "desk-1a2b"
        desk.folderName = "trading-desk"
        #expect(analyst.workspaceName == "desk-1a2b", "a member works in its project's copy")
        #expect(analyst.folderName == "trading-desk")
        analyst.workspaceName = "desk-2"
        #expect(desk.workspaceName == "desk-2", "one copy for the team, whoever sets it")

        store.append(.user, "how's the market?", to: store.conversation(for: .bot(analyst.id)))
        #expect(!(store.conversation(for: .bot(desk.id)).messages ?? []).contains { $0.content == "how's the market?" })
    }

    @Test func aMemberOfAMemberJoinsTheProjectNotATeamInsideATeam() {
        let store = TestStore.fresh()
        let desk = store.add(name: "Desk", instructions: "")
        let analyst = store.addMember(name: "Market Analyst", instructions: "", to: desk)
        let watch = store.addMember(name: "Risk Watch", instructions: "", to: analyst)
        #expect(watch.projectId == desk.id)
        #expect(store.team(of: watch).map(\.id) == [desk.id, analyst.id, watch.id])
        #expect(store.team(of: desk).map(\.id) == [desk.id, analyst.id, watch.id])
        #expect(store.members(of: analyst).isEmpty)
    }

    @Test func archivingHidingAndRestoringCarryTheWholeTeam() {
        let store = TestStore.fresh()
        let desk = store.add(name: "Desk", instructions: "")
        let analyst = store.addMember(name: "Market Analyst", instructions: "", to: desk)

        let run = store.proposeRun(task: "read the market", crew: .researcher, on: analyst)
        store.apply(.approve, to: run)
        #expect(BotStore.archiveBlocker(desk) != nil, "a member's run going holds the project")
        store.apply(.stop, to: run)
        #expect(BotStore.archiveBlocker(desk) == nil)

        store.archive(desk)
        #expect(desk.isArchived && analyst.isArchived)
        store.restore(analyst)
        #expect(!desk.isArchived && !analyst.isArchived, "a member never comes back into an archived project")

        store.hide(desk)
        #expect(desk.isHidden && analyst.isHidden)
    }

    @Test func deletingAProjectDeletesItsTeamAndAMemberGoesAlone() {
        let store = TestStore.fresh()
        let desk = store.add(name: "Desk", instructions: "")
        let analyst = store.addMember(name: "Market Analyst", instructions: "", to: desk)
        let watch = store.addMember(name: "Risk Watch", instructions: "", to: desk)
        desk.workspaceName = "desk-1"

        store.delete(watch)
        #expect(store.bot(id: watch.id) == nil)
        #expect(store.bot(id: desk.id) != nil && desk.workspaceName == "desk-1", "the project's copy stays")

        let analystId = analyst.id
        store.delete(desk)
        #expect(store.bot(id: analystId) == nil)
    }

    @Test func aTeamIsClosedToHandOffs() {
        let store = TestStore.fresh()
        let site = store.add(name: "site", instructions: "")
        let desk = store.add(name: "Desk", instructions: "")
        let analyst = store.addMember(name: "Market Analyst", instructions: "", to: desk)
        let all = store.allBots()

        #expect(Set(BotStore.handOffCandidates(speaker: analyst, among: all).map(\.id)) == [desk.id, analyst.id])
        #expect(Set(BotStore.handOffCandidates(speaker: desk, among: all).map(\.id)) == [desk.id, analyst.id])
        #expect(BotStore.handOffCandidates(speaker: site, among: all).map(\.id) == [site.id], "no way into a team from outside")
        #expect(Set(BotStore.handOffCandidates(speaker: nil, among: all).map(\.id)) == [site.id, desk.id],
                "the guide reaches a team's lead, never its members")
    }

    @Test func theSidebarListsMembersUnderTheirProject() {
        struct Row { var id: UUID; var project: UUID? }
        let site = Row(id: UUID(), project: nil)
        let desk = Row(id: UUID(), project: nil)
        let analyst = Row(id: UUID(), project: desk.id)
        let orphan = Row(id: UUID(), project: UUID())
        let rows = SidebarLayout.teamOrder([desk, site, analyst, orphan], id: \.id, projectId: \.project)
        #expect(rows.map(\.bot.id) == [desk.id, analyst.id, site.id, orphan.id])
        #expect(rows.map(\.isMember) == [false, true, false, true])
    }
    @Test func aTeamIsOneRowUntilOpened() {
        struct Row { var id: UUID; var project: UUID? }
        let desk = Row(id: UUID(), project: nil)
        let analyst = Row(id: UUID(), project: desk.id)
        let reviewer = Row(id: UUID(), project: desk.id)
        let orphan = Row(id: UUID(), project: UUID())
        let rows = SidebarLayout.teamOrder([desk, analyst, reviewer, orphan], id: \.id, projectId: \.project)
        func shown(open: Set<UUID> = [], stays: UUID? = nil) -> [SidebarLayout.TeamRow<Row>] {
            SidebarLayout.folding(rows, id: \.id, projectId: \.project, open: open) { $0.id == stays }
        }
        #expect(shown().map(\.bot.id) == [desk.id, orphan.id])
        #expect(shown().map(\.folded) == [2, 0])
        #expect(shown().map(\.teamSize) == [2, 0])
        #expect(shown(stays: reviewer.id).map(\.bot.id) == [desk.id, reviewer.id, orphan.id], "the one you’re chatting with")
        #expect(shown(stays: reviewer.id).first?.folded == 1)
        #expect(shown(open: [desk.id]).map(\.bot.id) == [desk.id, analyst.id, reviewer.id, orphan.id])
        #expect(shown(open: [desk.id]).first?.folded == 0)
    }
}

import Foundation
import SwiftData

/// The current store: the live model types. V6 adds the project a bot is on
/// the team of (`Bot.projectId`, optional: nil means the bot is its own
/// project), so V5 → V6 is lightweight.
enum SchemaV6: VersionedSchema {
    static let versionIdentifier = Schema.Version(6, 0, 0)
    static var models: [any PersistentModel.Type] {
        [ChatConversation.self, ChatMessage.self, Bot.self,
         BotTask.self, BotResource.self, BotRun.self]
    }
}

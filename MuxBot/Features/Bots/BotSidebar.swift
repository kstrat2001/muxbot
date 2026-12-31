import SwiftUI
import SwiftData

/// The macOS / iPad sidebar (`SidebarLayout`): Mux Bot featured on top, then
/// each bot (character, name, unread dot, status), "New bot", then Activity.
struct BotSidebar: View {
    @Environment(AppRouter.self) private var router
    @Environment(FleetConnection.self) private var connection
    @Environment(\.modelContext) private var modelContext
    /// Archived bots are out of the list (`ArchivedBotsView`), hidden ones
    /// under Hidden Bots at the bottom;
    /// a hidden one comes back while something waits on you.
    @Query(sort: \Bot.createdAt) private var allBots: [Bot]
    @State private var showHidden = false
    /// Projects whose team is open in the list, remembered on this device.
    @AppStorage("openTeams") private var openTeams = ""
    private var bots: [Bot] { allBots.filter(BotStore.isListed) }
    private var archived: [Bot] { allBots.filter(\.isArchived) }
    /// Hidden and not back up top for something waiting on you.
    private var hidden: [Bot] { allBots.filter { $0.isHidden && !BotStore.isListed($0) } }
    @Query(sort: \ChatConversation.createdAt) private var threads: [ChatConversation]

    var body: some View {
        @Bindable var router = router
        list
        #if DEBUG && os(macOS)
            .task { if UserDefaults.standard.bool(forKey: "renderSidebarRows") { Self.renderRows(bots) } }
        #endif
    }

    private var list: some View {
        @Bindable var router = router
        return ScrollViewReader { proxy in List(selection: $router.sidebar) {
            Section {
                Button { router.sidebar = .lead } label: {
                    LeadBotTile(selected: router.sidebar == .lead, unread: unread(nil))
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
                .botContextMenu(nil)   // ⌘1 (Go menu) opens it from the keyboard
            }
            Section {
                ForEach(teamRows, id: \.bot.id) { entry in
                    let bot = entry.bot
                    Self.row(name: bot.name, look: bot.look, id: bot.id, unread: unread(bot.id) || (entry.folded > 0 && foldedUnread(bot)),
                             state: NeedsYou.shownState(bot), line: Desk.line(for: bot),
                             team: entry.teamSize == 0 ? nil : TeamFold(name: bot.name, folded: entry.folded, isOpen: openTeamIds.contains(bot.id)) { toggleTeam(bot) })
                        .padding(.leading, entry.isMember ? Spacing.lg : 0)
                        #if os(macOS)
                        .modifier(SidebarInfoButton(bot: bot))   // inside the row, so the tag stays outermost
                        #endif
                        .tag(SidebarItem.bot(bot.id))
                        .id(bot.id)
                        .help(Self.waitingText(bot) ?? bot.name)
                        .accessibilityValue(Self.waitingText(bot) ?? "")
                        .botContextMenu(bot)
                }
                // One way in: projects first, a bot with no project last.
                Button { router.showStartProject = true } label: {
                    plainRow(NewEntry.rowTitle, systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.secondaryText)
                if allBots.isEmpty {
                    Button { BotStore(context: modelContext).addExample() } label: {
                        plainRow("Add an example bot", systemImage: "sparkles")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondaryText)
                }
            } header: {
                Text("Bots")
            }
            if !hidden.isEmpty {
                // Hidden bots open in place, at the bottom of the list, and
                // keep working; one waiting on you is back up top meanwhile.
                Section {
                    DisclosureGroup(isExpanded: $showHidden) {
                        ForEach(hidden) { bot in
                            Self.row(name: bot.name, look: bot.look, id: bot.id, unread: unread(bot.id), state: NeedsYou.shownState(bot))
                                .tag(SidebarItem.bot(bot.id))
                                .id(bot.id)
                                .botContextMenu(bot)
                        }
                    } label: {
                        HStack {
                            Text("Hidden Bots")
                            Spacer(minLength: 0)
                            Text("\(hidden.count)").foregroundStyle(Color.secondaryText).monospacedDigit()
                        }
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Section {
                plainRow("Activity", systemImage: "waveform.path.ecg").tag(SidebarItem.activity)
                if !archived.isEmpty {
                    Button { router.showPutAway = .archived } label: {
                        plainRow("Archived", systemImage: "archivebox")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityValue("\(archived.count)")
                }
            }
        }
        .toolbar {
            // New is always one tap away (also File › New… ⌘N).
            ToolbarItem {
                Button(NewEntry.rowTitle, systemImage: "plus") { router.showStartProject = true }
                    .help("New (⌘N)")
            }
            ToolbarItem {
                #if os(iOS)
                Button("Settings", systemImage: "gearshape") { router.showSettings = true }
                #else
                Button("darkmux", systemImage: connection.isPaired ? "link.circle.fill" : "link.circle") { router.showPairing = true }
                    .help(connection.isPaired ? "Paired with darkmux" : "Pair with darkmux")
                #endif
            }
        }
        .onChange(of: router.sidebar) { router.path = [] }
        // ⌘I: Bot info is a popover on the bot's row, so the row is
        // scrolled into view (and built) first, never shown later.
        .onChange(of: router.infoBotId) { if let id = router.infoBotId { proxy.scrollTo(id) } }
        }
    }

    private var teamRows: [SidebarLayout.TeamRow<Bot>] {
        SidebarLayout.folding(SidebarLayout.teamOrder(bots, id: \.id, projectId: \.projectId),
                              id: \.id, projectId: \.projectId, open: openTeamIds) { bot in
            router.sidebar == .bot(bot.id) || NeedsYou.shownState(bot) == .needsYou
        }
    }

    private var openTeamIds: Set<UUID> { Set(openTeams.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }

    /// Folding a team while you're chatting with one of it goes back to the
    /// project's own chat, so the list is one row again.
    private func toggleTeam(_ project: Bot) {
        var open = openTeamIds
        if open.remove(project.id) == nil {
            open.insert(project.id)
        } else if case let .bot(id)? = router.sidebar, bots.contains(where: { $0.id == id && $0.projectId == project.id }) {
            router.sidebar = .bot(project.id)
        }
        openTeams = open.map(\.uuidString).sorted().joined(separator: ",")
    }

    /// A folded team's news shows on its project's row.
    private func foldedUnread(_ project: Bot) -> Bool {
        bots.contains { $0.projectId == project.id && unread($0.id) }
    }

    private func unread(_ botId: UUID?) -> Bool {
        let selected: Bool = switch router.sidebar {
        case .lead?: botId == nil
        case let .bot(id)?: botId == id
        default: false
        }
        return !selected && (threads.first { $0.roleId == botId }?.hasUnread ?? false)
    }

    /// Avatar size in the sidebar: big enough on the Mac for the face to
    /// read next to the name; iPad lists keep their compact size.
    #if os(macOS)
    static let avatarSize: CGFloat = 38
    static let rowPadding: CGFloat = 4
    #else
    static let avatarSize: CGFloat = 26
    static let rowPadding: CGFloat = 0
    #endif

    static func row(name: String, look: BotLook, id: UUID?, unread: Bool, state: BotState?, line: String? = nil,
                    team: TeamFold? = nil) -> some View {
        HStack(spacing: Spacing.sm) {
            BotAvatarView(look: look, mood: state.map(AvatarMood.init) ?? .idle, size: Self.avatarSize, blinkId: id)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).lineLimit(1)
                if let line { Text(line).font(AppFont.caption()).foregroundStyle(Color.secondaryText).lineLimit(1) }
            }
            Spacer(minLength: 0)
            // macOS: the (i) sits before the badges, side by side, never on top.
            if let id { SidebarInfoGlyph(botId: id, name: name) }
            if unread {
                Circle().fill(Color.brandBlue).frame(width: 8, height: 8).accessibilityLabel("Unread")
            }
            if let state, state != .ready {
                StatusBadge(kind: state.kind)
            }
            if let team { team }
        }
        .padding(.vertical, Self.rowPadding)
    }

    /// A non-bot row (New bot, Activity) with its symbol in an avatar-wide
    /// slot, so its text lines up with the bot names.
    private func plainRow(_ title: String, systemImage: String) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: systemImage)
                .frame(width: Self.avatarSize)
            Text(title)
            Spacer(minLength: 0)
        }
        .padding(.vertical, Self.rowPadding)
    }

    #if DEBUG && os(macOS)
    /// `-renderSidebarRows YES`: draws the sidebar's rows (at 2x) to
    /// muxbot-sidebar-rows.png in the app's temp folder, for checking sizes
    /// without a screen capture.
    @MainActor
    static func renderRows(_ bots: [Bot]) {
        let rows = VStack(alignment: .leading, spacing: 2) {
            ForEach([(LeadBot.name, BotLook.lead, BotState?.none)] + bots.map { ($0.name, $0.look, Optional($0.state)) }, id: \.0) { item in
                HStack(spacing: Spacing.sm) {
                    BotAvatarView(look: item.1, mood: item.2.map(AvatarMood.init) ?? .idle, size: avatarSize)
                    Text(item.0)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, rowPadding)
            }
            HStack(spacing: Spacing.sm) {
                Image(systemName: "waveform.path.ecg").frame(width: avatarSize)
                Text("Activity")
                Spacer(minLength: 0)
            }
            .padding(.vertical, rowPadding)
        }
        .padding(12)
        .frame(width: 240, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        let renderer = ImageRenderer(content: rows)
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("muxbot-sidebar-rows.png"))
    }
    #endif

    /// "1 result waiting for you", "2 things waiting for you", "Running".
    static func waitingText(_ bot: Bot) -> String? {
        let runs = bot.runs ?? []
        let waiting = NeedsYou.waiting(runs)
        if waiting.count == 1 {
            switch waiting[0].phase {
            case .result: return "1 result waiting for you"
            case .proposed: return "1 dispatch waiting for your approval"
            default: return "1 thing waiting for you"
            }
        }
        if waiting.count > 1 { return "\(waiting.count) things waiting for you" }
        if runs.contains(where: { $0.phase == .running }) { return "Running" }
        return nil
    }
}

/// "+4" and an arrow on a project's row: opens and folds its team.
struct TeamFold: View {
    let name: String
    let folded: Int
    let isOpen: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: Spacing.xs) {
                if folded > 0 { Text("+\(folded)").font(AppFont.caption(.semibold)).monospacedDigit() }
                Image(systemName: "chevron.right")
                    .font(AppFont.caption(.semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(isOpen ? "Hide the team" : "Show the team")
        .accessibilityLabel(isOpen ? "Hide \(name)’s team" : "Show \(name)’s team")
    }
}

/// The (i) on a bot's sidebar row (macOS): the row reports hover here and
/// anchors Bot info's popover; `SidebarInfoGlyph` draws the button inside
/// the row, before its badges.
struct SidebarInfoButton: ViewModifier {
    let bot: Bot
    @Environment(AppRouter.self) private var router
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .environment(\.sidebarInfo, SidebarInfoContext(enabled: true, hovering: hovering))
            .onHover { hovering = $0 }
            .popover(isPresented: Binding(get: { router.infoBotId == bot.id },
                                          set: { if !$0, router.infoBotId == bot.id { router.infoBotId = nil } }),
                     arrowEdge: .trailing) {
                NavigationStack { BotInfoView(bot: bot) }
                    .frame(width: 440, height: 580)
            }
    }
}

struct SidebarInfoContext: Equatable {
    var enabled = false
    var hovering = false
}

extension EnvironmentValues {
    /// Whether this row shows an (i), and whether it's hovered.
    @Entry var sidebarInfo = SidebarInfoContext()
}

/// The (i) itself, shown while its row is hovered, selected or open.
struct SidebarInfoGlyph: View {
    let botId: UUID
    let name: String
    @Environment(\.sidebarInfo) private var info
    @Environment(AppRouter.self) private var router

    var body: some View {
        let open = router.infoBotId == botId
        if info.enabled, info.hovering || open || router.sidebar == .bot(botId) {
            Button { router.infoBotId = botId } label: {
                Image(systemName: open ? "info.circle.fill" : "info.circle")
            }
            .buttonStyle(.borderless)
            .help("Bot info (⌘I)")
            .accessibilityLabel("\(name) info")
        }
    }
}

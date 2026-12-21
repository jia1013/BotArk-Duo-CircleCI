import SwiftUI
import UIKit

enum BotArkTab: Hashable, CaseIterable {
    case chats
    case rooms
    case approvals
    case sync
    case workbench

    var label: String {
        switch self {
        case .chats: return String(localized: "Chats")
        case .rooms: return String(localized: "Rooms")
        case .approvals: return String(localized: "Approvals")
        case .sync: return String(localized: "Sync")
        case .workbench: return "工作台"
        }
    }

    var icon: String {
        switch self {
        case .chats: return "bubble.left.and.bubble.right.fill"
        case .rooms: return "person.3.fill"
        case .approvals: return "checkmark.shield.fill"
        case .sync: return "arrow.triangle.2.circlepath"
        case .workbench: return "square.grid.2x2.fill"
        }
    }
}

private struct DuoForwardText: Identifiable {
    let id = UUID()
    let text: String
}

private struct DuoForwardPicker: View {
    let store: BotArkStore
    let text: String
    let chatDrafts: [String: String]
    let roomDrafts: [String: String]
    let choose: (String, Bool) -> Void
    @State private var query = ""
    @Environment(\.dismiss) private var dismiss
    private var bots: [SyncedBot] {
        store.snapshot.bots.filter { bot in
            guard !bot.isStandaloneWeb else { return false }
            let alias = UserDefaults.standard.string(forKey: duoKey(bot, "name")) ?? ""
            return query.isEmpty || [bot.name, alias, bot.platformId.shortLabel].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }
    private var rooms: [SyncedRoom] {
        (store.snapshot.rooms ?? []).filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: String(text.prefix(220))).lineLimit(4).font(.subheadline)
                } footer: {
                    Text("仅将文字追加到目标草稿，确认后再手动发送。不含附件。独立网页机器人请用复制粘贴。")
                }
                if !bots.isEmpty {
                    Section("聊天") {
                        ForEach(bots) { bot in
                            Button { choose(bot.id, false) } label: {
                                HStack {
                                    BotAvatarView(bot: bot, status: store.status(for: bot), size: 34)
                                    VStack(alignment: .leading) {
                                        DuoName(bot: bot)
                                        Text(store.transportSummary(for: bot)).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if chatDrafts[bot.id]?.isEmpty == false { Text("追加").font(.caption).foregroundStyle(.secondary) }
                                }
                            }.foregroundStyle(.primary)
                        }
                    }
                }
                if !rooms.isEmpty {
                    Section("协作群") {
                        ForEach(rooms) { room in
                            Button { choose(room.id, true) } label: {
                                HStack {
                                    Image(systemName: "person.3.fill").frame(width: 34)
                                    Text(room.title)
                                    Spacer()
                                    if roomDrafts[room.id]?.isEmpty == false { Text("追加").font(.caption).foregroundStyle(.secondary) }
                                }
                            }.foregroundStyle(.primary)
                        }
                    }
                }
                if rooms.isEmpty && bots.isEmpty { Text("没有匹配的聊天或协作群").foregroundStyle(.secondary) }
            }
            .navigationTitle("转发到草稿").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "名称、备注、平台或群名")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
    }
}

struct RootTabView: View {
    @Bindable var store: BotArkStore
    @State private var selectedTab: BotArkTab = .chats
    @State private var activeChatBotId: String? = nil
    @State private var activeRoomId: String? = nil
    @State private var showQRScanner = false
    @State private var showAddHermes = false
    @State private var showAddPicker = false
    @State private var pendingWebPlatform: PlatformId? = nil
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var columns: NavigationSplitViewVisibility = .automatic
    @State private var secondID: String?
    @State private var chatColumn: NavigationSplitViewColumn = .sidebar
    @State private var roomColumn: NavigationSplitViewColumn = .sidebar
    @Binding var chatDrafts: [String: String]
    @Binding var roomDrafts: [String: String]

    @State private var forward: DuoForwardText?

    private func stageForward(_ text: String, id: String, room: Bool) {
        func append(_ old: String?) -> String {
            guard let old, !old.isEmpty else { return text }
            return old + "\n\n" + text
        }
        if room {
            guard store.snapshot.rooms?.contains(where: { $0.id == id }) == true else { return }
            roomDrafts[id] = append(roomDrafts[id])
            selectedTab = .rooms
            activeRoomId = id
            roomColumn = .detail
        } else {
            guard store.snapshot.bots.contains(where: { $0.id == id && !$0.isStandaloneWeb }) else { return }
            chatDrafts[id] = append(chatDrafts[id])
            selectedTab = .chats
            openBotDetail(id)
        }
        forward = nil
    }

    private func mirrorDraft(_ text: String, to id: String) {
        guard !text.isEmpty else { return }
        let existing = chatDrafts[id] ?? ""
        chatDrafts[id] = existing.isEmpty ? text : existing + "\n\n" + text
    }

    private func handlePickPlatform(_ platform: PlatformId) {
        if platform == .orca || platform == .dsBot { return }
        if platform == .hermes {
            showAddHermes = true
        } else {
            pendingWebPlatform = platform
        }
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            chats.tabItem { label(.chats) }.tag(BotArkTab.chats)
            rooms.tabItem { label(.rooms) }.tag(BotArkTab.rooms)
            ApprovalsView(store: store)
                .tabItem { label(.approvals) }.badge(store.pendingApprovals.count)
                .tag(BotArkTab.approvals)
            SyncSettingsView(store: store, showQRScanner: $showQRScanner, showAddHermes: $showAddHermes)
                .tabItem { label(.sync) }.tag(BotArkTab.sync)
            DuoWorkbench(store: store)
                .tabItem { label(.workbench) }.tag(BotArkTab.workbench)
        }
        .environment(store)
        .environment(\.duoForward, { text in forward = DuoForwardText(text: text) })
        .sheet(item: $forward) { item in
            DuoForwardPicker(store: store, text: item.text, chatDrafts: chatDrafts, roomDrafts: roomDrafts) { id, room in
                stageForward(item.text, id: id, room: room)
            }
        }
        .onChange(of: store.snapshot.bots.map(\.id)) { old, new in
            for id in old where id.hasPrefix("bot_ios_hermes_") && !new.contains(id) {
                chatDrafts.removeValue(forKey: id)
                if secondID == id { secondID = nil }
                if activeChatBotId == id { closeChat() }
            }
        }
        .sheet(isPresented: $showQRScanner) {
            QRScannerSheet(store: store)
        }
        .sheet(isPresented: $showAddHermes) {
            AddStandaloneHermesSheet(store: store)
        }
        .sheet(isPresented: $showAddPicker) {
            AddBotPickerSheet(
                store: store,
                onPickPlatform: handlePickPlatform,
                onOpenScanner: { showQRScanner = true }
            )
        }
        .sheet(item: $pendingWebPlatform) { platform in
            AddStandaloneWebBotSheet(
                store: store,
                platform: platform,
                onCreated: { created in
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
                        selectedTab = .chats
                        openBotDetail(created.id)
                    }
                },
                onSwitchToQR: { showQRScanner = true }
            )
        }
        #if DEBUG
        .task {
            switch ProcessInfo.processInfo.environment["BOTARK_TEST_TAB"] {
            case "approvals": selectedTab = .approvals
            case "sync": selectedTab = .sync
            default: break
            }
            if let openBot = ProcessInfo.processInfo.environment["BOTARK_TEST_OPEN_BOT"], !openBot.isEmpty {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if store.snapshot.bots.contains(where: { $0.id == openBot }) {
                    openBotDetail(openBot)
                }
            }
        }
        #endif
    }

    private func label(_ tab: BotArkTab) -> some View {
        Label(tab.label, systemImage: tab.icon)
    }

    private func openBotDetail(_ id: String) {
        secondID = nil
        activeChatBotId = id
        chatColumn = .detail
    }

    private func closeChat() {
        secondID = nil
        columns = .all
        activeChatBotId = nil
        chatColumn = .sidebar
    }

    private var hideListBar: Bool {
        sizeClass == .regular && columns == .detailOnly && activeChatBotId != nil
    }

    private var chats: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $chatColumn) {
            Group {
                if sizeClass == .regular, let id = secondID, secondID != activeChatBotId,
                   let other = store.snapshot.bots.first(where: { $0.id == id }) {
                    VStack(spacing: 0) {
                        if other.isStandaloneWeb {
                            StandaloneBotWebView(store: store, botId: id, onBack: { secondID = nil }).id(id)
                        } else {
                            ChatView(store: store, botId: id, onBack: { secondID = nil }, draft: Binding<String>(
                                get: { chatDrafts[id] ?? "" }, set: { chatDrafts[id] = $0 })).id(id)
                        }
                    }
                } else {
                    BotListView(store: store, showQRScanner: $showQRScanner, showAddPicker: $showAddPicker,
                                onPickPlatform: handlePickPlatform, onSelectBot: openBotDetail,
                                primaryID: activeChatBotId, onCompare: { secondID = $0 })
                }
            }
            .toolbar(removing: hideListBar ? .sidebarToggle : nil)
            .toolbar(hideListBar ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if sizeClass == .regular, secondID != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { secondID = nil } label: { Label("结束并排", systemImage: "list.bullet") }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        } detail: {
            Group {
                if let id = activeChatBotId {
                    if store.snapshot.bots.first(where: { $0.id == id })?.isStandaloneWeb == true {
                        StandaloneBotWebView(store: store, botId: id, onBack: closeChat,
                                             immersive: sizeClass == .regular && columns == .detailOnly).id(id)
                    } else {
                        ChatView(store: store, botId: id, onBack: closeChat, draft: Binding<String>(get: { chatDrafts[id] ?? "" }, set: { chatDrafts[id] = $0 })).id(id)
                    }
                } else {
                    ContentUnavailableView(BotArkTab.chats.label, systemImage: BotArkTab.chats.icon)
                }
            }
            .toolbar {
                if sizeClass == .regular, activeChatBotId != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { closeChat() } label: { Label("返回会话列表", systemImage: "chevron.backward") }
                    }
                    ToolbarItem(placement: .secondaryAction) {
                        Button {
                            withAnimation { columns = columns == .detailOnly ? .all : .detailOnly }
                        } label: {
                            Label(columns == .detailOnly ? "显示列表" : "沉浸阅读", systemImage: "sidebar.left")
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationSplitViewStyle(.balanced)
    }

    private var rooms: some View {
        NavigationSplitView(preferredCompactColumn: $roomColumn) {
            RoomsView(store: store, onOpenScanner: { showQRScanner = true }, onSelectRoom: { id in
                activeRoomId = id
                roomColumn = .detail
            })
            .navigationBarTitleDisplayMode(.inline)
        } detail: {
            Group {
                if let id = activeRoomId {
                    RoomChatView(store: store, roomId: id, onBack: {
                        activeRoomId = nil
                        roomColumn = .sidebar
                    }, draft: Binding<String>(get: { roomDrafts[id] ?? "" }, set: { roomDrafts[id] = $0 })).id(id)
                } else {
                    ContentUnavailableView(BotArkTab.rooms.label, systemImage: BotArkTab.rooms.icon)
                }
            }
            .toolbar {
                if sizeClass == .regular, activeRoomId != nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { activeRoomId = nil; roomColumn = .sidebar } label: {
                            Label("返回房间列表", systemImage: "chevron.backward")
                        }
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .navigationSplitViewStyle(.balanced)
    }
}

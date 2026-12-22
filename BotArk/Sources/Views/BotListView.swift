import SwiftUI

private struct DuoLayout: Codable {
    var pins: [String: Bool] = [:]
    var order: [String] = []
    static func read(_ data: Data) -> Self { (try? JSONDecoder().decode(Self.self, from: data)) ?? Self() }
    func pinned(_ bot: SyncedBot) -> Bool { pins[bot.id] ?? (bot.pinned == true) }
    func sorted(_ bots: [SyncedBot]) -> [SyncedBot] {
        guard !order.isEmpty else { return bots }
        let rank = Dictionary(order.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
        return bots.sorted { (rank[$0.id] ?? Int.max) < (rank[$1.id] ?? Int.max) }
    }
}

private struct DuoOrderSheet: View {
    let bots: [SyncedBot]
    @Binding var data: Data
    @Environment(\.dismiss) private var dismiss
    @State private var reset = false
    var body: some View {
        let current = DuoLayout.read(data)
        let items = current.sorted(bots)
        NavigationStack {
            List {
                Section {
                    ForEach(items) { bot in
                        HStack {
                            BotAvatarView(bot: bot, status: .offline, size: 32, showsDot: false)
                            DuoName(bot: bot).lineLimit(1)
                            Spacer()
                            Button {
                                var next = current
                                next.pins[bot.id] = !current.pinned(bot)
                                save(next)
                            } label: {
                                Image(systemName: current.pinned(bot) ? "pin.fill" : "pin")
                                    .foregroundStyle(current.pinned(bot) ? Color.orange : Color.secondary)
                                    .frame(width: 44, height: 44)
                            }.buttonStyle(.borderless).accessibilityLabel(current.pinned(bot) ? "取消置顶" : "置顶")
                        }
                    }.onMove { offsets, index in
                        var ids = items.map(\.id)
                        ids.move(fromOffsets: offsets, toOffset: index)
                        var next = current
                        next.order = ids + current.order.filter { !ids.contains($0) }
                        save(next)
                    }
                } footer: {
                    Text("拖动右侧手柄排序，点图钉置顶。保留电脑分组，分别在置顶区和各组内生效。只影响这台手机。")
                }
                Button("恢复跟随电脑", role: .destructive) { reset = true }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("手机排序与置顶").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .alert("清除本机排序与置顶？", isPresented: $reset) {
                Button("取消", role: .cancel) {}
                Button("跟随电脑", role: .destructive) { data = Data() }
            }
        }
    }
    private func save(_ value: DuoLayout) {
        if let encoded = try? JSONEncoder().encode(value) { data = encoded }
    }
}

struct BotListView: View {
    @Bindable var store: BotArkStore
    @Binding var showQRScanner: Bool
    @Binding var showAddPicker: Bool
    let onPickPlatform: (PlatformId) -> Void
    let onSelectBot: (String) -> Void
    let primaryID: String?
    let onCompare: (String) -> Void
    @Environment(\.horizontalSizeClass) private var widthClass

    @State private var removal: DirectHermesCredential?
    @State private var confirmRemoval = false
    @State private var removalFailed = false
    @State private var editBot: SyncedBot?
    @ViewBuilder private func duoActions(_ bot: SyncedBot) -> some View {
        Button { toggleLocalPin(bot) } label: { Label(isPinned(bot) ? "取消手机置顶" : "手机置顶", systemImage: isPinned(bot) ? "pin.slash" : "pin") }
        Button { organizing = true } label: { Label("调整排序", systemImage: "arrow.up.arrow.down") }
        Button { onSelectBot(bot.id) } label: { Label("打开聊天", systemImage: "bubble.left") }
        Button { editBot = bot } label: { Label("头像与备注", systemImage: "person.crop.square") }
        if bot.isPhoneHermes, let cred = store.directCredential(for: bot), store.phoneHermes(for: cred)?.id == bot.id {
            Button(role: .destructive) {
                removal = cred
                confirmRemoval = true
            } label: { Label("删除本机 Hermes", systemImage: "trash") }
        }
        if widthClass == .regular, let first = primaryID, first != bot.id {
            Button { onCompare(bot.id) } label: { Label("与当前聊天并排", systemImage: "rectangle.split.2x1") }
        }
    }

    @AppStorage("duo.profile.layout.v1") private var layoutData = Data()
    @State private var organizing = false
    @State private var selectedPlatform: PlatformId? = nil
    private var layout: DuoLayout { DuoLayout.read(layoutData) }
    private func isPinned(_ bot: SyncedBot) -> Bool { layout.pinned(bot) }
    private func toggleLocalPin(_ bot: SyncedBot) {
        var next = layout
        next.pins[bot.id] = !next.pinned(bot)
        if let data = try? JSONEncoder().encode(next) { layoutData = data }
    }
    @State private var glowBreath = false

    private var filteredBots: [SyncedBot] {
        layout.sorted(store.snapshot.bots).filter { bot in
            if let filter = selectedPlatform, bot.platformId != filter {
                return false
            }
            return true
        }
    }

    private var pinnedBots: [SyncedBot] {
        filteredBots.filter { isPinned($0) }
    }

    private var unpinnedBots: [SyncedBot] {
        filteredBots.filter { !isPinned($0) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            ArkTheme.canvas.ignoresSafeArea()

            // Subtle ambient prismatic top glow (BotArk signature atmosphere)
            LinearGradient(
                colors: [
                    ArkTheme.prismBlue.opacity(0.06),
                    ArkTheme.prismViolet.opacity(0.03),
                    .clear
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .frame(height: 220)
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topBar

                if store.snapshot.bots.isEmpty {
                    signatureOnboarding
                } else {
                    workspaceFeed
                }
            }
        }
        .alert("删除本机 Hermes？", isPresented: $confirmRemoval, presenting: removal) { cred in
            Button("取消", role: .cancel) { removal = nil }
            Button("删除", role: .destructive) {
                removalFailed = !store.removePhoneHermes(cred, deleting: cred.botId)
                removal = nil
            }
        } message: { cred in
            Text((cred.botName ?? "Hermes") + " · " + (URL(string: cred.baseUrl)?.host ?? "") + "\n移除手机上的密钥、聊天、草稿、头像和备注，不影响电脑和服务器。不可撤销。")
        }
        .alert("未能确认移除，请重新打开应用检查账号", isPresented: $removalFailed) { Button("好") {} }
        .sheet(isPresented: $organizing) {
            DuoOrderSheet(bots: store.snapshot.bots, data: $layoutData)
        }
        .sheet(item: $editBot) { bot in
            DuoProfileEditor(bot: bot, status: store.status(for: bot))
        }
    }

    // MARK: - Editorial Header Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image("BotArkLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)

                Text("BotArk")
                    .lineLimit(1).minimumScaleFactor(0.8).layoutPriority(1)
                    .font(ArkFont.bold(19))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)
            }

            if !store.snapshot.bots.isEmpty {
                inlineConnectionChip
            }

            Spacer(minLength: 4)

            Button {
                showAddPicker = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 34, height: 34)
                    .background(ArkTheme.surface, in: Circle())
                    .overlay(Circle().strokeBorder(ArkTheme.hairline, lineWidth: 0.8))
                    .shadow(color: ArkTheme.cardShadow, radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Add Standalone Agent"))

            Button {
                showQRScanner = true
            } label: {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(ArkTheme.onInk)
                    .frame(width: 34, height: 34)
                    .background(ArkTheme.ink, in: Circle())
                    .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Scan to Pair"))
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var inlineConnectionChip: some View {
        let dotColor: Color = {
            switch store.connectionState {
            case .connected: return ArkTheme.emerald
            case .connecting: return ArkTheme.amber
            case .offline, .unpaired: return store.hasStandaloneBots ? ArkTheme.emerald : .gray
            }
        }()

        let label: String = {
            switch store.connectionState {
            case .connected(let host, _): return host
            case .connecting: return String(localized: "Connecting")
            case .offline(let host): return store.hasStandaloneBots ? String(localized: "Standalone") : String.localizedStringWithFormat(String(localized: "%@ · Offline"), host)
            case .unpaired: return store.hasStandaloneBots ? String(localized: "Standalone") : String(localized: "Not Paired")
            }
        }()

        return Button {
            if store.pairedDesktop != nil, !store.connectionState.isBridgeConnected {
                Task { await store.reconnectDesktop() }
            } else if store.pairedDesktop == nil {
                showQRScanner = true
            }
        } label: {
            HStack(spacing: 4) {
                LivingPulseDot(
                    color: dotColor,
                    size: 6,
                    animated: store.connectionState.isBridgeConnected
                )
                Text(label)
                    .font(ArkFont.medium(11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 9)
            .padding(.vertical, 4)
            .background(ArkTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(ArkTheme.hairline, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Signature Living Onboarding (Pick Any Platform Right Away!)

    private let onboardingColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    private var signatureOnboarding: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                // Compact living 4-color prismatic orbital emblem
                ZStack {
                    Circle()
                        .fill(ArkTheme.prismBlue.opacity(0.18))
                        .frame(width: 78, height: 78)
                        .blur(radius: 18)
                        .offset(x: -16, y: -8)
                    Circle()
                        .fill(ArkTheme.prismViolet.opacity(0.16))
                        .frame(width: 76, height: 76)
                        .blur(radius: 18)
                        .offset(x: 16, y: -6)
                    Circle()
                        .fill(ArkTheme.prismAmber.opacity(0.14))
                        .frame(width: 70, height: 70)
                        .blur(radius: 16)
                        .offset(x: -12, y: 12)
                    Circle()
                        .fill(ArkTheme.prismTeal.opacity(0.14))
                        .frame(width: 70, height: 70)
                        .blur(radius: 16)
                        .offset(x: 14, y: 12)

                    Circle()
                        .strokeBorder(ArkTheme.hairline, style: StrokeStyle(lineWidth: 1, dash: [3, 5]))
                        .frame(width: 98, height: 98)
                        .scaleEffect(glowBreath ? 1.03 : 0.98)
                        .animation(.easeInOut(duration: 3.2).repeatForever(autoreverses: true), value: glowBreath)

                    Image("BotArkLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 58, height: 58)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.16), radius: 14, y: 8)
                }
                .frame(height: 122)
                .padding(.top, 2)
                .onAppear { glowBreath = true }

                VStack(spacing: 5) {
                    Text(String(localized: "Your AI Workspace on iPhone"))
                        .font(ArkFont.bold(21))
                        .tracking(-0.5)

                    Text(String(localized: "Choose a platform to start. No desktop required."))
                        .font(ArkFont.regular(12.5))
                        .foregroundStyle(.secondary)
                }

                // Instant 2x3 Interactive Platform Picker Grid right on Launch!
                LazyVGrid(columns: onboardingColumns, spacing: 10) {
                    ForEach(PlatformId.pickerOrder) { platform in
                        PlatformPickerCard(platform: platform) {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onPickPlatform(platform)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)

                // Tactile Obsidian secondary pill for Zero-Server Desktop QR Sync
                Button {
                    showQRScanner = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.system(size: 14.5, weight: .semibold))
                        Text(String(localized: "Scan to Sync with Desktop"))
                            .font(ArkFont.semibold(13.5))
                    }
                    .foregroundStyle(ArkTheme.onInk)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(ArkTheme.ink, in: Capsule())
                    .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 18)
                .padding(.top, 16)

                Text(String(localized: "Direct access · Separate sessions · No relay servers"))
                    .font(ArkFont.mono(10))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 14)
                    .padding(.bottom, 16)
            }
        }
    }

    // MARK: - Editorial Workspace Feed (Pinned Bento Deck + Clean Cards)

    private var workspaceFeed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                platformFilterStrip
                    .padding(.top, 2)

                // Pinned bots -> Tactile Horizontal Bento Deck!
                if !pinnedBots.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionHeader(String(localized: "Pinned"), trailing: "\(pinnedBots.count)")

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(pinnedBots) { bot in
                                    Button {
                                        onSelectBot(bot.id)
                                    } label: {
                                        pinnedBentoCard(bot)
                                    }
                                    .buttonStyle(.plain)
                    .contextMenu { duoActions(bot) }
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 2)
                        }
                        .padding(.horizontal, -18)
                    }
                }

                // Remaining groups -> Crisp editorial conversation cards
                if store.snapshot.groups.isEmpty {
                    if !unpinnedBots.isEmpty {
                        botGroupCard(title: String(localized: "All"), bots: unpinnedBots)
                    }
                } else {
                    ForEach(store.snapshot.groups) { group in
                        let members = unpinnedBots.filter { $0.groupId == group.id }
                        if !members.isEmpty {
                            botGroupCard(title: group.displayName(), bots: members)
                        }
                    }
                    let knownIds = Set(store.snapshot.groups.map(\.id))
                    let ungrouped = unpinnedBots.filter { !knownIds.contains($0.groupId) }
                    if !ungrouped.isEmpty {
                        botGroupCard(title: String(localized: "Other"), bots: ungrouped)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .refreshable {
            await store.reconnectDesktop()
        }
    }

    private func sectionHeader(_ title: String, trailing: String? = nil) -> some View {
        HStack {
            Text(title)
                .font(ArkFont.semibold(11.5))
                .foregroundStyle(.secondary)
            if let trailing {
                Text(trailing)
                    .font(ArkFont.mono(10.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private var platformFilterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Button { organizing = true } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 40, height: 36)
                }.accessibilityLabel("手机排序与置顶")
                filterPill(title: String(localized: "All"), platform: nil, count: store.snapshot.bots.count)
                ForEach(PlatformId.allCases) { platform in
                    let count = store.snapshot.bots.filter { $0.platformId == platform }.count
                    if count > 0 {
                        filterPill(title: platform.shortLabel, platform: platform, count: count)
                    }
                }
            }
            .padding(.horizontal, 18)
        }
        .padding(.horizontal, -18)
    }

    private func filterPill(title: String, platform: PlatformId?, count: Int) -> some View {
        let active = selectedPlatform == platform
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                selectedPlatform = platform
            }
        } label: {
            HStack(spacing: 5) {
                if let platform {
                    PlatformIconView(platform: platform, size: 13)
                }
                Text(title)
                    .font(active ? ArkFont.semibold(12) : ArkFont.medium(12))
                Text("\(count)")
                    .font(ArkFont.mono(10))
                    .opacity(active ? 0.75 : 0.55)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6.5)
            .background(active ? ArkTheme.ink : ArkTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(active ? .clear : ArkTheme.hairline, lineWidth: 0.8))
            .foregroundStyle(active ? ArkTheme.onInk : .primary)
        }
        .buttonStyle(.plain)
    }

    private func pinnedBentoCard(_ bot: SyncedBot) -> some View {
        let status = store.status(for: bot)
        let lastMsg = store.snapshot.messages[bot.id]?.last
        let pendingCount = store.pendingApprovals.filter { $0.accountId == bot.activeAccountId }.count + store.inbox.filter { $0.botId == bot.id && $0.accountId == bot.activeAccountId }.count

        return ZStack(alignment: .topTrailing) {
            // Subtle platform-tinted corner glow
            RadialGradient(
                colors: [bot.platformId.brandColor.opacity(0.11), .clear],
                center: .topTrailing,
                startRadius: 2,
                endRadius: 96
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    BotAvatarView(bot: bot, status: status, size: 36)
                    Spacer()
                    if pendingCount > 0 {
                        Text(String.localizedStringWithFormat(String(localized: "%lld Approvals"), pendingCount))
                            .font(ArkFont.semibold(10))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(ArkTheme.amber, in: Capsule())
                    } else {
                        PlatformBadgePill(platform: bot.platformId)
                    }
                }

                Spacer(minLength: 2)

                VStack(alignment: .leading, spacing: 3) {
                    DuoName(bot: bot)
                        .font(ArkFont.semibold(13.5))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(cleanPreview(lastMsg?.text) ?? bot.platformId.displayName)
                        .font(ArkFont.regular(11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(13)
        }
        .frame(width: 164, height: 122)
        .background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    pendingCount > 0 ? ArkTheme.amber.opacity(0.45) : ArkTheme.hairline,
                    lineWidth: pendingCount > 0 ? 1.1 : 0.8
                )
        )
        .shadow(color: ArkTheme.cardShadow, radius: 12, y: 4)
    }

    private func botGroupCard(title: String, bots: [SyncedBot]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            sectionHeader(title)

            VStack(spacing: 0) {
                ForEach(Array(bots.enumerated()), id: \.element.id) { idx, bot in
                    Button {
                        onSelectBot(bot.id)
                    } label: {
                        editorialBotRow(bot)
                    }
                    .buttonStyle(.plain)
                    .contextMenu { duoActions(bot) }

                    if idx < bots.count - 1 {
                        Divider()
                            .overlay(ArkTheme.hairline)
                            .padding(.leading, 62)
                    }
                }
            }
            .background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
            )
            .shadow(color: ArkTheme.cardShadow, radius: 10, y: 4)
        }
    }

    private func editorialBotRow(_ bot: SyncedBot) -> some View {
        let status = store.status(for: bot)
        let lastMsg = store.snapshot.messages[bot.id]?.last
        let isTyping = store.typingByBotId[bot.id] == true
        let pendingCount = store.pendingApprovals.filter { $0.accountId == bot.activeAccountId }.count + store.inbox.filter { $0.botId == bot.id && $0.accountId == bot.activeAccountId }.count

        return HStack(spacing: 11) {
            BotAvatarView(bot: bot, status: status, size: 40)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    DuoName(bot: bot)
                        .font(ArkFont.semibold(14))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    PlatformBadgePill(platform: bot.platformId)
                    Spacer(minLength: 4)
                    if let ts = lastMsg?.createdAt, ts > 0 {
                        Text(Self.formatShortTime(ts))
                            .font(ArkFont.mono(10.5))
                            .foregroundStyle(.tertiary)
                            .fixedSize()
                    }
                }

                HStack(spacing: 6) {
                    if isTyping {
                        Text(String(localized: "Generating…"))
                            .font(ArkFont.medium(12.5))
                            .foregroundStyle(ArkTheme.accent)
                    } else {
                        Text(
                            bot.isStandaloneWeb
                                ? String.localizedStringWithFormat(String(localized: "Direct Connection · %@"), URL(string: bot.standaloneUrl ?? "")?.host ?? bot.platformId.displayName)
                                : (cleanPreview(lastMsg?.text) ?? bot.platformId.displayName)
                        )
                            .font(ArkFont.regular(12.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if pendingCount > 0 {
                        Text(String.localizedStringWithFormat(String(localized: "%lld Approvals"), pendingCount))
                            .font(ArkFont.semibold(10))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(ArkTheme.amber, in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func cleanPreview(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return raw
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }

    private static func formatShortTime(_ ms: Double) -> String {
        let date = Date(timeIntervalSince1970: ms / 1000)
        let fmt = DateFormatter()
        fmt.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd"
        return fmt.string(from: date)
    }
}

import Foundation
import Observation
import UserNotifications
import Network

public enum BridgeConnectionState: Equatable {
    case unpaired
    case connecting
    case connected(hostName: String, activeHost: String)
    case offline(hostName: String)

    public var isBridgeConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

public struct PendingApprovalItem: Identifiable, Equatable {
    public var id: String { "\(accountId)::\(approval.id)" }
    public let accountId: String
    public let botName: String
    public let platformId: PlatformId
    public let approval: SyncedApproval
}

@Observable
@MainActor
public final class BotArkStore {
    public var snapshot: WorkspaceSnapshot = .empty
    public var pairedDesktop: PairedDesktopInfo?
    public var directHermesCredentials: [DirectHermesCredential] = []
    public private(set) var bridgeTrace: [String] = []
    private var socketEpoch = UUID()
    private func trace(_ text: String) {
        let time = String(format: "%.2f", ProcessInfo.processInfo.systemUptime)
        bridgeTrace = Array((bridgeTrace + [time + " " + text]).suffix(10))
    }
    public var connectionState: BridgeConnectionState = .unpaired {
        didSet {
            switch connectionState {
            case .offline: trace("offline")
            case .connecting: trace("connecting")
            case .connected(_, let host): trace("HTTP OK " + host)
            case .unpaired: bridgeTrace = []
            }
        }
    }
    public var typingByBotId: [String: Bool] = [:]
    public var desktopCapabilities: Set<String> = []
    public private(set) var syncNotice: String?
    public var lastError: String?
    public var pairingBusy = false

    private let bridge = DesktopBridgeClient()
    private let directHermes = DirectHermesClient()
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt: Int = 0
    private var reconnectInFlight = false
    private var activeDirectTasks: [String: Task<Void, Never>] = [:]

    private static var cacheUrl: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("BotArk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("workspace-cache.json")
    }

    public private(set) var probeMillis: Int?
    @ObservationIgnored private let routeMonitor = NWPathMonitor()
    @ObservationIgnored private var routeTask: Task<Void, Never>?
    @ObservationIgnored private var lastRoute: String?
    @ObservationIgnored private var needsRouteRefresh = false
    @ObservationIgnored private var backgrounded = false

    public func setBridgeBackground(_ value: Bool) {
        backgrounded = value
        if value { routeTask?.cancel(); reconnectTask?.cancel() }
        else if needsRouteRefresh || !connectionState.isBridgeConnected { queueRouteRefresh() }
    }

    private func queueRouteRefresh() {
        routeTask?.cancel()
        guard let id = pairedDesktop?.deviceId else { return }
        needsRouteRefresh = true
        guard !backgrounded else { return }
        routeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 850_000_000)
            guard !Task.isCancelled, let self, !self.backgrounded, self.pairedDesktop?.deviceId == id else { return }
            if self.reconnectInFlight || self.pairingBusy { self.queueRouteRefresh(); return }
            self.routeTask = nil
            self.needsRouteRefresh = false
            await self.reconnectDesktop()
        }
    }

    public init() {
        self.pairedDesktop = KeychainStore.loadPairedDesktop()
        self.directHermesCredentials = KeychainStore.loadDirectHermesCredentials()
        loadCacheFromDisk()
        routeMonitor.pathUpdateHandler = { [weak self] path in
            let route = path.status != .satisfied ? "down" : (path.usesInterfaceType(.wifi) ? "wifi" : (path.usesInterfaceType(.cellular) ? "cell" : "other"))
            Task { @MainActor [weak self] in
                guard let self, self.lastRoute != route else { return }
                let previous = self.lastRoute
                self.lastRoute = route
                guard previous != nil, route != "down", self.pairedDesktop != nil else { return }
                self.trace("Network " + route)
                self.queueRouteRefresh()
            }
        }
        routeMonitor.start(queue: DispatchQueue(label: "duo.network"))
        if let desktop = pairedDesktop {
            connectionState = .offline(hostName: desktop.hostName)
            Task { await reconnectDesktop() }
        }
    }

    // MARK: - Derived Helpers

    private(set) var decidingID: String?
    private var secureReviewEpoch: UUID?
    var secureReviewReady: Bool { supportsInbox && secureReviewEpoch == socketEpoch }
    private var verifiedSecrets: [DuoDecision] = []
    func canReviewSecret(_ card: DuoDecision) -> Bool {
        secureReviewReady && desktopCapabilities.contains("secret-input-v1") && card.pending() &&
        verifiedSecrets.filter { $0.id == card.id } == [card]
    }
    func checkSecureReview() async {
        guard supportsInbox, let desktop = pairedDesktop else { return }
        let epoch = socketEpoch
        secureReviewEpoch = nil
        do {
            let fresh = try await bridge.fetchSnapshotState(desktop: desktop, secureReview: true)
            guard epoch == socketEpoch, pairedDesktop == desktop, fresh.capabilities.contains("decisions-v1") else { return }
            verifiedSecrets = fresh.capabilities.contains("secret-input-v1") ? (fresh.snapshot.decisions ?? []).filter { $0.isDSSecret } : []
            secureReviewEpoch = epoch
            decisionNotice = "HTTPS 复核可用，提交前将再次检查请求。"
        } catch { if epoch == socketEpoch { decisionNotice = "当前桌面桥接未提供可验证的 HTTPS，请在电脑处理新审批。" } }
    }
    var decisionNotice: String?
    var supportsInbox: Bool { connectionState.isBridgeConnected && desktopCapabilities.contains("decisions-v1") }
    var inbox: [DuoDecision] {
        guard supportsInbox else { return [] }
        var seen = Set<String>()
        return (snapshot.decisions ?? []).filter { card in
            guard card.pending(), seen.insert(card.id).inserted else { return false }
            if !secureReviewReady, let id = card.approvalId,
               snapshot.approvals[card.accountId]?.contains(where: { $0.id == id && $0.status == "pending" }) == true { return false }
            return true
        }
    }
    var approvalCount: Int { inbox.count + pendingApprovals.count }
    func refreshInbox() async {
        guard let desktop = pairedDesktop, connectionState.isBridgeConnected else { decisionNotice = "请先连接桌面端"; return }
        let epoch = socketEpoch
        let old = snapshot.decisions
        let oldApprovals = snapshot.approvals
        do {
            let fresh = try await bridge.fetchSnapshotState(desktop: desktop)
            guard epoch == socketEpoch, pairedDesktop == desktop, snapshot.decisions == old, snapshot.approvals == oldApprovals else { return }
            desktopCapabilities = Set(fresh.capabilities)
            snapshot.decisions = fresh.snapshot.decisions
            let local = oldApprovals.filter { $0.key.hasPrefix("acc_ios_") }
            snapshot.approvals = fresh.snapshot.approvals.filter { !$0.key.hasPrefix("acc_ios_") }.merging(local) { _, value in value }
            decisionNotice = supportsInbox ? "审批已刷新" : "桌面仅提供旧版审批"
        } catch { if epoch == socketEpoch { decisionNotice = "刷新失败，请检查连接" } }
    }
    func submitChoice(_ card: DuoDecision, _ option: DuoDecision.Option, input: String? = nil, scope: String? = nil) async {
        guard !card.isDSSecret || canReviewSecret(card) else { decisionNotice = "请重新验证桌面请求"; return }
        guard decidingID == nil, secureReviewReady, let desktop = pairedDesktop,
              inbox.contains(card), card.accepts(option) else { decisionNotice = "审批已变化，请刷新"; return }
        let epoch = socketEpoch
        decidingID = card.id
        decisionNotice = nil
        defer { decidingID = nil }
        guard await duoAuthenticate("确认审批：" + option.label, enrolling: false) else { decisionNotice = "未通过设备验证，未提交"; return }
        do {
            guard socketEpoch == epoch, pairedDesktop == desktop, supportsInbox else { return }
            let fresh: (snapshot: WorkspaceSnapshot, capabilities: [String])
            do { fresh = try await bridge.fetchSnapshotState(desktop: desktop, secureReview: true) }
            catch { decisionNotice = "无法通过 HTTPS 复核，未提交。请在电脑处理。"; return }
            guard socketEpoch == epoch, pairedDesktop == desktop, supportsInbox else { return }
            guard fresh.capabilities.contains("decisions-v1"),
                  !card.isDSSecret || (canReviewSecret(card) && fresh.capabilities.contains("secret-input-v1")),
                  fresh.snapshot.decisions?.filter({ $0.id == card.id }) == [card],
                  inbox.contains(card), card.accepts(option) else {
                decisionNotice = "已过期或内容已变化，未提交。请刷新。"; return
            }
            try await bridge.submitDecision(card, option: option, desktop: desktop, input: input, scope: scope)
            guard socketEpoch == epoch, pairedDesktop == desktop else { return }
            snapshot.decisions?.removeAll { $0 == card }
            if !card.isDSSecret, let id = card.approvalId { snapshot.approvals[card.accountId]?.removeAll { $0.id == id } }
            decisionNotice = "电脑已确认 · " + option.label
        } catch {
            if epoch == socketEpoch { decisionNotice = "结果未确认，请在电脑端核对，勿重复提交。" }
        }
    }

    public var pendingApprovals: [PendingApprovalItem] {
        var list: [PendingApprovalItem] = []
        for (accountId, items) in snapshot.approvals {
            let bot = snapshot.bots.first { $0.activeAccountId == accountId }
            let acc = snapshot.accounts[accountId]
            let platform = bot?.platformId ?? acc?.platformId ?? .metaMuse
            let name = bot?.name ?? acc?.displayName ?? platform.displayName
            for apr in items where apr.status == "pending" {
                if !accountId.hasPrefix("acc_ios_"), secureReviewReady, DuoDecision.covers(snapshot.decisions, accountId, apr.id) { continue }
                list.append(PendingApprovalItem(accountId: accountId, botName: name, platformId: platform, approval: apr))
            }
        }
        return list
    }

    public func status(for bot: SyncedBot) -> ConnectionStatus {
        if bot.isPhoneHermes { return directCredential(for: bot) == nil ? .offline : .online }
        if bot.isStandaloneWeb { return .online }
        if let acc = snapshot.accounts[bot.activeAccountId] {
            if !connectionState.isBridgeConnected && bot.platformId == .hermes && directCredential(for: bot) != nil {
                return .online
            }
            return acc.status
        }
        return directCredential(for: bot) != nil ? .online : .offline
    }

    public var hasStandaloneBots: Bool {
        !directHermesCredentials.isEmpty || snapshot.bots.contains(where: \.isStandaloneWeb)
    }

    public func directCredential(for bot: SyncedBot) -> DirectHermesCredential? {
        guard bot.platformId == .hermes else { return nil }
        return directHermesCredentials.first { $0.accountId == bot.activeAccountId || $0.botId == bot.id }
    }

    public func canSend(to bot: SyncedBot) -> Bool {
        if bot.isPhoneHermes { return directCredential(for: bot) != nil }
        if bot.isStandaloneWeb { return true }
        if connectionState.isBridgeConnected { return true }
        return directCredential(for: bot) != nil
    }

    public func transportSummary(for bot: SyncedBot) -> String {
        if bot.isPhoneHermes { return directCredential(for: bot) == nil ? "本机凭据不可用" : "Hermes · 手机直连" }
        if bot.isStandaloneWeb {
            return String(localized: "Direct Connection from This Device")
        }
        if case .connected(let hostName, _) = connectionState {
            return String.localizedStringWithFormat(String(localized: "Connected through %@"), hostName)
        }
        if directCredential(for: bot) != nil {
            return String(localized: "Standalone Hermes")
        }
        return String(localized: "Offline read-only cache. Reconnects when the desktop is reachable.")
    }

    // MARK: - Zero-Server QR Pairing

    public func pair(withUri rawUri: String) async {
        guard let payload = PairingPayload.parse(rawUri) else {
            lastError = String(localized: "Invalid QR code. Scan the pairing code in BotArk’s desktop Mobile Sync settings.")
            return
        }
        pairingBusy = true
        lastError = nil
        defer { pairingBusy = false }

        do {
            let (info, initialSnapshot, directCreds, issue) = try await bridge.pair(payload: payload)
            socketEpoch = UUID()
            await bridge.disconnectWebSocket()
            probeMillis = await bridge.probeMillis
            self.pairedDesktop = info
            watchingRooms.removeAll()
            stagedRooms = DuoRoomQueue()
            self.desktopCapabilities = Set(info.serverCapabilities ?? [])
            KeychainStore.savePairedDesktop(info)
            if !directCreds.isEmpty {
                mergeDirectHermesCredentials(directCreds)
            }
            guard let initialSnapshot else {
                syncNotice = "电脑已登记，正在重试同步，无需再扫码。" + (issue ?? "")
                lastError = syncNotice
                trace(syncNotice ?? "Pair snapshot unavailable")
                connectionState = .offline(hostName: info.hostName)
                scheduleReconnect()
                return
            }
            applySnapshot(initialSnapshot)
            connectionState = .connected(hostName: info.hostName, activeHost: info.activeHost)
            openLiveSocket(for: info)
            if ProcessInfo.processInfo.environment["BOTARK_TEST_PAIR_URI"] == nil {
                requestNotificationPermission()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func reconnectDesktop() async {
        guard !reconnectInFlight, !pairingBusy else { return }
        reconnectInFlight = true
        defer { reconnectInFlight = false }
        guard var desktop = pairedDesktop else {
            connectionState = .unpaired
            return
        }
        if !connectionState.isBridgeConnected { connectionState = .connecting }
        lastError = nil

        var hostsToTry = [desktop.activeHost]
        for h in desktop.candidateHosts where !hostsToTry.contains(h) {
            hostsToTry.append(h)
        }

        let overlay = hostsToTry.filter { DesktopBridgeClient.isOverlay($0) }
        if lastRoute == "cell", !overlay.isEmpty { hostsToTry = overlay }
        if let best = await bridge.probeBestHost(hosts: hostsToTry, port: desktop.port, expectedName: desktop.hostName) {
            let measured = await bridge.probeMillis
            guard pairedDesktop == desktop else { return }
            let original = desktop
            desktop.activeHost = best
            do {
                let (fresh, capabilities) = try await bridge.fetchSnapshotState(desktop: desktop)
                guard pairedDesktop == original else { return }
                probeMillis = measured
                desktop.serverCapabilities = capabilities
                self.pairedDesktop = desktop
                KeychainStore.savePairedDesktop(desktop)
                desktopCapabilities = Set(capabilities)
                applySnapshot(fresh)
                connectionState = .connected(hostName: desktop.hostName, activeHost: best)
                openLiveSocket(for: desktop)
                return
            } catch DesktopBridgeError.unauthorized {
                guard pairedDesktop == original else { return }
                reconnectTask?.cancel()
                lastError = DesktopBridgeError.unauthorized.localizedDescription
                connectionState = .offline(hostName: desktop.hostName)
                return
            } catch {
                guard pairedDesktop == original else { return }
                desktop = original
                lastError = error.localizedDescription
                if case DesktopBridgeError.invalidResponse(let detail) = error {
                    syncNotice = "已配对，无需再扫码。" + detail
                    trace(detail)
                } else { trace("HTTP snapshot \((error as NSError).code)") }
            }
        } else {
            let report = await bridge.probeReport
            trace("Ping " + report)
        }
        guard pairedDesktop == desktop else { return }
        connectionState = .offline(hostName: desktop.hostName)
        scheduleReconnect()
    }

    public func unpairDesktop() {
        stagedRooms = DuoRoomQueue()
        watchingRooms.removeAll()
        routeTask?.cancel()
        needsRouteRefresh = false
        probeMillis = nil
        reconnectTask?.cancel()
        reconnectTask = nil
        socketEpoch = UUID()
        Task { await bridge.disconnectWebSocket() }
        syncNotice = nil
        KeychainStore.clearPairedDesktop()
        pairedDesktop = nil
        desktopCapabilities = []
        connectionState = .unpaired
    }

    public func wipeAllLocalData() {
        unpairDesktop()
        KeychainStore.clearDirectHermesCredentials()
        directHermesCredentials = []
        snapshot = .empty
        typingByBotId = [:]
        desktopCapabilities = []
        try? FileManager.default.removeItem(at: Self.cacheUrl)
    }

    // MARK: - Encrypted AirDrop Offline Bundle Import (.botark-sync)

    public func importOfflineBundle(fileData: Data, transferKey: String) throws {
        let outer = try JSONDecoder().decode(OfflineSyncOuterBundle.self, from: fileData)
        guard outer.format == "botark-sync-v1" else {
            throw DesktopBridgeError.invalidResponse(String.localizedStringWithFormat(String(localized: "Unsupported sync bundle format: %@"), outer.format))
        }
        let plainData = try SyncCrypto.decryptAesGcmCombined(outer.payload, keyBase64Url: transferKey)
        let inner = try JSONDecoder().decode(OfflineSyncInnerPayload.self, from: plainData)
        if let creds = inner.directCredentials, !creds.isEmpty {
            mergeDirectHermesCredentials(creds)
        }
        applySnapshot(inner.snapshot)
        lastError = nil
    }

    // MARK: - Standalone Add Hermes Server (No Computer Needed)

    public func addStandaloneHermes(name: String, baseUrl: String, apiKey: String?, model: String?) async throws {
        let normalizedUrl = DirectHermesClient.normalizeBaseUrl(baseUrl)
        let (_, defaultModel) = try await directHermes.probe(baseUrl: normalizedUrl, apiKey: apiKey)
        let finalModel = (model?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false) ? model!.trimmingCharacters(in: .whitespacesAndNewlines) : defaultModel

        let accountId = "acc_ios_hermes_\(UUID().uuidString.prefix(8).lowercased())"
        let botId = "bot_ios_hermes_\(UUID().uuidString.prefix(8).lowercased())"
        let displayName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Hermes" : name.trimmingCharacters(in: .whitespacesAndNewlines)

        let cred = DirectHermesCredential(
            accountId: accountId,
            botId: botId,
            botName: displayName,
            baseUrl: normalizedUrl,
            apiKey: apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
            model: finalModel,
            displayName: displayName
        )
        mergeDirectHermesCredentials([cred])

        let groupId: String
        if let firstGroup = snapshot.groups.first {
            groupId = firstGroup.id
        } else {
            groupId = SyncedGroup.standaloneDefault.id
            snapshot.groups.append(.standaloneDefault)
        }
        snapshot.accounts[accountId] = SyncedAccount(
            id: accountId,
            platformId: .hermes,
            displayName: displayName,
            handle: normalizedUrl,
            status: .online
        )
        snapshot.bots.insert(
            SyncedBot(
                id: botId,
                platformId: .hermes,
                name: displayName,
                avatarShape: "clover",
                avatarColor: "green",
                groupId: groupId,
                activeAccountId: accountId
            ),
            at: 0
        )
        snapshot.messages[botId] = []
        saveCacheToDisk()
    }

    @discardableResult
    public func addStandaloneWebBot(platformId: PlatformId, name: String, customUrl: String? = nil) -> SyncedBot {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? platformId.displayName : trimmedName
        let rawUrl = (customUrl?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? customUrl!.trimmingCharacters(in: .whitespacesAndNewlines)
            : platformId.defaultHomeUrl
        let finalUrl = rawUrl.hasPrefix("http://") || rawUrl.hasPrefix("https://")
            ? rawUrl
            : "https://\(rawUrl)"
        let host = URL(string: finalUrl)?.host ?? finalUrl

        let suffix = UUID().uuidString.prefix(8).lowercased()
        let accountId = "acc_ios_\(platformId.rawValue)_\(suffix)"
        let botId = "bot_ios_\(platformId.rawValue)_\(suffix)"

        let groupId: String
        if let firstGroup = snapshot.groups.first {
            groupId = firstGroup.id
        } else {
            groupId = SyncedGroup.standaloneDefault.id
            snapshot.groups.append(.standaloneDefault)
        }

        snapshot.accounts[accountId] = SyncedAccount(
            id: accountId,
            platformId: platformId,
            displayName: displayName,
            handle: host,
            status: .online
        )
        let bot = SyncedBot(
            id: botId,
            platformId: platformId,
            name: displayName,
            groupId: groupId,
            activeAccountId: accountId,
            standaloneUrl: finalUrl
        )
        snapshot.bots.insert(bot, at: 0)
        snapshot.messages[botId] = []
        saveCacheToDisk()
        return bot
    }

    func phoneHermes(for credential: DirectHermesCredential) -> SyncedBot? {
        snapshot.bots.first { $0.isPhoneHermes && $0.id == credential.botId && $0.activeAccountId == credential.accountId }
    }

    func removePhoneHermes(_ credential: DirectHermesCredential, deleting expectedID: String?) -> Bool {
        guard directHermesCredentials.contains(credential) else { return false }
        let local = phoneHermes(for: credential)
        guard local?.id == expectedID else { return false }
        let remaining = directHermesCredentials.filter { $0.accountId != credential.accountId }
        guard remaining.count + 1 == directHermesCredentials.count,
              KeychainStore.replaceDirectCredentials(expected: directHermesCredentials, remaining: remaining) else { return false }
        directHermesCredentials = remaining
        for bot in snapshot.bots where bot.platformId == .hermes && bot.activeAccountId == credential.accountId {
            if let task = activeDirectTasks.removeValue(forKey: bot.id) {
                task.cancel()
                typingByBotId.removeValue(forKey: bot.id)
            }
        }
        guard let bot = local, bot.isPhoneHermes else { return true }
        snapshot.bots.removeAll { $0.id == bot.id }
        snapshot.messages.removeValue(forKey: bot.id)
        if !snapshot.bots.contains(where: { $0.activeAccountId == bot.activeAccountId }) {
            snapshot.accounts.removeValue(forKey: bot.activeAccountId)
            snapshot.approvals.removeValue(forKey: bot.activeAccountId)
        }
        for field in ["image", "name"] { UserDefaults.standard.removeObject(forKey: duoKey(bot, field)) }
        saveCacheToDisk()
        return true
    }

    public func removeStandaloneBot(botId: String) {
        guard let removed = snapshot.bots.first(where: { $0.id == botId }) else { return }
        snapshot.bots.removeAll { $0.id == botId }
        snapshot.accounts.removeValue(forKey: removed.activeAccountId)
        snapshot.messages.removeValue(forKey: botId)
        directHermesCredentials.removeAll { $0.botId == botId || $0.accountId == removed.activeAccountId }
        KeychainStore.saveDirectHermesCredentials(directHermesCredentials)
        saveCacheToDisk()
    }

    // MARK: - Messaging & Approvals (Dual-Mode: Desktop Bridge or Direct Hermes)

    public func sendMessage(
        to bot: SyncedBot,
        text: String,
        attachments: [MobileOutboundAttachment] = []
    ) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return }

        let optimisticMedia: [SyncedMediaPart]? = attachments.isEmpty ? nil : attachments.map { att in
            let kind: String
            if att.mimeType.hasPrefix("image/") {
                kind = "image"
            } else if att.mimeType.hasPrefix("video/") {
                kind = "video"
            } else if att.mimeType.hasPrefix("audio/") {
                kind = "audio"
            } else {
                kind = "file"
            }
            return SyncedMediaPart(kind: kind, path: att.dataUrl, name: att.name, mimeType: att.mimeType)
        }

        let clientMsgId = "ios_msg_\(UUID().uuidString.lowercased())"
        var userMsg = SyncedMessage(
            id: clientMsgId,
            botId: bot.id,
            accountId: bot.activeAccountId,
            role: "user",
            text: trimmed,
            createdAt: Date().timeIntervalSince1970 * 1000,
            delivery: "sending",
            media: optimisticMedia
        )
        if !bot.isPhoneHermes, let desktop = pairedDesktop, connectionState.isBridgeConnected {
            userMsg.isLocalRelayMessage = true
            appendOrUpdateMessage(botId: bot.id, message: userMsg)
            do {
                let messageId = try await bridge.sendMessage(
                    desktop: desktop,
                    botId: bot.id,
                    text: trimmed,
                    clientMessageId: clientMsgId,
                    attachments: attachments
                )
                if messageId != clientMsgId {
                    // Older desktops publish their own ID in the next snapshot.
                    snapshot.messages[bot.id]?.removeAll { $0.id == clientMsgId && $0.isLocalRelayMessage }
                }
            } catch {
                if let index = snapshot.messages[bot.id]?.firstIndex(where: { $0.id == clientMsgId && $0.isLocalRelayMessage }) {
                    snapshot.messages[bot.id]?[index].delivery = "failed"
                    snapshot.messages[bot.id]?[index].error = error.localizedDescription
                }
            }
            return
        }
        appendOrUpdateMessage(botId: bot.id, message: userMsg)

        if !attachments.isEmpty {
            markMessageDelivery(botId: bot.id, messageId: clientMsgId, delivery: "failed", error: String(localized: "A desktop connection is required to send photos or videos."))
            return
        }

        // Path 2: Standalone Direct Hermes SSE (computer asleep / away!)
        if let cred = directCredential(for: bot) {
            markMessageDelivery(botId: bot.id, messageId: clientMsgId, delivery: "sent", error: nil)
            typingByBotId[bot.id] = true
            activeDirectTasks[bot.id]?.cancel()
            activeDirectTasks[bot.id] = Task {
                do {
                    let result = try await directHermes.streamChat(
                        credential: cred,
                        botId: bot.id,
                        sessionId: bot.activeSessionId,
                        text: trimmed,
                        onDelta: { [weak self] msgId, partialText, tools, sid in
                            Task { @MainActor in
                                guard let self, self.directCredential(for: bot) == cred else { return }
                                if let sid, let idx = self.snapshot.bots.firstIndex(where: { $0.id == bot.id }) {
                                    self.snapshot.bots[idx].activeSessionId = sid
                                }
                                self.appendOrUpdateMessage(
                                    botId: bot.id,
                                    message: SyncedMessage(
                                        id: msgId,
                                        botId: bot.id,
                                        accountId: bot.activeAccountId,
                                        role: "bot",
                                        text: partialText,
                                        createdAt: Date().timeIntervalSince1970 * 1000,
                                        tools: tools.isEmpty ? nil : tools
                                    )
                                )
                            }
                        },
                        onApproval: { [weak self] approvals in
                            Task { @MainActor in
                                guard self?.directCredential(for: bot) == cred else { return }
                                self?.snapshot.approvals[bot.activeAccountId] = approvals
                                if let first = approvals.first {
                                    self?.postLocalNotification(title: String.localizedStringWithFormat(String(localized: "%@ Needs Approval"), bot.name), body: "请打开审批中心核对请求。")
                                }
                            }
                        }
                    )
                    guard !Task.isCancelled, self.directCredential(for: bot) == cred else { return }
                    if let sid = result.sessionId, let idx = self.snapshot.bots.firstIndex(where: { $0.id == bot.id }) {
                        self.snapshot.bots[idx].activeSessionId = sid
                    }
                    self.appendOrUpdateMessage(
                        botId: bot.id,
                        message: SyncedMessage(
                            id: result.messageId,
                            botId: bot.id,
                            accountId: bot.activeAccountId,
                            role: "bot",
                            text: result.finalText,
                            createdAt: Date().timeIntervalSince1970 * 1000,
                            tools: result.tools.isEmpty ? nil : result.tools
                        )
                    )
                    self.typingByBotId[bot.id] = false
                    self.saveCacheToDisk()
                } catch {
                    guard !Task.isCancelled, self.directCredential(for: bot) == cred else { return }
                    self.typingByBotId[bot.id] = false
                    self.markMessageDelivery(botId: bot.id, messageId: clientMsgId, delivery: "failed", error: error.localizedDescription)
                    self.lastError = error.localizedDescription
                }
            }
            return
        }

        markMessageDelivery(botId: bot.id, messageId: clientMsgId, delivery: "failed", error: String(localized: "Connect to the desktop app to message this platform."))
    }

    public func stopGeneration(for bot: SyncedBot) {
        typingByBotId[bot.id] = false
        activeDirectTasks[bot.id]?.cancel()
        activeDirectTasks.removeValue(forKey: bot.id)
        if !bot.isPhoneHermes, let desktop = pairedDesktop, connectionState.isBridgeConnected {
            Task { await bridge.stopGeneration(desktop: desktop, botId: bot.id) }
        }
    }

    public func startNewSession(for bot: SyncedBot) {
        if !bot.isPhoneHermes, let desktop = pairedDesktop, connectionState.isBridgeConnected {
            Task { await bridge.startNewSession(desktop: desktop, botId: bot.id) }
        } else if let idx = snapshot.bots.firstIndex(where: { $0.id == bot.id }) {
            snapshot.bots[idx].activeSessionId = nil
            snapshot.messages[bot.id] = []
            saveCacheToDisk()
        }
    }

    public var canSendToRooms: Bool {
        connectionState.isBridgeConnected
    }

    public var canCreateRooms: Bool {
        connectionState.isBridgeConnected &&
        desktopCapabilities.contains(DesktopBridgeClient.roomCreateCapability)
    }

    /// Synced desktop bots eligible for new collaboration rooms: excludes Orca
    /// (1-1 only on desktop), phone-local standalone bots, and offline bots.
    public var eligibleRoomBots: [SyncedBot] {
        snapshot.bots.filter { bot in
            bot.canJoinDesktopRoom(snapshot.accounts[bot.activeAccountId])
        }
    }

    public static func validateRoomCreation(
        title: String,
        goal: String,
        memberIds: [String],
        turnLimit: Int
    ) -> String? {
        var seen = Set<String>()
        for id in memberIds {
            let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean.isEmpty || !seen.insert(clean).inserted {
                return String(localized: "Each member can only be selected once.")
            }
        }
        if memberIds.count < CreateRoomRequest.minMembers || memberIds.count > CreateRoomRequest.maxMembers {
            return String.localizedStringWithFormat(
                String(localized: "Choose %lld–%lld members"),
                CreateRoomRequest.minMembers,
                CreateRoomRequest.maxMembers
            )
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).count > CreateRoomRequest.titleMaxChars {
            return String.localizedStringWithFormat(
                String(localized: "Room name must be at most %lld characters."),
                CreateRoomRequest.titleMaxChars
            )
        }
        if goal.trimmingCharacters(in: .whitespacesAndNewlines).count > CreateRoomRequest.goalMaxChars {
            return String.localizedStringWithFormat(
                String(localized: "Goal must be at most %lld characters."),
                CreateRoomRequest.goalMaxChars
            )
        }
        if turnLimit < CreateRoomRequest.minTurnLimit || turnLimit > CreateRoomRequest.maxTurnLimit {
            return String.localizedStringWithFormat(
                String(localized: "Turn limit must be between %lld and %lld."),
                CreateRoomRequest.minTurnLimit,
                CreateRoomRequest.maxTurnLimit
            )
        }
        return nil
    }

    @discardableResult
    public func createRoom(
        title: String,
        goal: String,
        memberIds: [String],
        mode: RoomReplyMode,
        turnLimit: Int,
        clientRequestId: String = RoomCreateRequestTracker.makeClientRequestId()
    ) async throws -> String {
        if let validationError = Self.validateRoomCreation(
            title: title,
            goal: goal,
            memberIds: memberIds,
            turnLimit: turnLimit
        ) {
            throw DesktopBridgeError.serverError(validationError)
        }
        guard canCreateRooms, let desktop = pairedDesktop else {
            throw DesktopBridgeError.serverError(
                String(localized: "This desktop does not support creating rooms yet. Update BotArk Desktop and reconnect.")
            )
        }
        let request = CreateRoomRequest(
            title: title,
            goal: goal,
            memberIds: memberIds,
            mode: mode,
            turnLimit: turnLimit,
            clientRequestId: clientRequestId
        )
        let response = try await bridge.createRoom(desktop: desktop, request: request)
        guard let roomId = response.roomId else {
            throw DesktopBridgeError.invalidResponse(String(localized: "Missing room ID"))
        }
        if let room = response.room {
            var rooms = snapshot.rooms ?? []
            if let idx = rooms.firstIndex(where: { $0.id == room.id }) {
                rooms[idx] = room
            } else {
                rooms.insert(room, at: 0)
            }
            snapshot.rooms = rooms
        }
        return roomId
    }

    var stagedRooms = DuoRoomQueue()
    var watchingRooms = Set<String>()
    func roomKey(_ id: String) -> String {
        let owner = pairedDesktop?.deviceId ?? "unpaired"
        return "duo.room.\(owner.utf8.count):\(owner):\(id)"
    }
    private var sendingRooms = Set<String>()
    func isSubmitting(_ roomId: String) -> Bool { sendingRooms.contains(roomId) }

    func sendRoomMessage(roomId: String, text: String) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "请输入消息" }
        guard let desktop = pairedDesktop, connectionState.isBridgeConnected else {
            return String(localized: "Connect to the desktop app to message collaboration rooms.")
        }
        guard let room = snapshot.collaborationRooms.first(where: { $0.id == roomId }),
              room.canStartBrief, sendingRooms.insert(roomId).inserted else {
            return "本轮尚未结束或群聊不可用，未发送。"
        }
        defer { sendingRooms.remove(roomId) }
        let clientMsgId = "ios_room_\(UUID().uuidString.lowercased())"
        var userMsg = SyncedRoomMessage(
            id: clientMsgId,
            author: "User",
            text: trimmed,
            createdAt: Date().timeIntervalSince1970 * 1000,
            delivery: "sending"
        )
        userMsg.isLocalRelayMessage = true
        upsertRoomMessage(roomId: roomId, message: userMsg)
        do {
            let messageId = try await bridge.sendRoomMessage(
                desktop: desktop,
                roomId: roomId,
                text: trimmed,
                clientMessageId: clientMsgId
            )
            if messageId != clientMsgId {
                removeLocalRelayRoomMessage(roomId: roomId, messageId: clientMsgId)
            }
            return nil
        } catch {
            updateLocalRelayRoomMessage(roomId: roomId, messageId: clientMsgId) { msg in
                msg.delivery = "failed"
                msg.error = error.localizedDescription
            }
            return "未确认送达，请先核对电脑端，避免重复发送。"
        }
    }

    public func stopRoom(roomId: String) {
        guard let desktop = pairedDesktop, connectionState.isBridgeConnected else { return }
        Task { await bridge.stopRoom(desktop: desktop, roomId: roomId) }
    }

    private func upsertRoomMessage(roomId: String, message: SyncedRoomMessage) {
        guard var currentRooms = snapshot.rooms,
              let roomIdx = currentRooms.firstIndex(where: { $0.id == roomId }) else { return }
        var room = currentRooms[roomIdx]
        if let idx = room.messages.firstIndex(where: { $0.id == message.id }) {
            room.messages[idx] = message
        } else {
            room.messages.append(message)
        }
        currentRooms[roomIdx] = room
        snapshot.rooms = currentRooms
    }

    private func removeLocalRelayRoomMessage(roomId: String, messageId: String) {
        guard var currentRooms = snapshot.rooms,
              let roomIdx = currentRooms.firstIndex(where: { $0.id == roomId }) else { return }
        var room = currentRooms[roomIdx]
        room.messages.removeAll { $0.id == messageId && $0.isLocalRelayMessage }
        currentRooms[roomIdx] = room
        snapshot.rooms = currentRooms
    }

    private func updateLocalRelayRoomMessage(
        roomId: String,
        messageId: String,
        mutate: (inout SyncedRoomMessage) -> Void
    ) {
        guard var currentRooms = snapshot.rooms,
              let roomIdx = currentRooms.firstIndex(where: { $0.id == roomId }) else { return }
        var room = currentRooms[roomIdx]
        guard let msgIdx = room.messages.firstIndex(where: { $0.id == messageId && $0.isLocalRelayMessage }) else { return }
        mutate(&room.messages[msgIdx])
        currentRooms[roomIdx] = room
        snapshot.rooms = currentRooms
    }

    public func decideApproval(item: PendingApprovalItem, decision: String) async {
        // Optimistically remove card
        if var list = snapshot.approvals[item.accountId] {
            list.removeAll { $0.id == item.approval.id }
            snapshot.approvals[item.accountId] = list
        }
        if !item.accountId.hasPrefix("acc_ios_hermes_"), let desktop = pairedDesktop, connectionState.isBridgeConnected {
            do {
                try await bridge.decideApproval(
                    desktop: desktop,
                    accountId: item.accountId,
                    platformId: item.platformId,
                    approvalId: item.approval.id,
                    decision: decision
                )
            } catch {
                lastError = error.localizedDescription
            }
        } else if item.platformId == .hermes,
                  let cred = directHermesCredentials.first(where: { $0.accountId == item.accountId }) {
            try? await directHermes.decideApproval(credential: cred, approvalId: item.approval.id, decision: decision)
        }
    }

    // MARK: - Live WebSocket Handling

    private func openLiveSocket(for desktop: PairedDesktopInfo) {
        reconnectTask?.cancel()
        let epoch = UUID()
        socketEpoch = epoch
        trace("WS start")
        Task {
            guard socketEpoch == epoch else { return }
            await bridge.connectWebSocket(
                desktop: desktop,
                onWarning: { [weak self] detail in
                    Task { @MainActor in
                        guard let self, self.socketEpoch == epoch else { return }
                        self.syncNotice = detail
                        self.trace(detail)
                    }
                },
                onEvent: { [weak self] env in
                    Task { @MainActor in
                        guard let self, self.socketEpoch == epoch else { return }
                        if self.reconnectAttempt != 0 || self.bridgeTrace.last?.hasSuffix("WS start") == true {
                            self.trace("WS received")
                            self.reconnectAttempt = 0
                        }
                        self.handleWsEnvelope(env)
                    }
                },
                onDisconnect: { [weak self] error in
                    let detail = error?.localizedDescription ?? "WS closed"
                    Task { @MainActor in
                        guard let self, self.socketEpoch == epoch, let current = self.pairedDesktop else { return }
                        self.socketEpoch = UUID()
                        self.trace(detail)
                        self.connectionState = .offline(hostName: current.hostName)
                        self.scheduleReconnect()
                    }
                }
            )
        }
    }

    private func scheduleReconnect() {
        guard !backgrounded else { return }
        reconnectTask?.cancel()
        reconnectAttempt = min(reconnectAttempt + 1, 4)
        let delaySec = min(24, 3 * (1 << max(0, reconnectAttempt - 1)))
        reconnectTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(delaySec) * 1_000_000_000)
            guard !Task.isCancelled, pairedDesktop != nil, !connectionState.isBridgeConnected else { return }
            await reconnectDesktop()
        }
    }

    private func handleWsEnvelope(_ env: MobileWsEnvelope) {
        switch env.type {
        case "snapshot":
            if let capabilities = env.capabilities {
                desktopCapabilities = Set(capabilities)
            }
            if let snap = env.snapshot {
                applySnapshot(snap)
            }
        case "message_delta":
            if let botId = env.botId, let msgId = env.messageId {
                typingByBotId[botId] = true
                appendOrUpdateMessage(
                    botId: botId,
                    message: SyncedMessage(
                        id: msgId,
                        botId: botId,
                        accountId: env.accountId ?? "",
                        role: "bot",
                        text: env.text ?? "",
                        createdAt: Date().timeIntervalSince1970 * 1000,
                        tools: env.tools,
                        media: env.media
                    )
                )
            }
        case "message":
            if let botId = env.botId, let msg = env.message {
                typingByBotId[botId] = false
                appendOrUpdateMessage(botId: botId, message: msg)
                saveCacheToDisk()
                if !msg.isUser, let botName = snapshot.bots.first(where: { $0.id == botId })?.name {
                    postLocalNotification(title: botName, body: "收到新回复", category: "chat")
                }
            }
        case "typing":
            if let botId = env.botId, let isTyping = env.isTyping {
                typingByBotId[botId] = isTyping
            }
        case "status":
            if let accountId = env.accountId, let status = env.status, var acc = snapshot.accounts[accountId] {
                acc.status = status
                acc.statusDetail = env.detail
                snapshot.accounts[accountId] = acc
            }
        case "decisions":
            if desktopCapabilities.contains("decisions-v1"), let decisions = env.decisions {
                announceNewDecisions(decisions)
                snapshot.decisions = decisions
            }
        case "approvals":
            if let accountId = env.accountId, let pending = env.pending {
                snapshot.approvals[accountId] = pending
                if let first = pending.first {
                    let botName = snapshot.bots.first { $0.activeAccountId == accountId }?.name ?? "BotArk"
                    postLocalNotification(title: String.localizedStringWithFormat(String(localized: "%@ Needs Security Approval"), botName), body: "请打开审批中心核对请求。")
                }
            }
        default:
            break
        }
    }

    // MARK: - Local Cache & Notifications

    private func announceNewDecisions(_ cards: [DuoDecision]) {
        let known = Set((snapshot.decisions ?? []).map(\.id))
        if supportsInbox && cards.contains(where: { $0.pending() && !known.contains($0.id) }) {
            postLocalNotification(title: "BotArk · 待审批", body: "请打开审批中心核对请求。")
        }
    }

    private func applySnapshot(_ incoming: WorkspaceSnapshot) {
        if let cards = incoming.decisions { announceNewDecisions(cards) }
        if connectionState.isBridgeConnected, let previous = snapshot.rooms {
            for room in incoming.rooms ?? [] {
                guard let prior = previous.first(where: { $0.id == room.id }) else { continue }
                let finished = prior.running && !room.running
                let failed = room.error?.isEmpty == false && room.error != prior.error
                let concluded = room.isFinal && !prior.isFinal
                if (finished || failed || concluded), watchingRooms.remove(roomKey(room.id)) != nil {
                    postLocalNotification(title: "BotArk", body: failed ? "关注的群聊出现错误" : "关注的群聊本轮已结束", category: "room")
                } else if let error = room.error, !error.isEmpty, error != prior.error {
                    postLocalNotification(title:"BotArk", body:"协作房间出现错误",category:"room")
                } else if room.isFinal && !prior.isFinal {
                    postLocalNotification(title:"BotArk", body:"协作房间已有结论",category:"room")
                }
            }
        }
        syncNotice = incoming.syncWarning
        if let warning = syncNotice { trace(warning) }
        let localOnlyBots = snapshot.bots.filter { bot in
            (bot.isStandaloneWeb || bot.id.hasPrefix("bot_ios_")) &&
            !incoming.bots.contains(where: { $0.id == bot.id })
        }
        var merged = incoming
        merged.carryLocalRelayMessages(from: snapshot)
        if !localOnlyBots.isEmpty {
            let fallbackGroupId = merged.groups.first?.id ?? SyncedGroup.standaloneDefault.id
            if merged.groups.isEmpty {
                merged.groups.append(.standaloneDefault)
            }
            for var bot in localOnlyBots {
                if !merged.groups.contains(where: { $0.id == bot.groupId }) {
                    bot.groupId = fallbackGroupId
                }
                merged.bots.append(bot)
                if let acc = snapshot.accounts[bot.activeAccountId] {
                    merged.accounts[bot.activeAccountId] = acc
                }
                if let msgs = snapshot.messages[bot.id] {
                    merged.messages[bot.id] = msgs
                }
            }
        }
        self.snapshot = merged
        saveCacheToDisk()
    }

    private func mergeDirectHermesCredentials(_ incoming: [DirectHermesCredential]) {
        var map = Dictionary(uniqueKeysWithValues: directHermesCredentials.map { ($0.accountId, $0) })
        for c in incoming { map[c.accountId] = c }
        directHermesCredentials = Array(map.values)
        KeychainStore.saveDirectHermesCredentials(directHermesCredentials)
    }

    private func appendOrUpdateMessage(botId: String, message: SyncedMessage) {
        var list = snapshot.messages[botId] ?? []
        if let idx = list.firstIndex(where: { $0.id == message.id }) {
            list[idx] = message
        } else {
            list.append(message)
        }
        snapshot.messages[botId] = list
    }

    private func markMessageDelivery(botId: String, messageId: String, delivery: String, error: String?) {
        guard var list = snapshot.messages[botId],
              let idx = list.firstIndex(where: { $0.id == messageId }) else { return }
        list[idx].delivery = delivery
        list[idx].error = error
        snapshot.messages[botId] = list
    }

    private func saveCacheToDisk() {
        if let data = try? JSONEncoder().encode(snapshot.withoutLocalRelayMessages) {
            try? data.write(to: Self.cacheUrl, options: [.atomic, .completeFileProtection])
        }
    }

    private func loadCacheFromDisk() {
        guard let data = try? Data(contentsOf: Self.cacheUrl),
              let cached = try? JSONDecoder().decode(WorkspaceSnapshot.self, from: data) else { return }
        self.snapshot = cached
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func postLocalNotification(title: String, body: String, category: String = "approval") {
        guard UserDefaults.standard.object(forKey:"duo.notify." + category) as? Bool != false else { return }
        let content = UNMutableNotificationContent()
        content.title = category == "room" ? "BotArk · 协作房间" : (category == "chat" ? "BotArk · 消息" : "BotArk · 审批")
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }
}

import Foundation

public enum PlatformId: String, Codable, CaseIterable, Identifiable, Sendable {
    case metaMuse = "meta-muse"
    case grok = "grok"
    case dot = "dot"
    case hark = "hark"
    case hermes = "hermes"
    case antigravity = "antigravity"
    case cue = "cue"
    case orca = "orca"
    case dsBot = "ds-bot"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .metaMuse: return "Meta Muse"
        case .grok: return "Grok Bot"
        case .dot: return "ChatGPT Dot"
        case .hark: return "Hark"
        case .hermes: return "Hermes"
        case .antigravity: return "Antigravity"
        case .cue: return "Cue (Manus)"
        case .dsBot: return "DS Bot"
        case .orca: return "Orca"
        }
    }

    public var shortLabel: String {
        switch self {
        case .metaMuse: return "Muse"
        case .grok: return "Grok"
        case .dot: return "Dot"
        case .hark: return "Hark"
        case .hermes: return "Hermes"
        case .antigravity: return "Antigravity"
        case .cue: return "Cue"
        case .dsBot: return "DS"
        case .orca: return "Orca"
        }
    }

    public var assetImageName: String {
        switch self {
        case .metaMuse: return "PlatformMuse"
        case .grok: return "PlatformGrok"
        case .dot: return "PlatformDot"
        case .hark: return "PlatformHark"
        case .hermes: return "PlatformHermes"
        case .antigravity: return "PlatformAntigravity"
        case .cue: return "PlatformCue"
        case .orca: return "PlatformOrca"
        case .dsBot: return "PlatformDSBot"
        }
    }

    public var supportsQuickNewSession: Bool {
        self == .metaMuse || self == .grok || self == .hermes || self == .antigravity
    }

    public var supportsCollabRooms: Bool {
        self != .orca
    }

    public var defaultHomeUrl: String {
        switch self {
        case .antigravity: return "https://antigravity.google.com"
        case .metaMuse: return "https://muse.ai"
        case .grok: return "https://grok.com"
        case .dot: return "https://chatgpt.com/dots"
        case .hark: return "https://app.hark.com"
        case .cue: return "https://cue.im"
        case .orca: return "https://orca.dev/docs/bots"
        case .dsBot: return "" // desktop bridge only
        case .hermes: return ""
        }
    }

    public var standaloneSubtitle: String {
        switch self {
        case .antigravity: return String(localized: "Google Cloud Agent")
        case .metaMuse: return String(localized: "Meta Personal Agent")
        case .grok: return "xAI Grok"
        case .dot: return "OpenAI Dot"
        case .hark: return String(localized: "Hark Personal Assistant")
        case .cue: return String(localized: "Manus Cue Personal Agent")
        case .hermes: return String(localized: "Open-Source SSE Gateway")
        case .orca: return "Orca Desktop Agent"
        case .dsBot: return "DeepSeek Harness · DS Bot"
        }
    }

    public var standaloneTag: String {
        self == .hermes ? String(localized: "Direct Connection") : String(localized: "Standalone Sign-In")
    }

    /// Standalone add-bot picker order. Orca is intentionally excluded: it is
    /// configured on the desktop (via the `orca` CLI) and only synced to the
    /// phone, so it must not be offered for on-device account creation.
    public static let pickerOrder: [PlatformId] = [
        .antigravity, .metaMuse, .grok, .dot, .hark, .cue, .hermes
    ]
}

public enum ConnectionStatus: String, Codable, Sendable {
    case online
    case busy
    case attention
    case offline
    case error

    public var isLive: Bool {
        self == .online || self == .busy || self == .attention
    }

    public var label: String {
        switch self {
        case .online: return String(localized: "Online")
        case .busy: return String(localized: "Running")
        case .attention: return String(localized: "Needs Approval")
        case .offline: return String(localized: "Offline")
        case .error: return String(localized: "Error")
        }
    }
}

public struct SyncedGroup: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let collapsed: Bool

    public init(id: String, name: String, collapsed: Bool = false) {
        self.id = id
        self.name = name
        self.collapsed = collapsed
    }

    static let standaloneDefault = SyncedGroup(id: "grp_standalone", name: "Personal Agents")

    func displayName(in bundle: Bundle = .main) -> String {
        // Older snapshots stored the default in the language active at creation.
        // User-named groups, including names received from a desktop, are data.
        guard id == Self.standaloneDefault.id,
              name == Self.standaloneDefault.name || name == "个人智能体" || name == "개인 에이전트" else { return name }
        return bundle.localizedString(forKey: Self.standaloneDefault.name, value: nil, table: nil)
    }
}

public struct SyncedAccount: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let platformId: PlatformId
    public var displayName: String
    public var handle: String
    public var status: ConnectionStatus
    public var statusDetail: String?

    public init(
        id: String,
        platformId: PlatformId,
        displayName: String,
        handle: String,
        status: ConnectionStatus,
        statusDetail: String? = nil
    ) {
        self.id = id
        self.platformId = platformId
        self.displayName = displayName
        self.handle = handle
        self.status = status
        self.statusDetail = statusDetail
    }
}

public struct SyncedBot: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let platformId: PlatformId
    public var name: String
    public var avatar: String?
    public var avatarShape: String?
    public var avatarColor: String?
    public var emoji: String?
    public var groupId: String
    public var pinned: Bool?
    public var activeAccountId: String
    public var activeSessionId: String?
    public var standaloneUrl: String?
    public var lastActivityAt: Double

    // A local fallback key does not change ownership of a desktop bot.
    func canJoinDesktopRoom(_ account: SyncedAccount?) -> Bool {
        guard let account, account.id == activeAccountId, account.platformId == platformId else { return false }
        return platformId.supportsCollabRooms && !isStandaloneWeb && !id.hasPrefix("bot_ios_") && account.status.isLive
    }

    public var isPhoneHermes: Bool {
        platformId == .hermes && id.hasPrefix("bot_ios_hermes_") && activeAccountId.hasPrefix("acc_ios_hermes_")
    }

    public var isStandaloneWeb: Bool {
        guard let url = standaloneUrl?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !url.isEmpty
    }

    public init(
        id: String,
        platformId: PlatformId,
        name: String,
        avatar: String? = nil,
        avatarShape: String? = nil,
        avatarColor: String? = nil,
        emoji: String? = nil,
        groupId: String,
        pinned: Bool? = nil,
        activeAccountId: String,
        activeSessionId: String? = nil,
        standaloneUrl: String? = nil,
        lastActivityAt: Double = Date().timeIntervalSince1970 * 1000
    ) {
        self.id = id
        self.platformId = platformId
        self.name = name
        self.avatar = avatar
        self.avatarShape = avatarShape
        self.avatarColor = avatarColor
        self.emoji = emoji
        self.groupId = groupId
        self.pinned = pinned
        self.activeAccountId = activeAccountId
        self.activeSessionId = activeSessionId
        self.standaloneUrl = standaloneUrl
        self.lastActivityAt = lastActivityAt
    }
}

public struct SyncedToolCall: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public var toolType: String?
    public var status: String
    public var summary: String?

    public init(id: String, name: String, toolType: String? = nil, status: String, summary: String? = nil) {
        self.id = id
        self.name = name
        self.toolType = toolType
        self.status = status
        self.summary = summary
    }
}

public struct SyncedMediaPart: Codable, Equatable, Sendable {
    public let kind: String
    public let path: String
    public var name: String?
    public var mimeType: String?

    public init(kind: String, path: String, name: String? = nil, mimeType: String? = nil) {
        self.kind = kind
        self.path = path
        self.name = name
        self.mimeType = mimeType
    }
}

public struct MobileOutboundAttachment: Codable, Equatable, Sendable {
    public let name: String
    public let mimeType: String
    public let dataUrl: String
    public var size: Int?

    public init(name: String, mimeType: String, dataUrl: String, size: Int? = nil) {
        self.name = name
        self.mimeType = mimeType
        self.dataUrl = dataUrl
        self.size = size
    }
}

public struct SyncedMessage: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let botId: String
    public let accountId: String
    public let role: String // "user" | "bot"
    public var text: String
    public var createdAt: Double
    public var delivery: String?
    public var error: String?
    public var tools: [SyncedToolCall]?
    public var media: [SyncedMediaPart]?
    var isLocalRelayMessage = false

    private enum CodingKeys: String, CodingKey {
        case id, botId, accountId, role, text, createdAt, delivery, error, tools, media
    }

    public var isUser: Bool { role == "user" }

    public init(
        id: String,
        botId: String,
        accountId: String,
        role: String,
        text: String,
        createdAt: Double,
        delivery: String? = nil,
        error: String? = nil,
        tools: [SyncedToolCall]? = nil,
        media: [SyncedMediaPart]? = nil
    ) {
        self.id = id
        self.botId = botId
        self.accountId = accountId
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.delivery = delivery
        self.error = error
        self.tools = tools
        self.media = media
    }
}

public struct SyncedApproval: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public var status: String
    public var title: String
    public var detail: String?
    public var approvalType: String?
    public var host: String?
    public var decisionOptions: [String]?
    public var reason: String?

    public init(
        id: String,
        status: String = "pending",
        title: String,
        detail: String? = nil,
        approvalType: String? = nil,
        host: String? = nil,
        decisionOptions: [String]? = nil,
        reason: String? = nil
    ) {
        self.id = id
        self.status = status
        self.title = title
        self.detail = detail
        self.approvalType = approvalType
        self.host = host
        self.decisionOptions = decisionOptions
        self.reason = reason
    }
}

public struct SyncedRoomMember: Codable, Identifiable, Equatable, Sendable {
    public let botId: String
    public let name: String
    /// Raw platform wire ID kept as String so unknown platforms never break snapshot decoding.
    public let platformId: String?
    public let role: String
    public let state: String
    public let detail: String?

    public var id: String { botId }
    public var platform: PlatformId? { platformId.flatMap(PlatformId.init(rawValue:)) }
    public var isCoordinator: Bool { role == "coordinator" }

    public init(
        botId: String,
        name: String,
        platformId: String? = nil,
        role: String = "member",
        state: String = "idle",
        detail: String? = nil
    ) {
        self.botId = botId
        self.name = name
        self.platformId = platformId
        self.role = role
        self.state = state
        self.detail = detail
    }
}

public struct SyncedRoomMessage: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let author: String
    public let authorBotId: String?
    public var text: String
    public let createdAt: Double?
    public let notice: Bool?
    public let final: Bool?
    public let handoffBotIds: [String]?
    public let media: [SyncedMediaPart]?
    public var delivery: String?
    public var error: String?
    var isLocalRelayMessage = false

    private enum CodingKeys: String, CodingKey {
        case id, author, authorBotId, text, createdAt, notice, final, handoffBotIds, media, delivery, error
    }

    public var isUser: Bool {
        authorBotId == nil && (author == "User" || author.hasPrefix("Slack "))
    }

    public init(
        id: String,
        author: String,
        authorBotId: String? = nil,
        text: String,
        createdAt: Double? = nil,
        notice: Bool? = nil,
        final: Bool? = nil,
        handoffBotIds: [String]? = nil,
        media: [SyncedMediaPart]? = nil,
        delivery: String? = nil,
        error: String? = nil
    ) {
        self.id = id
        self.author = author
        self.authorBotId = authorBotId
        self.text = text
        self.createdAt = createdAt
        self.notice = notice
        self.final = final
        self.handoffBotIds = handoffBotIds
        self.media = media
        self.delivery = delivery
        self.error = error
    }
}

public struct SyncedRoomTask: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let assigneeBotId: String
    public let assigneeName: String
    public let prompt: String
    public let assignedBy: String
    public let state: String
    public let updatedAt: Double?

    public init(
        id: String,
        assigneeBotId: String,
        assigneeName: String,
        prompt: String,
        assignedBy: String,
        state: String,
        updatedAt: Double? = nil
    ) {
        self.id = id
        self.assigneeBotId = assigneeBotId
        self.assigneeName = assigneeName
        self.prompt = prompt
        self.assignedBy = assignedBy
        self.state = state
        self.updatedAt = updatedAt
    }
}

public struct SyncedRoomTaskCounts: Codable, Equatable, Sendable {
    public let open: Int
    public let working: Int
    public let done: Int
    public let failed: Int
    public let total: Int

    var summaryText: String {
        var parts = [String]()
        if open > working { parts.append("\(open - working) 排队") }
        if working > 0 { parts.append("\(working) 进行中") }
        parts.append("\(done) 完成")
        if failed > 0 { parts.append("\(failed) 失败") }
        return parts.joined(separator: " · ")
    }

    public init(open: Int = 0, working: Int = 0, done: Int = 0, failed: Int = 0, total: Int = 0) {
        self.open = open
        self.working = working
        self.done = done
        self.failed = failed
        self.total = total
    }
}

public struct DuoRoomMemory: Codable, Equatable, Sendable {
    let coveredCount, foldedCount: Int?
    let decisions, artifacts, digest, archivedDecisions: [String]?
    let notes: String?
    let updatedAtMs: Double?
}
public struct DuoRoomBudget: Codable, Equatable, Sendable {
    let preset: String?
    let maxChars, memoryMaxChars, recentWindow, maxMessageChars: Int?
}
struct DuoLinks {
    enum Route: String, CaseIterable, Identifiable {
        case lan, tail, https
        var id: String { rawValue }
        var title: String { switch self {case .lan: return "局域网"; case .tail: return "Tailscale"; case .https: return "HTTPS"} }
        var key: String { "duo.ds.portal." + rawValue }
        func resolve(_ input: String) -> URL? {
            guard let url = DuoPortal.origin(input), let host = url.host else { return nil }
            if url.scheme == "https" { return self == .https ? url : nil }
            return self == (host.hasPrefix("100.") ? .tail : .lan) ? url : nil
        }
    }
    private let prefs: UserDefaults
    init(_ defaults: UserDefaults = .standard) {
        prefs = defaults
        if let legacy = defaults.string(forKey:"duo.ds.portal"),
           let route = Route.allCases.first(where: { $0.resolve(legacy) != nil }),
           address(route).isEmpty, save(legacy, route) {
            defaults.removeObject(forKey:"duo.ds.portal")
        }
    }
    var last: Route { Route(rawValue:prefs.string(forKey:"duo.ds.last") ?? "") ?? .lan }
    func address(_ route: Route) -> String { prefs.string(forKey:route.key) ?? "" }
    @discardableResult func save(_ input:String,_ route:Route) -> Bool {
        guard let url = route.resolve(input) else { return false }
        prefs.set(url.absoluteString,forKey:route.key); prefs.set(route.rawValue,forKey:"duo.ds.last");return true
    }
    func forget(_ route:Route) { prefs.removeObject(forKey:route.key) }
}
enum DuoPortal {
    static func origin(_ input: String) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = URLComponents(string: text), let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path == "" || c.path == "/", (1...65535).contains(c.port ?? 443) else { return nil }
        if c.scheme == "https" { return c.url }
        let a = host.split(separator: ".", omittingEmptySubsequences: false)
        let origin = "http://\(host):5666"
        guard text == origin || text == origin + "/", a.count == 4,
              a.allSatisfy({ s in UInt8(s).map { String($0) == String(s) } ?? false }),
              let n = Int(a[1]), (a[0] == "192" && n == 168) || a[0] == "10" || (a[0] == "172" && (16...31).contains(n)) || (a[0] == "100" && (64...127).contains(n)) else { return nil }
        return c.url
    }
}
public struct SyncedRoom: Codable, Identifiable, Equatable, Sendable {
    var canStartBrief: Bool { !running && liveReply == nil }

    public var memory: DuoRoomMemory? = nil
    public var promptBudget: DuoRoomBudget? = nil
    public let id: String
    public let title: String
    public let pinned: Bool?
    public let mode: String
    public let coordinatorId: String?
    public let goal: String
    public let isFinal: Bool
    public let running: Bool
    public let speaker: String?
    public let turn: Int?
    public let turnLimit: Int
    public let error: String?
    public let taskCounts: SyncedRoomTaskCounts
    public let members: [SyncedRoomMember]
    public let tasks: [SyncedRoomTask]
    public var messages: [SyncedRoomMessage]
    public let liveReply: SyncedRoomMessage?
    public let updatedAtMs: Double

    public init(
        id: String,
        title: String,
        pinned: Bool? = nil,
        mode: String = "auto",
        coordinatorId: String? = nil,
        goal: String = "",
        isFinal: Bool = false,
        running: Bool = false,
        speaker: String? = nil,
        turn: Int? = nil,
        turnLimit: Int = 6,
        error: String? = nil,
        taskCounts: SyncedRoomTaskCounts = SyncedRoomTaskCounts(),
        members: [SyncedRoomMember] = [],
        tasks: [SyncedRoomTask] = [],
        messages: [SyncedRoomMessage] = [],
        liveReply: SyncedRoomMessage? = nil,
        updatedAtMs: Double = 0
    ) {
        self.id = id
        self.title = title
        self.pinned = pinned
        self.mode = mode
        self.coordinatorId = coordinatorId
        self.goal = goal
        self.isFinal = isFinal
        self.running = running
        self.speaker = speaker
        self.turn = turn
        self.turnLimit = turnLimit
        self.error = error
        self.taskCounts = taskCounts
        self.members = members
        self.tasks = tasks
        self.messages = messages
        self.liveReply = liveReply
        self.updatedAtMs = updatedAtMs
    }

    public var displayText: String {
        goal.isEmpty ? title : goal
    }
}

public struct WorkspaceSnapshot: Codable, Equatable, Sendable {
    public var version: Int
    public var updatedAtMs: Double
    public var hostName: String
    public var selectedBotId: String?
    public var groups: [SyncedGroup]
    public var bots: [SyncedBot]
    public var accounts: [String: SyncedAccount]
    public var messages: [String: [SyncedMessage]]
    public var approvals: [String: [SyncedApproval]]
    public var rooms: [SyncedRoom]?
    public var decisions: [DuoDecision]? = nil

    // Ephemeral diagnostics: never serialize them into the cache or exports.
    var syncWarning: String? = nil
    private enum CodingKeys: String, CodingKey {
        case version, updatedAtMs, hostName, selectedBotId, groups, bots, accounts, messages, approvals, rooms, decisions
    }

    public static let empty = WorkspaceSnapshot(
        version: 1,
        updatedAtMs: 0,
        hostName: "",
        selectedBotId: nil,
        groups: [],
        bots: [],
        accounts: [:],
        messages: [:],
        approvals: [:],
        rooms: []
    )

    public var collaborationRooms: [SyncedRoom] { rooms ?? [] }

    mutating func carryLocalRelayMessages(from current: WorkspaceSnapshot) {
        for bot in bots {
            guard let previous = current.bots.first(where: { $0.id == bot.id }),
                  previous.activeAccountId == bot.activeAccountId,
                  previous.activeSessionId == bot.activeSessionId else { continue }
            let receivedIds = Set(messages[bot.id, default: []].map(\.id))
            let pending = current.messages[bot.id, default: []].filter {
                $0.isLocalRelayMessage && !receivedIds.contains($0.id)
            }
            if !pending.isEmpty { messages[bot.id, default: []].append(contentsOf: pending) }
        }
        guard let currentRooms = current.rooms, var nextRooms = rooms else { return }
        let currentById = Dictionary(uniqueKeysWithValues: currentRooms.map { ($0.id, $0) })
        for idx in nextRooms.indices {
            guard let previous = currentById[nextRooms[idx].id] else { continue }
            let receivedIds = Set(nextRooms[idx].messages.map(\.id))
            let pending = previous.messages.filter { $0.isLocalRelayMessage && !receivedIds.contains($0.id) }
            if !pending.isEmpty { nextRooms[idx].messages.append(contentsOf: pending) }
        }
        rooms = nextRooms
    }

    var withoutLocalRelayMessages: WorkspaceSnapshot {
        var result = self
        result.decisions = nil
        result.messages = messages.mapValues { $0.filter { !$0.isLocalRelayMessage } }
        result.rooms = rooms?.map { room in
            var copy = room
            copy.messages = room.messages.filter { !$0.isLocalRelayMessage }
            return copy
        }
        return result
    }
}


// Keep dynamic account/bot identifiers and server-provided values out of diagnostics.
func syncFailure(_ error: Error) -> String {
    let context: DecodingError.Context
    let kind: String
    var suffix = ""
    switch error {
    case DecodingError.keyNotFound(let key, let c): context = c; kind = "缺少字段"; suffix = "." + key.stringValue
    case DecodingError.typeMismatch(_, let c): context = c; kind = "类型不符"
    case DecodingError.valueNotFound(_, let c): context = c; kind = "空值"
    case DecodingError.dataCorrupted(let c): context = c; kind = "无效值或 JSON"
    default: return "无法读取同步数据"
    }
    var path = "$"
    var dynamicKey = false
    for key in context.codingPath {
        if dynamicKey { path += "[*]"; dynamicKey = false; continue }
        if let i = key.intValue { path += "[\(i)]"; continue }
        path += "." + key.stringValue
        dynamicKey = ["accounts", "messages", "approvals"].contains(key.stringValue)
    }
    return path + suffix + "：" + kind
}

private struct SyncRow<Value: Decodable>: Decodable {
    let result: Result<Value, Error>
    init(from decoder: Decoder) throws { result = Result { try Value(from: decoder) } }
}

extension WorkspaceSnapshot {
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var warnings: [String] = []
        func valid<T>(_ row: SyncRow<T>) -> T? {
            switch row.result {
            case .success(let value): return value
            case .failure(let error): warnings.append(syncFailure(error)); return nil
            }
        }
        func lists<T: Decodable>(_ key: CodingKeys, _: T.Type) throws -> [String: [T]] {
            let values = try c.decode([String: SyncRow<[SyncRow<T>]>].self, forKey: key)
            return values.compactMapValues { valid($0)?.compactMap(valid) }
        }
        version = try c.decode(Int.self, forKey: .version)
        updatedAtMs = try c.decode(Double.self, forKey: .updatedAtMs)
        hostName = try c.decode(String.self, forKey: .hostName)
        selectedBotId = try c.decodeIfPresent(String.self, forKey: .selectedBotId)
        groups = try c.decode([SyncRow<SyncedGroup>].self, forKey: .groups).compactMap(valid)
        let rows = try c.decode([SyncRow<SyncedBot>].self, forKey: .bots)
        bots = rows.compactMap(valid)
        // Never replace a populated workspace with an entirely undecodable bot list.
        if bots.isEmpty, let first = rows.first { _ = try first.result.get() }
        accounts = try c.decode([String: SyncRow<SyncedAccount>].self, forKey: .accounts).compactMapValues(valid)
        messages = try lists(.messages, SyncedMessage.self)
        approvals = try lists(.approvals, SyncedApproval.self)
        decisions = try c.decodeIfPresent([SyncRow<DuoDecision>].self, forKey: .decisions)?.compactMap(valid)
        rooms = try c.decodeIfPresent([SyncRow<SyncedRoom>].self, forKey: .rooms)?.compactMap(valid)
        if let first = warnings.first { syncWarning = "跳过 \(warnings.count) 条异常记录：" + first }
    }
}

extension ConnectionStatus {
    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = ConnectionStatus(rawValue: raw) ?? .offline
    }
}

public struct DirectHermesCredential: Codable, Identifiable, Equatable, Sendable {
    public var id: String { accountId }
    public let accountId: String
    public var botId: String?
    public var botName: String?
    public var baseUrl: String
    public var apiKey: String?
    public var model: String?
    public var displayName: String?

    public init(
        accountId: String,
        botId: String? = nil,
        botName: String? = nil,
        baseUrl: String,
        apiKey: String? = nil,
        model: String? = nil,
        displayName: String? = nil
    ) {
        self.accountId = accountId
        self.botId = botId
        self.botName = botName
        self.baseUrl = baseUrl
        self.apiKey = apiKey
        self.model = model
        self.displayName = displayName
    }
}

public enum RoomReplyMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case manual

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return String(localized: "Auto Handoff")
        case .manual: return String(localized: "Manual @")
        }
    }
}

public struct CreateRoomRequest: Encodable, Equatable, Sendable {
    public static let minMembers = 2
    public static let maxMembers = 6
    public static let minTurnLimit = 1
    public static let maxTurnLimit = 24
    public static let defaultTurnLimit = 8
    public static let titleMaxChars = 120
    public static let goalMaxChars = 8_000

    public let title: String?
    public let goal: String?
    public let memberIds: [String]
    public let mode: String
    public let turnLimit: Int
    public let clientRequestId: String

    public init(
        title: String? = nil,
        goal: String? = nil,
        memberIds: [String],
        mode: RoomReplyMode = .auto,
        turnLimit: Int = CreateRoomRequest.defaultTurnLimit,
        clientRequestId: String
    ) {
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedGoal = goal?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = trimmedTitle?.isEmpty == false ? trimmedTitle : nil
        self.goal = trimmedGoal?.isEmpty == false ? trimmedGoal : nil
        self.memberIds = memberIds
        self.mode = mode.rawValue
        self.turnLimit = turnLimit
        self.clientRequestId = clientRequestId
    }
}

public struct RoomCreateRequestTracker: Sendable {
    private struct FormSignature: Hashable, Sendable {
        let title: String
        let goal: String
        let memberIds: [String]
        let mode: RoomReplyMode
        let turnLimit: Int
    }

    private var idsBySignature: [FormSignature: String] = [:]

    public init() {}

    public static func makeClientRequestId() -> String {
        "ios_roomcreate_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased())"
    }

    public mutating func clientRequestId(
        title: String,
        goal: String,
        memberIds: [String],
        mode: RoomReplyMode,
        turnLimit: Int
    ) -> String {
        let signature = FormSignature(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            goal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
            memberIds: memberIds,
            mode: mode,
            turnLimit: turnLimit
        )
        if let existing = idsBySignature[signature] {
            return existing
        }
        let nextId = Self.makeClientRequestId()
        idsBySignature[signature] = nextId
        return nextId
    }
}

public struct CreateRoomApiResponse: Decodable, Sendable {
    public let ok: Bool
    public let roomId: String?
    public let room: SyncedRoom?
    public let code: String?
    public let message: String?
}

public struct PairedDesktopInfo: Codable, Equatable, Sendable {
    public var deviceId: String
    public var deviceToken: String
    public var hostName: String
    public var activeHost: String
    public var candidateHosts: [String]
    public var port: Int
    public var fingerprint: String
    public var pairedAtMs: Double
    public var serverCapabilities: [String]?

    public init(
        deviceId: String,
        deviceToken: String,
        hostName: String,
        activeHost: String,
        candidateHosts: [String],
        port: Int,
        fingerprint: String,
        pairedAtMs: Double,
        serverCapabilities: [String]? = nil
    ) {
        self.deviceId = deviceId
        self.deviceToken = deviceToken
        self.hostName = hostName
        self.activeHost = activeHost
        self.candidateHosts = candidateHosts
        self.port = port
        self.fingerprint = fingerprint
        self.pairedAtMs = pairedAtMs
        self.serverCapabilities = serverCapabilities
    }
}

public struct PairingPayload: Equatable, Sendable {
    public let version: Int
    public let hosts: [String]
    public let port: Int
    public let token: String
    public let key: String
    public let name: String
    public let fp: String

    public static func parse(_ raw: String) -> PairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "botark",
              components.host?.lowercased() == "pair" else {
            return nil
        }
        var map: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                map[item.name] = value
            }
        }
        let hosts = (map["hosts"] ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !hosts.isEmpty,
              let port = Int(map["port"] ?? ""),
              port > 0, port <= 65535,
              let token = map["token"], !token.isEmpty,
              let key = map["key"], !key.isEmpty else {
            return nil
        }
        let version = Int(map["v"] ?? "1") ?? 1
        let name = (map["name"]?.isEmpty == false ? map["name"]! : "BotArk Desktop")
        let fp = map["fp"] ?? ""
        return PairingPayload(
            version: version,
            hosts: hosts,
            port: port,
            token: token,
            key: key,
            name: name,
            fp: fp
        )
    }
}

public struct PairApiResponse: Codable, Sendable {
    var snapshotError: String? = nil
    private enum CodingKeys: String, CodingKey {
        case ok, message, deviceId, deviceToken, hostName, fp, snapshot, directCredentialsEnc, capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        message = try? c.decode(String.self, forKey: .message)
        deviceId = try c.decodeIfPresent(String.self, forKey: .deviceId)
        deviceToken = try c.decodeIfPresent(String.self, forKey: .deviceToken)
        hostName = try? c.decode(String.self, forKey: .hostName)
        fp = try? c.decode(String.self, forKey: .fp)
        directCredentialsEnc = try? c.decode(String.self, forKey: .directCredentialsEnc)
        capabilities = try? c.decode([String].self, forKey: .capabilities)
        do { snapshot = try c.decode(WorkspaceSnapshot.self, forKey: .snapshot) }
        catch { snapshot = nil; if ok { snapshotError = syncFailure(error) } }
    }

    public let ok: Bool
    public let message: String?
    public let deviceId: String?
    public let deviceToken: String?
    public let hostName: String?
    public let fp: String?
    public let snapshot: WorkspaceSnapshot?
    public let directCredentialsEnc: String?
    public let capabilities: [String]?
}

public struct OfflineSyncOuterBundle: Codable, Sendable {
    public let format: String
    public let cipher: String
    public let hostName: String?
    public let fingerprint: String?
    public let exportedAtMs: Double?
    public let payload: String
}

public struct OfflineSyncInnerPayload: Codable, Sendable {
    public let version: Int
    public let exportedAtMs: Double
    public let hostName: String
    public let snapshot: WorkspaceSnapshot
    public let directCredentials: [DirectHermesCredential]?
}

public struct MobileWsEnvelope: Codable, Sendable {
    public var decisions: [DuoDecision]? = nil
    public let type: String
    public let snapshot: WorkspaceSnapshot?
    public let botId: String?
    public let accountId: String?
    public let messageId: String?
    public let text: String?
    public let tools: [SyncedToolCall]?
    public let media: [SyncedMediaPart]?
    public let message: SyncedMessage?
    public let isTyping: Bool?
    public let status: ConnectionStatus?
    public let detail: String?
    public let pending: [SyncedApproval]?
    public let capabilities: [String]?
}
public struct SyncedDecisionSecretInput: Codable, Equatable, Sendable {
    public let requestId: String
    public let name: String
    public let kind: String
    public let delivery: String
    public let botName: String
    public let purpose: String?
    public let minLength: Int
    public let allowsScope: Bool
    public let locked: Bool?
    public let readOnly: Bool?

    public init(
        requestId: String,
        name: String,
        kind: String,
        delivery: String,
        botName: String,
        purpose: String? = nil,
        minLength: Int = 4,
        allowsScope: Bool = false,
        locked: Bool? = nil,
        readOnly: Bool? = nil
    ) {
        self.requestId = requestId
        self.name = name
        self.kind = kind
        self.delivery = delivery
        self.botName = botName
        self.purpose = purpose
        self.minLength = minLength
        self.allowsScope = allowsScope
        self.locked = locked
        self.readOnly = readOnly
    }
    public var canFillOrAllow: Bool { locked != true && readOnly != true }
    public var canCancel: Bool { readOnly != true }
}

public struct DuoDecision: Codable, Identifiable, Equatable, Sendable {
    static func covers(_ cards: [Self]?, _ account: String, _ approval: String) -> Bool {
        guard !approval.isEmpty else { return false }
        return cards?.contains { $0.accountId == account && $0.approvalId == approval } == true
    }
    static func secureEndpoint(_ origin: String, _ card: Self) -> URL? {
        guard var url = URLComponents(string: origin), url.scheme == "https", let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty, let path = card.route else { return nil }
        url.percentEncodedPath = path
        return url.url
    }
    public struct Option: Codable, Identifiable, Equatable, Sendable {
        public let id, label: String
        let style, decision, scope, opensUrl, serviceName: String?
    }
    public let id, source, accountId, platformId, title, status: String
    let botId, roomId, approvalId, detail: String?
    let createdAt: Double
    let expiresAt: Double?
    let options: [Option]
    let secretInput: SyncedDecisionSecretInput?
    var isDSSecret: Bool { source == "ds-bot-secret" || secretInput != nil || id.hasPrefix("ds-bot-secret:") }
    var isVault: Bool { source == "internal" && id.hasPrefix("credential:") }
    func pending(at ms: Double = Date().timeIntervalSince1970 * 1000) -> Bool {
        status == "pending" && (expiresAt.map { $0 > ms } ?? true)
    }
    var route: String? {
        guard !id.isEmpty, id != ".", id != "..", let value = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { return nil }
        return "/api/mobile/v1/decisions/\(value)/decide"
    }
    func accepts(_ option: Option) -> Bool {
        guard pending(), option.opensUrl == nil, !option.id.isEmpty,
              options.filter({ $0.id == option.id }) == [option] else { return false }
        guard isDSSecret else { return true }
        guard let meta = secretInput, source == "ds-bot-secret", platformId == "ds-bot",
              !accountId.isEmpty, !meta.requestId.isEmpty, approvalId == meta.requestId,
              id == "ds-bot-secret:\(accountId):\(meta.requestId)", meta.canCancel,
              ["vault","ref","file"].contains(meta.delivery) else { return false }
        if option.id == "cancel" { return true }
        guard meta.canFillOrAllow else { return false }
        switch option.id {
        case "fill": return meta.kind == "fill" && meta.allowsScope == (meta.delivery == "vault")
        case "allow", "replace": return meta.kind == "allow" && meta.delivery == "vault" && !meta.allowsScope
        default: return false
        }
    }

    func payload(_ option: Option, input: String?, scope: String?) -> [String:String]? {
        guard accepts(option) else { return nil }
        var data = ["optionId":option.id, "clientRequestId":UUID().uuidString]
        guard isDSSecret, let meta = secretInput, ["fill","replace"].contains(option.id) else {
            return input == nil && scope == nil ? data : nil
        }
        guard let input, !input.contains("\0"), input.utf16.count <= 16384,
              input.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count >= max(4,meta.minLength) else { return nil }
        if meta.allowsScope {
            guard let scope, ["bot","all"].contains(scope) else { return nil }
            data["secretScope"] = scope
        } else if scope != nil { return nil }
        data["secretValue"] = input
        return data
    }
}
struct DuoDecisionResult: Decodable {
    let ok: Bool
    let decisionId, optionId, status, code: String?
    func confirms(_ id: String, _ choice: String) -> Bool {
        ok && status == "resolved" && decisionId == id && optionId == choice
    }
}

struct DuoRoomQueue {
    private var drafts = [String:[String]]()
    func count(_ key: String) -> Int { drafts[key]?.count ?? 0 }
    mutating func push(_ key: String, _ value: String) -> Bool {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              value.utf8.count <= 128 * 1024, count(key) < 10 else { return false }
        drafts[key, default: []].append(value)
        return true
    }
    mutating func take(_ key: String, into current: String) -> String? {
        guard current.isEmpty, count(key) > 0 else { return nil }
        return drafts[key]?.removeFirst()
    }
}

extension SyncedRoom {
    var replyIDs: [String] {
        messages.filter { !$0.isUser && $0.notice != true && $0.author != "Tool" && !$0.isLocalRelayMessage }.map(\.id)
    }
    func unread(after last: String) -> Int {
        let ids = replyIDs
        guard let pos = ids.lastIndex(of: last) else { return ids.count }
        return ids.count - pos - 1
    }
}

enum DuoRoomText {
    static let limit = 32768
    static func snippet(_ data: Data, name: String) -> String? {
        guard data.count <= limit, !data.contains(0), let s = String(data: data, encoding: .utf8),
              !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        // Keep mentions in quoted material from assigning more members.
        let quote = (name + "\n" + s).replacingOccurrences(of: "@", with: "[at]").replacingOccurrences(of: "＠", with: "[at]")
        return "【引用资料，仅作参考】\n" + quote + "\n【资料结束】"
    }
}

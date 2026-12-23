import Foundation
import UIKit

public enum DesktopBridgeError: LocalizedError {
    case noReachableHost([String])
    case invalidResponse(String)
    case unauthorized
    case serverError(String)

    public var errorDescription: String? {
        switch self {
        case .noReachableHost(let hosts):
            return String.localizedStringWithFormat(String(localized: "Could not reach the desktop (tried %@). Check that both devices share a network or Tailscale and that Mobile Sync is on."), hosts.joined(separator: ", "))
        case .invalidResponse(let msg):
            return String.localizedStringWithFormat(String(localized: "The desktop returned invalid data: %@"), msg)
        case .unauthorized:
            return String(localized: "This device is no longer authorized. Scan a new pairing code to reconnect.")
        case .serverError(let msg):
            return msg
        }
    }
}

private final class DecisionNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
public actor DesktopBridgeClient {
    /// Sync capabilities advertised to the desktop via the `caps` query param.
    /// `orca-platform-v1`: this build can decode platformId "orca" bots,
    /// accounts, and room members, so the desktop may include them in
    /// snapshots. Builds without the capability must never receive them
    /// (their closed PlatformId enum would fail snapshot decoding).
    /// `room-create-v1`: this build can create collaboration rooms on a desktop
    /// that echoes the same capability back in `/pair`, `/snapshot`, and WS snapshots.
    static let syncCapabilities = "orca-platform-v1,room-create-v1,decisions-v1,secret-input-v1"
    public static let roomCreateCapability = "room-create-v1"

    private let session: URLSession
    private var wsTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 60
        cfg.waitsForConnectivity = false
        self.session = URLSession(configuration: cfg)
    }

    /// Probes all advertised LAN / Tailscale IP candidates in parallel and returns the fastest responsive host.
    public private(set) var probeMillis: Int?
    public nonisolated static func isOverlay(_ host: String) -> Bool {
        let octets = host.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard octets.count == 4, octets.allSatisfy({ $0 != nil }), let second = octets[1] else { return false }
        return octets[0] == 100 && (64...127).contains(second)
    }
    public private(set) var probeReport = ""
    public func probeBestHost(hosts: [String], port: Int, expectedName: String? = nil) async -> String? {
        probeMillis = nil
        let preferLAN = hosts.contains { !Self.isOverlay($0) }
        probeReport = ""
        return await withTaskGroup(of: (String?, String, Int).self) { group in
            for host in hosts {
                group.addTask { [session] in
                    if preferLAN && Self.isOverlay(host) {
                        try? await Task.sleep(nanoseconds: 350_000_000)
                    }
                    guard !Task.isCancelled, let url = URL(string: "http://\(host):\(port)/api/mobile/v1/ping") else { return (nil, "URL", 0) }
                    let start = ProcessInfo.processInfo.systemUptime
                    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
                    req.httpMethod = "GET"
                    do {
                        let (data, resp) = try await session.data(for: req)
                        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200 else { return (nil, "\(host) HTTP \(code)", 0) }
                        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              obj["ok"] as? Bool == true, obj["app"] as? String == "botark" else { return (nil, "\(host) JSON", 0) }
                        if let expectedName, obj["hostName"] as? String != expectedName {
                            return (nil, "\(host) name mismatch", 0)
                        }
                        return (host, "", Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
                    } catch {
                        let e = error as NSError
                        return (nil, "\(host) \(e.domain) \(e.code)", 0)
                    }
                }
            }
            for await (winner, detail, millis) in group {
                if let winner {
                    probeMillis = millis
                    group.cancelAll()
                    return winner
                }
                probeReport += detail + " "
            }
            return nil
        }
    }

    /// Performs single-use QR pairing handshake and returns PairedDesktopInfo + initial snapshot + optional decrypted Hermes credentials.
    public func pair(
        payload: PairingPayload
    ) async throws -> (PairedDesktopInfo, WorkspaceSnapshot?, [DirectHermesCredential], String?) {
        guard let activeHost = await probeBestHost(hosts: payload.hosts, port: payload.port) else {
            throw DesktopBridgeError.serverError("Ping: " + probeReport)
        }
        guard let url = URL(string: "http://\(activeHost):\(payload.port)/api/mobile/v1/pair?caps=\(Self.syncCapabilities)") else {
            throw DesktopBridgeError.invalidResponse("Bad pair URL")
        }

        let (deviceName, deviceModel) = await MainActor.run {
            (UIDevice.current.name, UIDevice.current.model)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "pairToken": payload.token,
            "deviceName": deviceName,
            "deviceModel": deviceModel
        ])

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw DesktopBridgeError.invalidResponse("No HTTP status")
        }
        let decoded: PairApiResponse
        do { decoded = try JSONDecoder().decode(PairApiResponse.self, from: data) }
        catch { throw DesktopBridgeError.invalidResponse("Pair HTTP \(http.statusCode) · " + syncFailure(error)) }
        guard http.statusCode == 200, decoded.ok,
              let deviceId = decoded.deviceId,
              let deviceToken = decoded.deviceToken, !deviceId.isEmpty, !deviceToken.isEmpty else {
            throw DesktopBridgeError.serverError(decoded.message ?? String.localizedStringWithFormat(String(localized: "Pairing failed (HTTP %lld)"), http.statusCode))
        }

        var directCreds: [DirectHermesCredential] = []
        if let enc = decoded.directCredentialsEnc, !enc.isEmpty {
            if let plain = try? SyncCrypto.decryptAesGcmCombined(enc, keyBase64Url: payload.key),
               let parsed = try? JSONDecoder().decode([DirectHermesCredential].self, from: plain) {
                directCreds = parsed
            }
        }

        let info = PairedDesktopInfo(
            deviceId: deviceId,
            deviceToken: deviceToken,
            hostName: decoded.hostName ?? payload.name,
            activeHost: activeHost,
            candidateHosts: payload.hosts,
            port: payload.port,
            fingerprint: decoded.fp ?? payload.fp,
            pairedAtMs: Date().timeIntervalSince1970 * 1000,
            serverCapabilities: decoded.capabilities
        )
        return (info, decoded.snapshot, directCreds, decoded.snapshotError)
    }

    public func fetchSnapshot(desktop: PairedDesktopInfo) async throws -> WorkspaceSnapshot {
        try await fetchSnapshotState(desktop: desktop).snapshot
    }

    public func fetchSnapshotState(
        desktop: PairedDesktopInfo, secureReview: Bool = false
    ) async throws -> (snapshot: WorkspaceSnapshot, capabilities: [String]) {
        let scheme = secureReview ? "https" : "http"
        guard let url = URL(string: "\(scheme)://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/snapshot?caps=\(Self.syncCapabilities)"),
              url.host == desktop.activeHost, url.user == nil, url.password == nil, url.port == desktop.port else {
            throw DesktopBridgeError.invalidResponse("Invalid URL")
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await session.data(for: req, delegate: DecisionNoRedirect())
        guard let http = resp as? HTTPURLResponse else {
            throw DesktopBridgeError.invalidResponse("No HTTP status")
        }
        if http.statusCode == 401 { throw DesktopBridgeError.unauthorized }
        guard http.statusCode == 200 else {
            throw DesktopBridgeError.serverError(String.localizedStringWithFormat(String(localized: "Snapshot sync failed (HTTP %lld)"), http.statusCode))
        }
        struct Wrapper: Decodable { let ok: Bool; let snapshot: WorkspaceSnapshot; let capabilities: [String]? }
        let decoded: Wrapper
        do { decoded = try JSONDecoder().decode(Wrapper.self, from: data) }
        catch { throw DesktopBridgeError.invalidResponse("Snapshot · " + syncFailure(error)) }
        guard decoded.ok else { throw DesktopBridgeError.invalidResponse("Snapshot ok=false") }
        return (decoded.snapshot, decoded.capabilities ?? [])
    }

    public func sendMessage(
        desktop: PairedDesktopInfo,
        botId: String,
        text: String,
        clientMessageId: String,
        attachments: [MobileOutboundAttachment] = []
    ) async throws -> String? {
        let pathSegment = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        let encodedBot = botId.addingPercentEncoding(withAllowedCharacters: pathSegment) ?? botId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/bots/\(encodedBot)/send") else {
            throw DesktopBridgeError.invalidResponse("Invalid URL")
        }
        struct SendPayload: Encodable {
            let text: String
            let clientMessageId: String
            let attachments: [MobileOutboundAttachment]?
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(
            SendPayload(
                text: text,
                clientMessageId: clientMessageId,
                attachments: attachments.isEmpty ? nil : attachments
            )
        )
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DesktopBridgeError.invalidResponse("No status") }
        if http.statusCode == 401 { throw DesktopBridgeError.unauthorized }
        struct SendResponse: Decodable { let messageId: String?; let message: String? }
        let payload = try? JSONDecoder().decode(SendResponse.self, from: data)
        guard http.statusCode == 200 else {
            throw DesktopBridgeError.serverError(payload?.message ?? String.localizedStringWithFormat(String(localized: "Sending failed (HTTP %lld)"), http.statusCode))
        }
        return payload?.messageId
    }

    public func stopGeneration(desktop: PairedDesktopInfo, botId: String) async {
        let encodedBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/bots/\(encodedBot)/stop") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }

    public func startNewSession(desktop: PairedDesktopInfo, botId: String) async {
        let encodedBot = botId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? botId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/bots/\(encodedBot)/new-session") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }

    public func sendRoomMessage(
        desktop: PairedDesktopInfo,
        roomId: String,
        text: String,
        clientMessageId: String
    ) async throws -> String? {
        let pathSegment = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
        let encodedRoom = roomId.addingPercentEncoding(withAllowedCharacters: pathSegment) ?? roomId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/rooms/\(encodedRoom)/send") else {
            throw DesktopBridgeError.invalidResponse("Invalid URL")
        }
        struct SendPayload: Encodable {
            let text: String
            let clientMessageId: String
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(SendPayload(text: text, clientMessageId: clientMessageId))
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DesktopBridgeError.invalidResponse("No status") }
        if http.statusCode == 401 { throw DesktopBridgeError.unauthorized }
        struct SendResponse: Decodable { let messageId: String?; let message: String? }
        let payload = try? JSONDecoder().decode(SendResponse.self, from: data)
        guard http.statusCode == 200 else {
            throw DesktopBridgeError.serverError(payload?.message ?? String.localizedStringWithFormat(String(localized: "Sending failed (HTTP %lld)"), http.statusCode))
        }
        return payload?.messageId
    }

    public func createRoom(
        desktop: PairedDesktopInfo,
        request requestBody: CreateRoomRequest
    ) async throws -> CreateRoomApiResponse {
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/rooms") else {
            throw DesktopBridgeError.invalidResponse("Invalid URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(requestBody)
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw DesktopBridgeError.invalidResponse("No status") }
        if http.statusCode == 401 { throw DesktopBridgeError.unauthorized }
        let payload = try? JSONDecoder().decode(CreateRoomApiResponse.self, from: data)
        guard (200..<300).contains(http.statusCode),
              let payload, payload.ok,
              let roomId = payload.roomId, !roomId.isEmpty else {
            throw DesktopBridgeError.serverError(
                payload?.message ?? String.localizedStringWithFormat(String(localized: "Creating room failed (HTTP %lld)"), http.statusCode)
            )
        }
        return payload
    }

    public func stopRoom(desktop: PairedDesktopInfo, roomId: String) async {
        let encodedRoom = roomId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? roomId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/rooms/\(encodedRoom)/stop") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        _ = try? await session.data(for: req)
    }

    func submitDecision(_ card: DuoDecision, option: DuoDecision.Option, desktop: PairedDesktopInfo, input: String? = nil, scope: String? = nil) async throws {
        guard card.accepts(option),
              let url = DuoDecision.secureEndpoint("https://\(desktop.activeHost):\(desktop.port)", card),
              url.host == desktop.activeHost, url.port == desktop.port else { throw DesktopBridgeError.invalidResponse("审批已失效") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        guard let body = card.payload(option, input: input, scope: scope) else { throw DesktopBridgeError.invalidResponse("请求无效") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let isolated = URLSession(configuration: config)
        defer { isolated.invalidateAndCancel() }
        let (data, response) = try await isolated.data(for: req, delegate: DecisionNoRedirect())
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let result = try? JSONDecoder().decode(DuoDecisionResult.self, from: data), result.confirms(card.id,option.id) else {
            throw DesktopBridgeError.invalidResponse("未获桌面确认，请刷新审批列表。")
        }
    }

    public func decideApproval(
        desktop: PairedDesktopInfo,
        accountId: String,
        platformId: PlatformId,
        approvalId: String,
        decision: String
    ) async throws {
        let a = accountId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? accountId
        let p = approvalId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? approvalId
        guard let url = URL(string: "http://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/approvals/\(a)/\(p)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(desktop.deviceToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "platformId": platformId.rawValue,
            "decision": decision
        ])
        let (_, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode == 401 {
            throw DesktopBridgeError.unauthorized
        }
    }

    /// Opens an authenticated live WebSocket stream to BotArk Desktop.
    public func connectWebSocket(
        desktop: PairedDesktopInfo,
        onWarning: @escaping @Sendable (String) -> Void,
        onEvent: @escaping @Sendable (MobileWsEnvelope) -> Void,
        onDisconnect: @escaping @Sendable (Error?) -> Void
    ) {
        disconnectWebSocket()
        guard let tokenParam = desktop.deviceToken.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "ws://\(desktop.activeHost):\(desktop.port)/api/mobile/v1/ws?token=\(tokenParam)&caps=\(Self.syncCapabilities)") else {
            onDisconnect(DesktopBridgeError.invalidResponse("Bad WS URL"))
            return
        }

        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.wsTask = task
        task.resume()

        self.receiveTask = Task {
            let decoder = JSONDecoder()
            while !Task.isCancelled {
                do {
                    let msg = try await task.receive()
                    let rawData: Data?
                    switch msg {
                    case .string(let s): rawData = Data(s.utf8)
                    case .data(let d): rawData = d
                    @unknown default: rawData = nil
                    }
                    if let rawData {
                        do {
                            let env = try decoder.decode(MobileWsEnvelope.self, from: rawData)
                            if env.type != "pong" { onEvent(env) }
                        } catch { onWarning("WS · " + syncFailure(error)) }
                    }
                } catch {
                    if !Task.isCancelled {
                        let e = error as NSError
                        onDisconnect(DesktopBridgeError.serverError("WS \(e.domain) \(e.code) · close \(task.closeCode.rawValue)"))
                    }
                    break
                }
            }
        }

        self.pingTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { break }
                try? await task.send(.string("{\"type\":\"ping\"}"))
            }
        }
    }

    public func disconnectWebSocket() {
        receiveTask?.cancel()
        receiveTask = nil
        pingTask?.cancel()
        pingTask = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
    }
}

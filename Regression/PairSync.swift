import Foundation
#if os(Linux)
extension String { init(localized value: String) { self = value } }
#endif
@main enum PairSyncRegression {
    static func main() throws {
        let data = Data(#"{"ok":true,"deviceId":"fixture","deviceToken":"fixture","snapshot":{"version":1,"updatedAtMs":1,"hostName":"test","groups":[],"bots":[{"id":"other","platformId":"future"},{"id":"b","platformId":"orca","name":"B","groupId":"g","activeAccountId":"a","lastActivityAt":1}],"accounts":{"a":{"id":"a","platformId":"orca","displayName":"A","handle":"A","status":"future"}},"messages":{"b":[{"id":"invalid","text":false},{"id":"good","botId":"b","accountId":"a","role":"bot","text":"ok","createdAt":1}]},"approvals":{},"decisions":[]}}"#.utf8)
        let response = try JSONDecoder().decode(PairApiResponse.self, from: data)
        precondition(response.snapshot?.bots.map(\.id) == ["b"])
        precondition(response.snapshot?.messages["b"]?.first?.id == "good")
        precondition(response.snapshot?.accounts["a"]?.status == .offline)
        precondition(response.snapshot?.syncWarning?.contains("bots[0].platformId") == true)
        let broken = Data(#"{"ok":true,"deviceId":"fixture","deviceToken":"fixture","snapshot":{"version":false}}"#.utf8)
        let registration = try JSONDecoder().decode(PairApiResponse.self, from: broken)
        precondition(registration.deviceId == "fixture" && registration.snapshot == nil)
        precondition(registration.snapshotError?.contains("$.snapshot.version") == true)
        let decoder = JSONDecoder()
        let invalid = Data(#"{"ok":true,"deviceToken":42}"#.utf8)
        precondition((try? decoder.decode(PairApiResponse.self, from: invalid)) == nil)
        let denied = try decoder.decode(PairApiResponse.self, from: Data(#"{"ok":false,"message":"expired"}"#.utf8))
        precondition(!denied.ok && denied.message == "expired")
        let legacy = try JSONEncoder().encode(WorkspaceSnapshot.empty)
        let restored = try decoder.decode(WorkspaceSnapshot.self, from: legacy)
        precondition(restored == .empty)
        let ws = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"ok\":true", with: "\"type\":\"snapshot\"")
        let frame = try decoder.decode(MobileWsEnvelope.self, from: Data(ws.utf8))
        precondition(frame.snapshot == response.snapshot)
        let privateId = ws.replacingOccurrences(of: "\"b\":[", with: "\"PRIVATE\":[")
        let sample = privateId.replacingOccurrences(of: #"{"id":"other","platformId":"future"},"#, with: "")
        let warning = try decoder.decode(MobileWsEnvelope.self, from: Data(sample.utf8)).snapshot?.syncWarning ?? ""
        precondition(!warning.contains("PRIVATE") && warning.contains("messages[*][0]"))
        print("Pair sync OK")
    }
}

import Foundation
#if os(Linux)
extension String { init(localized value: String) { self = value } }
#endif
@main enum Duo025Tests {
    static func main() throws {
        let raw = #"{"id":"ds-bot-secret:a:r","source":"ds-bot-secret","platformId":"ds-bot","approvalId":"r","accountId":"a","title":"Demo","status":"pending","createdAt":1,"options":[{"id":"fill","label":"Fill"},{"id":"cancel","label":"Cancel"}],"secretInput":{"name":"Demo","requestId":"r","kind":"fill","botName":"Bot","delivery":"vault","allowsScope":true,"minLength":4}}"#
        func decode(_ json: String) throws -> DuoDecision { try JSONDecoder().decode(DuoDecision.self, from: Data(json.utf8)) }
        let card = try decode(raw), option = card.options[0]
        let locked = try decode(raw.replacingOccurrences(of: "\"minLength\":4", with: "\"minLength\":4,\"locked\":true"))
        let readonly = try decode(raw.replacingOccurrences(of: "\"minLength\":4", with: "\"minLength\":4,\"readOnly\":true"))
        let other = try decode(raw.replacingOccurrences(of:"secret:a:r", with:"secret:b:r"))
        precondition(card.accepts(option) && !other.accepts(option))
        precondition(!locked.accepts(option) && locked.accepts(card.options[1]) && !readonly.accepts(card.options[1]))
        let sample = UUID().uuidString
        precondition(card.payload(option, input: "xx", scope: "bot") == nil)
        precondition(card.payload(option, input: sample, scope: nil) == nil)
        let body = card.payload(option, input: sample, scope: "bot")!
        precondition(body["secretScope"] == "bot" && body["secretValue"] == sample)
        precondition(card.payload(card.options[1], input: sample, scope: nil) == nil)
        let encoded = try JSONEncoder().encode(card)
        precondition(!String(decoding: encoded, as: UTF8.self).contains(sample))
        print("DS metadata, scope, binding, lock, cancel and read-only OK")
        var queue = DuoRoomQueue()
        precondition(queue.push("A", "one") && queue.push("A", "two"))
        precondition(queue.take("B", into: "") == nil && queue.take("A", into: "draft") == nil)
        precondition(queue.take("A", into: "") == "one" && queue.take("A", into: "") == "two")
        let msg = SyncedRoomMessage(id: "1", author: "Bot", authorBotId: "b", text: "hello")
        let room = SyncedRoom(id: "r", title: "R", messages: [msg, SyncedRoomMessage(id: "2", author: "User", text: "hi")])
        precondition(room.unread(after: "1") == 0 && room.unread(after: "-") == 1)
        precondition(DuoRoomText.snippet(Data([0,1]), name: "a.txt") == nil)
        precondition(DuoRoomText.snippet(Data("中文".utf8), name: "a.txt")?.contains("中文") == true)
        print("Room draft FIFO, isolation, unread and text import OK")
    }
}

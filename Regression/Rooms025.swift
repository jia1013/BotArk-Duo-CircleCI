import Foundation
#if os(Linux)
extension String { init(localized value: String) { self = value } }
#endif
@main enum Rooms025 {
    static func main() throws {
        let account = SyncedAccount(id: "a", platformId: .hermes, displayName: "H", handle: "", status: .online)
        let bot = SyncedBot(id: "desktop", platformId: .hermes, name: "H", groupId: "g", activeAccountId: "a")
        let local = SyncedBot(id: "bot_ios_hermes_local", platformId: .hermes, name: "H", groupId: "g", activeAccountId: "a")
        var offline = account
        offline.status = .offline
        precondition(bot.canJoinDesktopRoom(account) && !local.canJoinDesktopRoom(account))
        precondition(!bot.canJoinDesktopRoom(nil) && !bot.canJoinDesktopRoom(offline))
        precondition(!SyncedRoom(id: "r", title: "R", running: true).canStartBrief)
        precondition(SyncedRoom(id: "r", title: "R").canStartBrief)
        precondition(SyncedRoomTaskCounts(done: 3, failed: 2, total: 5).summaryText == "3 完成 · 2 失败")
        precondition(SyncedRoomTaskCounts(open: 3, working: 1, total: 3).summaryText == "2 排队 · 1 进行中 · 0 完成")
        let raw = #"{"id":"ds:fixture","source":"ds-bot-secret","accountId":"a","platformId":"ds-bot","title":"Demo","createdAt":1000,"status":"pending","options":[{"id":"allow","label":"Allow"}]}"#
        let card = try JSONDecoder().decode(DuoDecision.self, from: Data(raw.utf8))
        guard !card.accepts(card.options[0]) else { print("FAIL: DS credential card should be read-only"); exit(1) }
        print("Room gate, counts, Hermes eligibility and DS read-only OK")
    }
}

import Foundation
#if os(Linux)
extension String { init(localized value: String) { self = value } }
#endif
@main enum Companion024 {
 static func main() throws {
 let raw = #"{"id":"credential:fixture","source":"internal","accountId":"fixture","platformId":"hermes","title":"Demo","createdAt":1000,"expiresAt":2000,"status":"pending","options":[{"id":"deny","label":"拒绝"}]}"#
 let decoder=JSONDecoder()
 let old=try JSONEncoder().encode(WorkspaceSnapshot.empty)
 var obj=try JSONSerialization.jsonObject(with:old) as! [String:Any]
 obj["decisions"]=[try JSONSerialization.jsonObject(with:Data(raw.utf8))]
 let snap=try decoder.decode(WorkspaceSnapshot.self,from:JSONSerialization.data(withJSONObject:obj))
 let event=try decoder.decode(MobileWsEnvelope.self,from:Data(("{\"type\":\"decisions\",\"decisions\":["+raw+"]}").utf8))
 let card=snap.decisions!.first!
 precondition(event.decisions==[card] && card.isVault && card.pending(at:1500) && !card.pending(at:2000))
 let legacy=try decoder.decode(WorkspaceSnapshot.self,from:old);precondition(legacy.decisions==nil)
 let cache=try JSONEncoder().encode(snap.withoutLocalRelayMessages)
 precondition(!String(decoding:cache,as:UTF8.self).contains("credential:fixture"))
 precondition(card.route=="/api/mobile/v1/decisions/credential%3Afixture/decide")
 let ok=try decoder.decode(DuoDecisionResult.self,from:Data(#"{"ok":true,"decisionId":"credential:fixture","optionId":"deny","status":"resolved"}"#.utf8))
 precondition(ok.confirms(card.id,"deny") && !ok.confirms(card.id,"allow_once"))
 let mapped=try decoder.decode(DuoDecision.self,from:Data(raw.replacingOccurrences(of:"\"title\":",with:"\"approvalId\":\"A\",\"title\":").utf8))
 precondition(!DuoDecision.covers([],"fixture","A"))
 precondition(!DuoDecision.covers([card],"fixture","A"))
 precondition(!DuoDecision.covers([mapped],"other","A"))
 precondition(!DuoDecision.covers([mapped],"fixture","B"))
 precondition(DuoDecision.covers([mapped],"fixture","A"))
 precondition(DuoDecision.secureEndpoint("http://example.org",card)==nil)
 precondition(DuoDecision.secureEndpoint("https://example.org",card)?.scheme=="https")
 let prefs = UserDefaults(suiteName: "PortalTest." + UUID().uuidString)!
 let local="http://192.168.1.2:5666", remote="http://100.64.0.2:5666"
 prefs.set(remote,forKey:"duo.ds.portal")
 var links=DuoLinks(prefs)
 precondition(links.last == .tail && links.address(.tail)==remote)
 precondition(links.save(local,.lan) && links.save(remote,.tail))
 precondition(!links.save(remote,.lan) && !links.save(local,.tail) && !links.save(remote,.https))
 precondition(links.save("https://nas.example.org",.https))
 links=DuoLinks(prefs)
 precondition(links.last == .https && links.address(.lan)==local && links.address(.tail)==remote)
 links.forget(.lan);precondition(links.address(.lan).isEmpty && links.address(.tail)==remote)
 print("Portal migration, route isolation, saved selection and forget OK")
 let room=SyncedRoom(id:"R",title:"R")
 var row=try JSONSerialization.jsonObject(with:JSONEncoder().encode(room)) as! [String:Any]
 row["memory"]=["coveredCount":10,"foldedCount":4,"digest":["summary"],"decisions":["A"],"artifacts":["ref"],"archivedDecisions":["old"],"notes":"memo","updatedAtMs":3] as [String:Any]
 row["promptBudget"]=["preset":"custom","maxChars":1234] as [String:Any]
 let current=try decoder.decode(SyncedRoom.self,from:JSONSerialization.data(withJSONObject:row))
 precondition(current.memory?.archivedDecisions==["old"] && current.promptBudget?.maxChars==1234 && room.memory==nil)
 precondition(DuoPortal.origin("https://nas.example.org/") != nil)
 precondition(DuoPortal.origin("http://192.168.1.2:5666") != nil)
 for bad in ["http://outside.example.org","https://user@example.org","https://example.org/?x=1","javascript:alert(1)","https://example.org/token","https://example.org/#a"] {precondition(DuoPortal.origin(bad)==nil)}
 print("Room memory, budget and DS entry OK")
 print("Decision wire, legacy, expiry, cache and response binding OK")
 }
}

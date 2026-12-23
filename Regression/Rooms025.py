from pathlib import Path
src = Path('BotArk/Sources')
rooms = (src/'Views/RoomsView.swift').read_text()
chat = (src/'Views/ChatView.swift').read_text()
store = (src/'Services/BotArkStore.swift').read_text()
eligible = store.split('var eligibleRoomBots:')[1].split('public static func validateRoomCreation')[0]
assert 'directCredential(for: bot)' not in eligible, 'Desktop Hermes with fallback incorrectly excluded'
assert 'bot.canJoinDesktopRoom' in eligible and 'snapshot.accounts[bot.activeAccountId]' in eligible

assert 'room.canStartBrief' in rooms and 'canStartBrief' in store, 'Sending a new brief can interrupt the previous run'
assert 'counts.summaryText' in rooms
assert 'store.lastError' not in rooms.split('struct RoomChatView:')[1].split('private func goalStrip')[0]

for view in (chat, rooms):
    assert 'DuoDraftControl(draft: $draft)' in view, 'No app-side clear control'
assert 'draft = ""' in chat.split('struct DuoDraftControl: View {')[-1].split('\n}')[0]

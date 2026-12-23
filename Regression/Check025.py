from pathlib import Path
src = Path('BotArk/Sources')
model = (src/'Models/SyncProtocol.swift').read_text()
views = src/'Views'
bridge = (src/'Services/DesktopBridgeClient.swift').read_text()
store = (src/'Services/BotArkStore.swift').read_text()
approvals = (views/'ApprovalsView.swift').read_text()
room = (views/'RoomsView.swift').read_text()
project = Path('BotArk/BotArk.xcodeproj/project.pbxproj').read_text()
assert project.count('MARKETING_VERSION = 0.25.0;') == 2
for name in ('Localizable.strings','InfoPlist.strings'):
    assert ('ko.lproj/' + name) in project and (src.parent/'Resources/ko.lproj'/name).is_file()
assert '개인 에이전트' in model
assert 'decisions-v1,secret-input-v1' in bridge and bridge.count('Self.syncCapabilities') >= 3
assert 'SecureField(' in approvals and 'canReviewSecret' in approvals
assert 'fresh.capabilities.contains("secret-input-v1")' in store and 'secureReview: true' in store
assert 'DuoDecision.secureEndpoint(' in bridge and 'DecisionNoRedirect()' in bridge
assert 'secretValue' not in store and 'secretValue' not in room
assert 'DuoRoomTools(' in room and 'DuoRoomIcon(' in room and 'DuoUnread(' in room
assert 'DuoRoomText' in room and 'fileImporter(' in room and 'DuoRoomQueue' in store
assert 'watchingRooms' in store and 'watchingRooms' in room

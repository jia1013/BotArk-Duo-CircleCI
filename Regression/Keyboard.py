from pathlib import Path
base=Path('BotArk/Sources/Views')
chat=(base/'ChatView.swift').read_text()
rooms=(base/'RoomsView.swift').read_text()
for code in [chat,rooms]:
    assert 'DuoTimelineEnd()' in code, 'Missing stable end during keyboard resize or empty live reply'
    assert '.background(DuoTailGeometry())' in code, 'Measure the entire padded timeline, not a lazy end row'
    assert 'DuoScrollTracking(follow: $followsLatest, proxy: proxy)' in code
    assert 'private func scrollToBottom(' not in code
assert 'keyboardDidShowNotification' in chat and 'onScrollGeometryChange' in chat
assert 'DuoTailPolicy' in chat and 'proxy.scrollTo(DuoEndID.tail' in chat
assert 'frame(in: .named(DuoEndID.viewport))' in chat and '.coordinateSpace(name: DuoEndID.viewport)' in chat
assert '.backgroundPreferenceValue(DuoTailUpdate.self)' in chat
assert 'frame.maxY - viewport.size.height' in chat and '.task(id: pendingGap)' in chat
assert 'for delay in [0, 90]' in chat and '!Task.isCancelled, visible, follow, policy.allowed, !dragging' in chat
for page in (chat,rooms):
    assert 'DuoComposerTextView(' in page and 'text: $draft,' in page, 'Composer must use native multiline UITextView'
    assert 'DuoDraftControl(draft: $draft)' in page
assert 'func textViewDidChange(' in chat and 'func sizeThatFits(' in chat
assert 'override func deleteBackward' not in chat
composer=chat.split('struct DuoComposerTextView: UIViewRepresentable {',1)[1].split('\n}',1)[0]
update=composer[composer.index('func updateUIView('):composer.index('func sizeThatFits(')]
coordinator=composer[composer.index('final class Coordinator:'):]
import subprocess,tempfile
with tempfile.TemporaryDirectory() as tmp:
    source=Path(tmp)/'Policy.swift'
    policy=chat.split('// BEGIN DuoTailPolicy')[1].split('// END DuoTailPolicy')[0]
    source.write_text('import Foundation\n'+policy+'\nextension ComposerFixture {\n'+update+coordinator+'\n}')
    subprocess.run(['swiftc',str(source),'Regression/Keyboard.swift','-o',tmp+'/kbd'],check=True)
    subprocess.run([tmp+'/kbd'],check=True)

from pathlib import Path
import plistlib,unittest
V=Path('BotArk/Sources/Views')
root=(V/'RootTabView.swift').read_text()
class DuoChecks(unittest.TestCase):
    def test_native_navigation(self):
        self.assertTrue(root.count('NavigationSplitView(')==2 and 'TabView(selection:' in root)
        self.assertNotIn('UIScreen.main',root)
        self.assertFalse(plistlib.loads(Path('BotArk/Resources/Info.plist').read_bytes()).get('UIRequiresFullScreen',False))
    def test_draft_isolation(self):
        for section,file in [('chat','ChatView'),('room','RoomsView')]:
            self.assertTrue('@Binding var draft: String' in (V/(file+'.swift')).read_text())
            name = section + 'Drafts'
            self.assertFalse('$' + name + '[id, default:' in root, name)
            self.assertTrue(f'get: {{ {name}[id] ?? "" }}' in root, name)
            self.assertTrue(f'set: {{ {name}[id] = $0 }}' in root, name)

    def test_build(self):
        self.assertTrue(Path('.circleci/config.yml').is_file())
        script=Path('build.sh').read_text()
        for flag in ['CODE_SIGNING_ALLOWED=NO','generic/platform=iOS','-sdk iphoneos','Payload','verify.py']:
            self.assertIn(flag,script)

    def test_invalid_package(self):
        import tempfile,zipfile,subprocess,sys
        with tempfile.NamedTemporaryFile() as f:
            with zipfile.ZipFile(f.name,'w') as z: z.writestr('empty','')
            result=subprocess.run([sys.executable,'verify.py',f.name,'com.example'],capture_output=True)
            self.assertIn(b'Invalid IPA',result.stderr)

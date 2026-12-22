from pathlib import Path
import plistlib,unittest
V=Path('BotArk/Sources/Views')
root=(V/'RootTabView.swift').read_text()
class DuoChecks(unittest.TestCase):
    def test_024_wiring(self):
        view=lambda n:(V/(n+'.swift')).read_text()
        self.assertIn('DuoDecisionCard(store:',view('ApprovalsView'))
        self.assertIn('DuoPortalButton',view('ChatView'))
        self.assertIn('ShareLink(item: item.url',view('ChatView'))
        self.assertIn('room.promptBudget',view('RoomsView'))
        self.assertIn('room.memory',view('RoomsView'))
        self.assertIn('duo.notify.room',view('SyncSettingsView'))
        self.assertIn('decisions-v1',(V.parent/'Services/DesktopBridgeClient.swift').read_text())
    def test_tab_icons_distinct(self):
        self.assertIn('case .sync: return "arrow.triangle.2.circlepath"', root)
        self.assertIn('case .workbench: return "square.grid.2x2.fill"', root)

    def test_workbench(self):
        work=(V/'DuoWorkbench.swift').read_text()
        project=Path('BotArk/BotArk.xcodeproj/project.pbxproj').read_text()
        self.assertEqual(project.count('DuoWorkbench.swift in Sources'),2)
        for x in ['DuoLibrary','DuoHermesPanel','DuoPreferences','DuoPhrases','DuoFilePreview','DuoSaved']:
            self.assertIn(x,work)
        self.assertIn('DuoWorkbench(',root)
    def test_safe_restore(self):
        work=(V/'DuoWorkbench.swift').read_text().split('struct DuoPreferences:')[1]
        for x in ['apiKey','deviceToken','duo.touch','directHermesCredentials','dictionaryRepresentation']:
            self.assertNotIn(x,work)
        self.assertIn('validate()',work)
        self.assertIn('fileImporter',work)
    def test_favorite_reachable_from_messages(self):
        chat=(V/'ChatView.swift').read_text()
        rooms=(V/'RoomsView.swift').read_text()
        work=(V/'DuoWorkbench.swift').read_text()
        self.assertIn('收藏回答', chat)
        self.assertIn('收藏回答', rooms)
        self.assertIn('DuoFavoritesStore.save', chat)
        self.assertIn('DuoFavoritesStore.save', rooms)
        self.assertIn('DuoFavoritesStore', work)
        self.assertIn('duo.saved.v1', work)

    def test_compare_no_auto_send(self):
        code=root.split('private func mirrorDraft(')[1].split('private func handlePickPlatform')[0]
        self.assertIn('chatDrafts',code)
        self.assertNotIn('sendMessage',code)
        for file in ['ChatView','RoomsView']:
            self.assertIn('DuoReadingMenu(draft: $draft)',(V/(file+'.swift')).read_text())

    def test_phone_order(self):
        x=(V/'BotListView.swift').read_text()
        for key in ['duo.profile.layout', '.onMove', 'isPinned($0)', '跟随电脑']:
            self.assertIn(key,x)
    def test_review_before_forward(self):
        self.assertIn('duoForward', (V/'ChatView.swift').read_text())
        part=root.split('private func stageForward')[1].split('private func handlePickPlatform')[0]
        self.assertIn('!$0.isStandaloneWeb',part)
        for kind in ['chatDrafts','roomDrafts']: self.assertIn(kind+'[id] = append',part)
        self.assertNotIn('sendMessage',part)


    def test_pair_recovery(self):
        bridge=(V.parent/'Services/DesktopBridgeClient.swift').read_text()
        store=(V.parent/'Services/BotArkStore.swift').read_text().split('public func pair(')[1].split('public func reconnectDesktop')[0]
        self.assertNotIn('decoded.snapshot ?? .empty', bridge)
        self.assertLess(store.index('savePairedDesktop(info)'), store.index('guard let initialSnapshot'))
        self.assertIn('scheduleReconnect()', store)
        self.assertIn('syncFailure(error)', bridge)
    def test_route_wiring(self):
        store=(V.parent/'Services/BotArkStore.swift').read_text()
        for key in ['NWPathMonitor()', 'pathUpdateHandler', 'probeMillis', 'socketEpoch == epoch']:
            self.assertIn(key,store)
        self.assertNotIn('if reconnectAttempt < 4',store)
        self.assertIn('DisclosureGroup', (V/'SyncSettingsView.swift').read_text())
    def test_room_sync_wiring(self):
        bridge=(V.parent/'Services/DesktopBridgeClient.swift').read_text()
        for endpoint in ['pair?caps=', 'snapshot?caps=', '&caps=', 'api/mobile/v1/rooms','orca-platform-v1,room-create-v1']:
            self.assertIn(endpoint,bridge)
        self.assertIn('CreateRoomSheet(store:',(V/'RoomsView.swift').read_text())
        self.assertTrue((V.parent.parent/'Resources/Assets.xcassets/PlatformOrca.imageset/PlatformOrca.svg').is_file())
    def test_duo_ats(self):
        ats=plistlib.loads(Path('BotArk/Resources/Info.plist').read_bytes())['NSAppTransportSecurity']
        self.assertTrue(ats['NSExceptionDomains']['100.85.162.47']['NSExceptionAllowsInsecureHTTPLoads'])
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
    def test_profile(self):
        view=lambda n:(V/(n+".swift")).read_text()
        self.assertTrue(all('DuoProfileButton(bot: bot' in view(n) for n in ['ChatView','StandaloneBotWebView']) and 'bot.activeAccountId' in view('PlatformBadgeView') and 'PhotosPicker(' in view('PlatformBadgeView') and 'DuoName(bot:' in view('BotListView'))
    def test_touch_gate(self):
        view=lambda n:(V/(n+".swift")).read_text()
        self.assertTrue('LAContext()' in view('BotArkApp') and '.touchID' in view('BotArkApp') and 'DuoLockToggle()' in view('SyncSettingsView') and 'next == .background' in view('BotArkApp'))
    def test_side_by_side(self):
        view=lambda n:(V/(n+".swift")).read_text()
        self.assertTrue('secondID' in root and 'secondID != activeChatBotId' in root and 'onCompare' in view('BotListView') and 'sizeClass == .regular' in root)
    def test_draft_lifetime(self):
        view=lambda n:(V/(n+".swift")).read_text()
        self.assertTrue('@Binding var chatDrafts' in root and '@Binding var roomDrafts' in root and 'chatDrafts: $chatDrafts' in view('BotArkApp') and 'roomDrafts: $roomDrafts' in view('BotArkApp'))
    def test_local_hermes_route(self):
        store=(V.parent/'Services/BotArkStore.swift').read_text()
        self.assertIn('bot_ios_hermes_',store)
        self.assertGreaterEqual(store.count('!bot.isPhoneHermes'),3)
        self.assertIn('!bot.isPhoneHermes',(V/'ChatView.swift').read_text())
    def test_scoped_removal(self):
        store=(V.parent/'Services/BotArkStore.swift').read_text()
        part=store.split('func removePhoneHermes(')[-1].split('func removeStandaloneBot')[0]
        self.assertIn('isPhoneHermes',part)
        self.assertIn('replaceDirectCredentials',part)
        self.assertNotIn('unpairDesktop()',part)
        self.assertIn('SecItemUpdate',(V.parent/'Services/KeychainStore.swift').read_text())
        self.assertIn('removePhoneHermes(', (V/'SyncSettingsView.swift').read_text())
    def test_bridge_profile(self):
        profile=(V/'PlatformBadgeView.swift').read_text()
        self.assertNotIn('usesBridgeAvatar', profile)
        self.assertLess(profile.index('if !custom.isEmpty'), profile.index('let rawAvatar = bot.avatar'))
        self.assertIn('PhotosPicker(selection:',profile)
        self.assertIn('DuoProfileEditor(', (V/'BotListView.swift').read_text())
        self.assertIn('BotAvatarView(bot:', (V/'RoomsView.swift').read_text())
        app=(V/'BotArkApp.swift').read_text()
        self.assertTrue('if !enabled || unlocked' in app and 'if !UserDefaults.standard.bool' not in app)

    def test_glass(self):
        view=lambda n:(V/(n+".swift")).read_text()
        self.assertTrue('.glassEffect(' in view('PlatformBadgeView') and '#available(iOS 26.0' in view('PlatformBadgeView'))
    def test_system_navigation(self):
        self.assertNotIn('navigationBarBackButtonHidden',root)
        self.assertTrue('placement: .cancellationAction' in root and 'columnVisibility:' in root)
        for name in ['ChatView','RoomsView','StandaloneBotWebView']:
            self.assertFalse('chevron.left' in (V/(name+'.swift')).read_text())
    def test_reading(self):
        chat=(V/'ChatView.swift').read_text()
        self.assertTrue(all(x in chat for x in ['onScrollGeometryChange','ShareLink','UITextView','glassEffect','duo.textSize']))
    def test_retry(self):
        store=(V.parent/'Services/BotArkStore.swift').read_text()
        self.assertTrue('reconnectInFlight' in store and 'scheduleReconnect()' in store.split('public func reconnectDesktop()')[1].split('public func unpairDesktop')[0])
    def test_immersive_muse(self):
        page=(V/'StandaloneBotWebView.swift').read_text()
        self.assertTrue('immersive: sizeClass == .regular && columns == .detailOnly' in root)
        self.assertTrue('if !hideDuplicateHeader { chromeHeader }' in page)
        self.assertTrue('bot?.platformId == .metaMuse' in page and 'host == "muse.ai"' in page)
        self.assertTrue(page.index('.toolbar {') < page.index('private var chromeHeader'))
    def test_immersive_sidebar(self):
        sidebar, detail = root.split('private var chats: some View')[1].split('private var rooms: some View')[0].split('} detail: {')
        self.assertIn('.toolbar(removing: hideListBar ? .sidebarToggle : nil)', sidebar)
        self.assertIn('.toolbar(hideListBar ? .hidden : .automatic, for: .navigationBar)', sidebar)
        self.assertNotIn('.hidden, for: .navigationBar', detail)
        self.assertIn('显示列表', detail)
        self.assertIn('columns == .detailOnly ? .all : .detailOnly', detail)
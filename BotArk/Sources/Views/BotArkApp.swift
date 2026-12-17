import SwiftUI
import LocalAuthentication

@main
struct BotArkApp: App {
    @State private var store = BotArkStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            DuoGate(store: store)
                #if DEBUG
                .task {
                    if let testUri = ProcessInfo.processInfo.environment["BOTARK_TEST_PAIR_URI"],
                       !testUri.isEmpty {
                        await store.pair(withUri: testUri)
                    }
                }
                #endif
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active, store.pairedDesktop != nil, !store.connectionState.isBridgeConnected {
                        Task {
                            await store.reconnectDesktop()
                        }
                    }
                }
        }
    }
}

@MainActor private func duoAuthenticate(_ reason: String, enrolling: Bool) async -> Bool {
    let auth = LAContext()
    if enrolling {
        guard auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
              auth.biometryType == .touchID else { return false }
    }
    guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
    do { return try await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) }
    catch { return false }
}

struct DuoLockToggle: View {
    @AppStorage("duo.touch") private var enabled = false
    @State private var busy = false
    @State private var failed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { enabled }, set: { value in
                busy = true
                Task { @MainActor in
                    let ok = await duoAuthenticate("更改 BotArk 应用锁", enrolling: value)
                    if ok { enabled = value }
                    failed = !ok
                    busy = false
                }
            })) { Label("Touch ID 应用锁", systemImage: "touchid") }.disabled(busy)
            Text("启动或退到后台后需指纹或设备密码。后台会关闭临时页面，文字草稿保留在内存，待发送附件会清空。锁定时请先解锁再配对。")
                .font(.footnote).foregroundStyle(.secondary)
            if failed { Text("未更改。请确认指纹已录入并完成系统验证。").font(.footnote) }
        }.padding().background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 18))
    }
}

private struct DuoGate: View {
    let store: BotArkStore
    @AppStorage("duo.touch") private var enabled = false
    @Environment(\.scenePhase) private var phase
    @State private var unlocked = false
    @State private var busy = false
    @State private var generation = UUID()
    @State private var chatDrafts: [String: String] = [:]
    @State private var roomDrafts: [String: String] = [:]
    var body: some View {
        ZStack {
            if !enabled || unlocked {
                RootTabView(store: store, chatDrafts: $chatDrafts, roomDrafts: $roomDrafts)
                .onOpenURL { url in
                    if url.scheme?.lowercased() == "botark" {
                        Task {
                            await store.pair(withUri: url.absoluteString)
                        }
                    }
                }
            } else {
                VStack(spacing: 18) {
                    Image("BotArkLogo").resizable().scaledToFit().frame(width: 68, height: 68)
                    Text("BotArk 已锁定").font(.title2.bold())
                    Button {
                        let ticket = generation
                        busy = true
                        Task { @MainActor in
                            let ok = await duoAuthenticate("解锁 BotArk", enrolling: false)
                            guard generation == ticket else { return }
                            busy = false
                            if ok && phase != .background { unlocked = true }
                        }
                    } label: { Label("解锁", systemImage: "touchid") }
                    .buttonStyle(.borderedProminent).disabled(busy)
                }
            }
            if enabled && phase != .active { Color(uiColor: .systemBackground).ignoresSafeArea() }
        }
        .onChange(of: enabled) { _, value in unlocked = value && phase != .background }
        .onChange(of: phase) { _, next in
            if next == .background {
                generation = UUID()
                unlocked = false
                busy = false
            }
        }
    }
}

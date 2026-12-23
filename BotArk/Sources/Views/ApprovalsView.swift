import SwiftUI
import UIKit

struct ApprovalsView: View {
    @Bindable var store: BotArkStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(String(localized: "Approvals"))
                    .font(ArkFont.bold(19))
                    .tracking(-0.4)
                if store.approvalCount > 0 {
                    Text("\(store.approvalCount)")
                        .font(ArkFont.mono(11))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(ArkTheme.amber, in: Capsule())
                }
                Spacer()
                Button { Task { await store.refreshInbox() } } label: { Image(systemName: "arrow.clockwise").frame(width:44,height:44) }.accessibilityLabel("刷新审批")

            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 12)

            if let note = store.decisionNotice { Text(note).font(.footnote).padding(.horizontal) }
            if store.supportsInbox && !store.secureReviewReady {
                Button("检查桌面 HTTPS 审批支持") { Task { await store.checkSecureReview() } }.font(.footnote).padding(.bottom, 8)
            }
            if store.approvalCount == 0 {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(.tertiary)
                    Text(String(localized: "No Pending Approvals"))
                        .font(ArkFont.medium(14))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 16)
            } else {
                ScrollView {
                    LazyVStack(spacing: 11) {
                        ForEach(store.inbox) { card in
                            DuoDecisionCard(store: store, card: card)
                        }
                        ForEach(store.pendingApprovals) { item in
                            approvalCard(item)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
        .background(ArkTheme.canvas.ignoresSafeArea())
    }

    private func approvalCard(_ item: PendingApprovalItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                PlatformIconView(platform: item.platformId, size: 17)
                Text(item.botName)
                    .font(ArkFont.semibold(13))
                PlatformBadgePill(platform: item.platformId)
                Spacer()
                if let host = item.approval.host, !host.isEmpty {
                    Text(host)
                        .font(ArkFont.mono(10.5))
                        .foregroundStyle(.tertiary)
                }
            }

            Text(item.approval.title)
                .font(ArkFont.semibold(14))

            if let detail = item.approval.detail, !detail.isEmpty {
                Text(detail)
                    .font(ArkFont.mono(11))
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ArkTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            HStack(spacing: 7) {
                pillButton(String(localized: "Allow"), fill: ArkTheme.ink, fg: ArkTheme.onInk) { decide(item, decision: "allow_once") }
                pillButton(String(localized: "This Session"), fill: ArkTheme.subtleFill, fg: .primary) { decide(item, decision: "allow_session") }
                pillButton(String(localized: "Always"), fill: ArkTheme.subtleFill, fg: .primary) { decide(item, decision: "allow_always") }
                Spacer()
                pillButton(String(localized: "Deny"), fill: ArkTheme.rose.opacity(0.10), fg: ArkTheme.rose) { decide(item, decision: "deny") }
            }
        }
        .padding(14)
        .background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
        )
        .shadow(color: ArkTheme.cardShadow, radius: 10, y: 4)
    }

    private func pillButton(_ label: String, fill: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(ArkFont.semibold(11.5))
                .foregroundStyle(fg)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(fill, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func decide(_ item: PendingApprovalItem, decision: String) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { await store.decideApproval(item: item, decision: decision) }
    }
}
struct DuoDecisionCard: View {
    @Bindable var store: BotArkStore
    let card: DuoDecision
    @State private var choice: DuoDecision.Option?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            VStack(alignment: .leading, spacing: 10) {
                Label(card.isVault ? "密码保险库 · 授权" : (card.source == "internal" ? "桌面操作审批" : card.platformId), systemImage: card.isVault ? "lock.shield" : "checkmark.shield")
                    .font(.caption.bold()).foregroundStyle(.secondary)
                if let host = store.pairedDesktop?.hostName { Text(host).font(.caption) }
                Text(verbatim: card.title).font(.headline)
                if let detail = card.detail { Text(verbatim: detail).font(.callout) }
                if let deadline = card.expiresAt {
                    Text(Date(timeIntervalSince1970: deadline / 1000),style:.relative).font(.caption)
                }
                if card.isDSSecret {
                    if !card.pending(at: clock.date.timeIntervalSince1970 * 1000) {
                        Text("已过期")
                    } else if let meta = card.secretInput, store.canReviewSecret(card) {
                        DuoSecretForm(store: store, card: card, meta: meta)
                    } else {
                        Text("安全请求只读。可在电脑或 DS Bot 原页面处理，勿发到聊天。")
                            .font(.caption).foregroundStyle(.secondary)
                        if store.desktopCapabilities.contains("secret-input-v1") {
                            Button("验证此请求 · HTTPS") { Task { await store.checkSecureReview() } }
                        }
                        DuoPortalButton()
                    }
                } else if !store.secureReviewReady {
                    Text("只读 · 请在电脑端处理").font(.caption).foregroundStyle(.secondary)
                } else if card.pending(at: clock.date.timeIntervalSince1970 * 1000) {
                    ForEach(card.options) { option in
                        if option.opensUrl != nil { Text("请在电脑上处理：" + option.label).font(.caption) }
                        else {
                            Button { choice = option } label: {
                                Text(verbatim: option.label).frame(maxWidth:.infinity,minHeight:36)
                            }.buttonStyle(.bordered).tint(option.style == "danger" ? Color.red : Color.accentColor)
                            .disabled(store.decidingID != nil || !card.accepts(option))
                        }
                    }
                } else { Text("已过期").foregroundStyle(.secondary) }
            }.padding().background(.thinMaterial,in: RoundedRectangle(cornerRadius:18))
        }.privacySensitive()
        .alert("确认本次审批",isPresented: Binding(get:{choice != nil},set:{if !$0 {choice=nil}}),presenting:choice) { selected in
            Button("取消",role:.cancel) {}
            Button(selected.label) { Task { await store.submitChoice(card,selected) } }
        } message: { selected in Text(verbatim: card.title + "\n" + (card.detail ?? "") + "\n" + selected.label) }
    }
}

private struct DuoSecretForm: View {
    @Bindable var store: BotArkStore
    let card: DuoDecision
    let meta: SyncedDecisionSecretInput
    @Environment(\.scenePhase) private var scene
    @State private var value = ""
    @State private var scope = "bot"
    @State private var replacing = false
    private func send(_ opt: DuoDecision.Option, fill: Bool) {
        let input = fill ? value : nil
        let selection = fill && meta.allowsScope ? scope : nil
        value = ""
        Task { await store.submitChoice(card, opt, input: input, scope: selection) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: meta.botName + " · " + meta.name + " · " + meta.delivery)
            if meta.readOnly == true { Text("只读，请在电脑处理") }
            else if meta.locked == true { Text("请在电脑解锁保险库") }
            else if meta.kind == "fill" || replacing {
                if let opt = card.options.first(where: { $0.id == (replacing ? "replace" : "fill") }), card.accepts(opt) {
                    SecureField("仅提交给已验证的桌面端", text: $value)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    if meta.allowsScope {
                        Picker("使用范围", selection: $scope) { Text("仅此 Bot").tag("bot"); Text("全部 Bot").tag("all") }
                    }
                    Button(opt.label) { send(opt, fill: true) }
                        .disabled(card.payload(opt, input: value, scope: meta.allowsScope ? scope : nil) == nil)
                }
                if replacing { Button("返回授权") { value = ""; replacing = false } }
            } else if meta.kind == "allow" {
                if let opt = card.options.first(where: { $0.id == "allow" }), card.accepts(opt) {
                    Button("允许使用已有值") { send(opt, fill: false) }
                }
                if card.options.contains(where: { $0.id == "replace" && card.accepts($0) }) {
                    Button("替换已有值") { replacing = true }
                }
            }
            if let opt = card.options.first(where: { $0.id == "cancel" }), card.accepts(opt) {
                Button("取消此请求", role: .destructive) { send(opt, fill: false) }
            }
        }
        .disabled(store.decidingID != nil).privacySensitive()
        .onDisappear { value = "" }
        .onChange(of: scene) { _, phase in if phase != .active { value = "" } }
        .onChange(of: card) { _, _ in value = ""; scope = "bot"; replacing = false }
    }
}

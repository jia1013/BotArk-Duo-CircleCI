import AVKit
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private let maxVideoAttachmentBytes = 8 * 1024 * 1024

private struct PreviewableImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct PreviewableVideoItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct ChatView: View {
    @Bindable var store: BotArkStore
    let botId: String
    let onBack: () -> Void

    @Binding var draft: String
    @State private var followsLatest = true
    @State private var selectedPickerItems: [PhotosPickerItem] = []
    @State private var pendingAttachments: [MobileOutboundAttachment] = []
    @State private var attachError: String?
    @State private var previewImageItem: PreviewableImageItem?
    @State private var previewVideoItem: PreviewableVideoItem?

    private var bot: SyncedBot? {
        store.snapshot.bots.first { $0.id == botId }
    }

    private var messages: [SyncedMessage] {
        store.snapshot.messages[botId] ?? []
    }

    private var botApprovals: [PendingApprovalItem] {
        guard let bot else { return [] }
        return store.pendingApprovals.filter { $0.accountId == bot.activeAccountId }
    }

    var body: some View {
        Group {
            if let bot {
                studioCanvas(for: bot)
            } else {
                VStack(spacing: 12) {
                    Text(String(localized: "Agent Removed"))
                        .font(ArkFont.medium(14))
                        .foregroundStyle(.secondary)
                    Button(String(localized: "Back"), action: onBack)
                        .font(ArkFont.semibold(13))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ArkTheme.canvas.ignoresSafeArea())
            }
        }
        .fullScreenCover(item: $previewImageItem) { item in
            ZStack(alignment: .topTrailing) {
                Color.black.opacity(0.94).ignoresSafeArea()
                Image(uiImage: item.image)
                    .resizable()
                    .scaledToFit()
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture { previewImageItem = nil }
                Button {
                    previewImageItem = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color.white.opacity(0.18), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(20)
            }
        }
        .sheet(item: $previewVideoItem) { item in
            NavigationStack {
                VideoPlayer(player: AVPlayer(url: item.url))
                    .ignoresSafeArea()
                    .navigationTitle(String(localized: "Video Preview"))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            ShareLink(item: item.url) { Label("保存或分享视频", systemImage:"square.and.arrow.up") }
                            Button(String(localized: "Done")) { previewVideoItem = nil }
                        }
                    }
            }
        }
    }

    private func studioCanvas(for bot: SyncedBot) -> some View {
        let isTyping = store.typingByBotId[bot.id] == true
        let canSend = store.canSend(to: bot)
        let canAttach = !bot.isPhoneHermes && store.connectionState.isBridgeConnected

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                DuoProfileButton(bot: bot, status: store.status(for: bot))

                VStack(alignment: .leading, spacing: 1) {
                    DuoName(bot: bot)
                        .font(ArkFont.semibold(14.5))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        LivingPulseDot(
                            color: store.status(for: bot).dotColor,
                            size: 5.5,
                            animated: store.status(for: bot).isLive
                        )
                        Text(shortTransportLabel(for: bot))
                            .font(ArkFont.medium(10.5))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 3)
            .background(ArkTheme.canvas)

            if let card = store.inbox.first(where: { $0.botId == bot.id && $0.accountId == bot.activeAccountId }) {
                DisclosureGroup("待审批 · " + card.title) {
                    ScrollView { DuoDecisionCard(store: store, card: card) }.frame(maxHeight: 210)
                }.padding(.horizontal)
            }
            // Floating editorial approval card(s)
            if !botApprovals.isEmpty {
                VStack(spacing: 6) {
                    ForEach(botApprovals) { item in
                        InlineApprovalCard(item: item) { decision in
                            Task { await store.decideApproval(item: item, decision: decision) }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 6)
            }

            // Messages canvas
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if messages.isEmpty {
                            VStack(spacing: 8) {
                                BotAvatarView(bot: bot, status: store.status(for: bot), size: 52)
                                DuoName(bot: bot)
                                    .font(ArkFont.semibold(15))
                                PlatformBadgePill(platform: bot.platformId)
                            }
                            .padding(.top, 72)
                        } else {
                            ForEach(messages) { message in
                                MessageBubbleRow(
                                    message: message,
                                    botName: bot.name,
                                    platform: bot.platformId,
                                    onOpenImage: { img in
                                        previewImageItem = PreviewableImageItem(image: img)
                                    },
                                    onOpenVideo: { part in
                                        if let url = materializeTempVideo(part) {
                                            previewVideoItem = PreviewableVideoItem(url: url)
                                        } else {
                                            attachError = String(localized: "The video is still syncing. Try again in a moment.")
                                        }
                                    }
                                )
                                .id(message.id)
                            }
                        }

                        if isTyping {
                            HStack {
                                TypingIndicatorBubble()
                                Spacer(minLength: 60)
                            }
                            .id("typing-indicator")
                        }
                        DuoTimelineEnd()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(DuoTailGeometry())
                }
                .scrollDismissesKeyboard(.interactively)
                .modifier(DuoScrollTracking(follow: $followsLatest, proxy: proxy))
            }

            if let attachError, !attachError.isEmpty {
                HStack {
                    Text(attachError)
                        .font(ArkFont.medium(11.5))
                        .foregroundStyle(ArkTheme.rose)
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 2)
            }

            if !pendingAttachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(pendingAttachments.enumerated()), id: \.offset) { idx, att in
                            PendingAttachmentChipView(attachment: att) {
                                pendingAttachments.remove(at: idx)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                }
            }

            // Floating tactile pill composer
            HStack(alignment: .bottom, spacing: 6) {
                if canAttach {
                    PhotosPicker(
                        selection: $selectedPickerItems,
                        maxSelectionCount: 4,
                        matching: .any(of: [.images, .videos])
                    ) {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 32, height: 32)
                            .background(ArkTheme.subtleFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 5)
                    .padding(.vertical, 4)
                    .accessibilityLabel(String(localized: "Add Photo or Video"))
                    .onChange(of: selectedPickerItems) { _, items in
                        guard !items.isEmpty else { return }
                        attachError = nil
                        Task {
                            await loadPickedItems(items)
                            selectedPickerItems = []
                        }
                    }
                } else {
                    Button {
                        attachError = String(localized: "Connect to the desktop app before sending photos or videos.")
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, height: 32)
                            .background(ArkTheme.subtleFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .padding(.leading, 5)
                    .padding(.vertical, 4)
                }

                let prompt = canSend ? String.localizedStringWithFormat(String(localized: "Message %@…"), bot.name) : String(localized: "Offline · Read Only")
                DuoComposerTextView(placeholder: prompt, text: $draft, editable: canSend)
                    .frame(minWidth: 44, maxWidth: .infinity)
                    .overlay(alignment: .topLeading) {
                        if draft.isEmpty {
                            Text(prompt).font(ArkFont.regular(14)).foregroundStyle(.tertiary)
                                .lineLimit(1).padding(.top, 2).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                .padding(.horizontal, 4)
                .padding(.vertical, 9)

                DuoDraftControl(draft: $draft)

                if isTyping {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        store.stopGeneration(for: bot)
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(ArkTheme.rose, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(4)
                } else {
                    let trimmedDraft = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    let ready = canSend && (!trimmedDraft.isEmpty || !pendingAttachments.isEmpty)
                    Button {
                        let textToSend = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                        let attachmentsToSend = pendingAttachments
                        guard !textToSend.isEmpty || !attachmentsToSend.isEmpty else { return }
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        followsLatest = true
                        draft = ""
                        pendingAttachments = []
                        attachError = nil
                        Task {
                            await store.sendMessage(to: bot, text: textToSend, attachments: attachmentsToSend)
                        }
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(ready ? ArkTheme.onInk : .secondary)
                            .frame(width: 32, height: 32)
                            .background(ready ? ArkTheme.ink : ArkTheme.subtleFill, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!ready)
                    .padding(4)
                }
            }
            .modifier(DuoComposerSurface())
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 10)
        }
        .background(ArkTheme.canvas.ignoresSafeArea())
        .toolbar {
            if bot.platformId == .dsBot {
                ToolbarItem(placement: .primaryAction) { DuoPortalButton() }
            }
            if bot.platformId.supportsQuickNewSession {
                ToolbarItem(placement: .primaryAction) {
                    Button { store.startNewSession(for: bot) } label: {
                        Label(String(localized: "New Chat"), systemImage: "square.and.pencil")
                    }.disabled(!canSend)
                }
            }
            ToolbarItem(placement: .primaryAction) { DuoReadingMenu(draft: $draft) }
        }
    }

    private func loadPickedItems(_ items: [PhotosPickerItem]) async {
        var loaded: [MobileOutboundAttachment] = []
        var errMsg: String?
        for item in items {
            let contentTypes = item.supportedContentTypes
            let isMovie = contentTypes.contains { $0.conforms(to: .movie) || $0.conforms(to: .video) }
            do {
                guard let rawData = try await item.loadTransferable(type: Data.self) else { continue }
                if isMovie {
                    if rawData.count > maxVideoAttachmentBytes {
                        errMsg = String(localized: "Trim the video to under 8 MB and try again.")
                        continue
                    }
                    let preferredExt = contentTypes.first?.preferredFilenameExtension ?? "mp4"
                    let mime = preferredExt.lowercased() == "mov" ? "video/quicktime" : "video/mp4"
                    let b64 = rawData.base64EncodedString()
                    loaded.append(
                        MobileOutboundAttachment(
                            name: "video_\(Int(Date().timeIntervalSince1970)).\(preferredExt)",
                            mimeType: mime,
                            dataUrl: "data:\(mime);base64,\(b64)",
                            size: rawData.count
                        )
                    )
                } else {
                    guard let uiImage = UIImage(data: rawData) else {
                        errMsg = String(localized: "Unsupported Image Format")
                        continue
                    }
                    let downscaled = downscaleImage(uiImage, maxDimension: 1600)
                    guard let jpegData = downscaled.jpegData(compressionQuality: 0.86) else { continue }
                    let b64 = jpegData.base64EncodedString()
                    loaded.append(
                        MobileOutboundAttachment(
                            name: "photo_\(Int(Date().timeIntervalSince1970))_\(loaded.count).jpg",
                            mimeType: "image/jpeg",
                            dataUrl: "data:image/jpeg;base64,\(b64)",
                            size: jpegData.count
                        )
                    )
                }
            } catch {
                errMsg = String.localizedStringWithFormat(String(localized: "Could not read media: %@"), error.localizedDescription)
            }
        }
        if !loaded.isEmpty {
            pendingAttachments = Array((pendingAttachments + loaded).prefix(4))
        }
        if let errMsg {
            attachError = errMsg
        }
    }

    private func downscaleImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let targetSize = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }

    private func materializeTempVideo(_ part: SyncedMediaPart) -> URL? {
        guard part.path.hasPrefix("data:"), let commaRange = part.path.range(of: ",") else { return nil }
        let header = String(part.path[part.path.index(part.path.startIndex, offsetBy: 5)..<commaRange.lowerBound]).lowercased()
        let ext: String
        if header.contains("quicktime") || header.contains("mov") {
            ext = "mov"
        } else if header.contains("webm") {
            ext = "webm"
        } else {
            ext = "mp4"
        }
        let b64 = String(part.path[commaRange.upperBound...])
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return nil }
        let hash = UInt(bitPattern: part.path.hashValue)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("botark_vid_\(hash).\(ext)")
        if !FileManager.default.fileExists(atPath: url.path) {
            do { try data.write(to: url, options: [.atomic, .completeFileProtection]) } catch { return nil }
        }
        return url
    }

    private func shortTransportLabel(for bot: SyncedBot) -> String {
        if bot.isPhoneHermes { return store.transportSummary(for: bot) }
        if case .connected(let host, _) = store.connectionState {
            return String.localizedStringWithFormat(String(localized: "%@ · Desktop Bridge"), host)
        }
        if store.directCredential(for: bot) != nil {
            return String(localized: "Direct Hermes Connection")
        }
        return String(localized: "Offline")
    }


}

private struct PendingAttachmentChipView: View {
    let attachment: MobileOutboundAttachment
    let onRemove: () -> Void

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if attachment.mimeType.hasPrefix("image/"),
                   let img = BotAvatarView.decodeBase64Image(attachment.dataUrl) {
                    Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                } else {
                    VStack(spacing: 3) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text(attachment.name)
                            .font(ArkFont.regular(9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ArkTheme.surface)
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
            )

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.black.opacity(0.68), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(3)
        }
    }
}

private struct MessageBubbleRow: View {
    let message: SyncedMessage
    let botName: String
    let platform: PlatformId
    let onOpenImage: (UIImage) -> Void
    let onOpenVideo: (SyncedMediaPart) -> Void

    var body: some View {
        HStack(alignment: .bottom) {
            if message.isUser { Spacer(minLength: 48) }

            VStack(alignment: message.isUser ? .trailing : .leading, spacing: 6) {
                if let tools = message.tools, !tools.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(tools) { tool in
                            ToolCallPill(tool: tool)
                        }
                    }
                }

                if let media = message.media, !media.isEmpty {
                    ForEach(Array(media.enumerated()), id: \.offset) { _, part in
                        let lowerPath = part.path.lowercased()
                        let isVideoPart = part.kind == "video"
                            || (part.mimeType?.hasPrefix("video/") == true)
                            || lowerPath.hasPrefix("data:video/")
                            || lowerPath.hasSuffix(".mp4")
                            || lowerPath.hasSuffix(".mov")
                            || lowerPath.hasSuffix(".webm")
                        if part.kind == "image" || (!isVideoPart && lowerPath.hasPrefix("data:image/")) {
                            if let img = BotAvatarView.decodeBase64Image(part.path) {
                                Button {
                                    onOpenImage(img)
                                } label: {
                                    Image(uiImage: img)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(maxWidth: 232, maxHeight: 240)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                            } else {
                                let syncing = !part.path.hasPrefix("data:")
                                MediaAttachmentPill(
                                    title: part.name ?? (part.path as NSString).lastPathComponent,
                                    subtitle: syncing ? String(localized: "Syncing image from workspace…") : String(localized: "Image Attachment"),
                                    isSyncing: syncing,
                                    isVideo: false,
                                    isImage: true,
                                    action: nil
                                )
                            }
                        } else if isVideoPart {
                            let ready = part.path.hasPrefix("data:video/")
                            MediaAttachmentPill(
                                title: part.name ?? (part.path as NSString).lastPathComponent,
                                subtitle: ready ? String(localized: "Tap to Play Video") : String(localized: "Syncing video…"),
                                isSyncing: !ready,
                                isVideo: true,
                                isImage: false,
                                action: ready ? { onOpenVideo(part) } : nil
                            )
                        } else {
                            MediaAttachmentPill(
                                title: part.name ?? (part.path as NSString).lastPathComponent,
                                subtitle: part.mimeType ?? String(localized: "File Attachment"),
                                isSyncing: false,
                                isVideo: false,
                                isImage: false,
                                action: nil
                            )
                        }
                    }
                }

                if !message.text.isEmpty {
                    let bubbleShape = UnevenRoundedRectangle(
                        topLeadingRadius: 18,
                        bottomLeadingRadius: message.isUser ? 18 : 6,
                        bottomTrailingRadius: message.isUser ? 6 : 18,
                        topTrailingRadius: 18,
                        style: .continuous
                    )
                    DuoReadableText(raw: message.text, outgoing: message.isUser) { DuoFavoritesStore.save(text: message.text, botName: botName) }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .background(message.isUser ? ArkTheme.ink : ArkTheme.surface, in: bubbleShape)
                        .overlay(
                            bubbleShape.strokeBorder(message.isUser ? .clear : ArkTheme.hairline, lineWidth: 0.8)
                        )
                        .shadow(color: ArkTheme.cardShadow, radius: message.isUser ? 10 : 8, y: 3)
                }

                if let error = message.error, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.circle.fill")
                        .font(ArkFont.medium(11))
                        .foregroundStyle(ArkTheme.rose)
                } else if message.isUser && message.delivery == "sending" {
                    Text(String(localized: "Sending"))
                        .font(ArkFont.mono(10))
                        .foregroundStyle(.tertiary)
                }
            }

            if !message.isUser { Spacer(minLength: 36) }
        }
    }

}

// A real UITextView owns the IME document, selection, and bulk deletes.
// Never infer a clear from a rapid sequence of normal backspaces.
struct DuoComposerTextView: UIViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let editable: Bool

    func makeCoordinator() -> Coordinator { Coordinator($text) }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.backgroundColor = .clear
        view.font = .systemFont(ofSize: 15)
        view.textColor = .label
        view.textContainerInset = UIEdgeInsets(top: 2, left: 0, bottom: 2, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.isScrollEnabled = true
        view.alwaysBounceVertical = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        let sync = context.coordinator
        sync.binding = $text
        if view.isEditable != editable { view.isEditable = editable }
        view.accessibilityLabel = placeholder
        // UIKit may already be composing the next syllable when SwiftUI echoes our write.
        let draft = text
        guard draft != sync.lastPublished else { return }
        sync.applying = true
        defer { sync.applying = false }
        sync.lastPublished = draft
        if view.markedTextRange != nil { view.unmarkText() }
        view.text = draft
        let caret = NSRange(location: draft.utf16.count, length: 0)
        view.selectedRange = caret
        if draft.isEmpty { view.setContentOffset(.zero, animated: false) }
        else if view.isFirstResponder { view.scrollRangeToVisible(caret) }
        view.invalidateIntrinsicContentSize()
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let w = proposal.width, w.isFinite, w > 0 else { return nil }
        let line = ceil(uiView.font?.lineHeight ?? 18)
        let height = uiView.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        return CGSize(width: w, height: min(5 * line + 4, max(line + 4, ceil(height))))
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var binding: Binding<String>
        var lastPublished = "" // A newly created UITextView starts empty.
        var applying = false
        init(_ binding: Binding<String>) { self.binding = binding }
        func textViewDidChange(_ textView: UITextView) {
            // Don't undo a send/clear waiting for its updateUIView pass.
            guard !applying, binding.wrappedValue == lastPublished else { return }
            let next = textView.text ?? ""
            if next != lastPublished {
                lastPublished = next
                binding.wrappedValue = next
            }
            textView.invalidateIntrinsicContentSize()
        }
    }
}

struct DuoDraftControl: View {
    @Binding var draft: String
    @State private var cleared: String?

    var body: some View {
        Group {
            if !draft.isEmpty {
                Button {
                    cleared = draft
                    draft = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 40, height: 40)
                }.accessibilityLabel("清空草稿文字")
            } else if let previous = cleared {
                Button {
                    guard draft.isEmpty else { return }
                    draft = previous
                    cleared = nil
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40)
                }.accessibilityLabel("撤销清空")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .onChange(of: draft) { _, value in if !value.isEmpty { cleared = nil } }
    }
}

struct DuoReadingMenu: View {
    @Binding var draft: String
    @AppStorage("duo.textSize") private var size = 16
    var body: some View {
        Menu {
            Button { draft += (draft.isEmpty ? "" : "\n") + "请先总结结论，再列出下一步。" } label: { Label("插入总结提示", systemImage: "text.badge.plus") }
            Picker("消息字号", selection: $size) {
                ForEach([14, 16, 18, 20, 24], id: \.self) { number in
                    Text("\(number) pt").tag(number)
                }
            }
        } label: { Label("消息字号", systemImage: "textformat.size") }
    }
}

struct DuoComposerSurface: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

// BEGIN DuoTailPolicy
struct DuoTailPolicy {
    static let tolerance: CGFloat = 12
    private(set) var near = true
    private(set) var manual = false
    var needsButton: Bool { !near || manual }
    mutating func jump() { manual = false }
    mutating func drag() { manual = true }
    // A changed gap cancels the pending return while a fling is still moving.
    func pendingReturn(gap: CGFloat, dragging: Bool) -> CGFloat? {
        manual && !dragging && gap <= Self.tolerance ? gap : nil
    }
    mutating func measure(gap: CGFloat, dragging: Bool) {
        near = gap <= Self.tolerance
        if dragging { manual = true }
        else if near { manual = false }
    }
    var allowed: Bool { !manual }
}
// END DuoTailPolicy

private enum DuoEndID: Hashable { case tail, viewport }
private struct DuoTailUpdate: PreferenceKey {
    static var defaultValue: CGRect? { nil }
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { value = nextValue() ?? value }
}
struct DuoTailGeometry: View {
    var body: some View {
        if #unavailable(iOS 18.0) {
            GeometryReader { geo in
                Color.clear.preference(key: DuoTailUpdate.self, value: geo.frame(in: .named(DuoEndID.viewport)))
            }
        }
    }
}
struct DuoTimelineEnd: View {
    var body: some View { Color.clear.frame(height: 1).id(DuoEndID.tail).accessibilityHidden(true) }
}

private struct DuoViewport: Equatable {
    let height: CGFloat
    let width: CGFloat
    let content: CGFloat
    let near: Bool
}

struct DuoScrollTracking: ViewModifier {
    @Binding var follow: Bool
    let proxy: ScrollViewProxy
    @State private var policy = DuoTailPolicy()
    @State private var dragging = false
    @GestureState private var legacyDrag = false
    @State private var request = 0
    @State private var visible = false

    private func scheduleTail(force: Bool = false) {
        if force {
            dragging = false
            policy.jump()
            follow = true
        }
        guard visible, follow, policy.allowed, !dragging else { return }
        request &+= 1
    }
    private func moved() {
        dragging = true
        policy.drag()
        follow = false
    }
    private func measure(_ gap: CGFloat) {
        policy.measure(gap: gap, dragging: dragging)
        if policy.near && !dragging { follow = true }
    }
    @ViewBuilder private func observed(_ content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollPhaseChange { _, phase, context in
                if phase == .interacting { moved() }
                if phase == .idle && dragging {
                    dragging = false
                    measure(context.geometry.contentSize.height - context.geometry.visibleRect.maxY)
                }
            }
            .onScrollGeometryChange(for: DuoViewport.self) { g in
                DuoViewport(height: g.containerSize.height, width: g.containerSize.width,
                            content: g.contentSize.height, near: g.contentSize.height - g.visibleRect.maxY <= DuoTailPolicy.tolerance)
            } action: { old, new in
                measure(new.near ? 0 : 13)
                if !new.near && (old.height != new.height || old.width != new.width || old.content != new.content || old.near) {
                    scheduleTail()
                }
            }
        } else {
            content
                .coordinateSpace(name: DuoEndID.viewport)
                .simultaneousGesture(DragGesture(minimumDistance: 12).updating($legacyDrag) { _, active, _ in
                    active = true
                })
                .onChange(of: legacyDrag) { _, active in
                    if active { moved() } else { dragging = false }
                }
                .backgroundPreferenceValue(DuoTailUpdate.self) { frame in
                    if let frame {
                        GeometryReader { viewport in
                            let gap = frame.maxY - viewport.size.height
                            let pendingGap = policy.pendingReturn(gap: gap, dragging: dragging)
                            Color.clear
                                .onChange(of: frame.height) { _, _ in scheduleTail() }
                                .onChange(of: gap <= DuoTailPolicy.tolerance, initial: true) { _, near in
                                    if !near || !policy.manual { measure(gap) }
                                }
                                // Finger-up isn't idle on iOS 17. Wait for a stable bottom
                                // position, without issuing a scroll during deceleration.
                                .task(id: pendingGap) {
                                    guard let pendingGap else { return }
                                    try? await Task.sleep(nanoseconds: 120_000_000)
                                    guard !Task.isCancelled, !dragging, policy.manual else { return }
                                    measure(pendingGap)
                                }
                        }
                    }
                }
        }
    }
    func body(content: Content) -> some View {
        observed(content)
            .background(GeometryReader { geo in
                Color.clear.onChange(of: geo.size) { _, _ in scheduleTail() }
            })
            .overlay(alignment: .bottomTrailing) {
                if policy.needsButton || !follow {
                    Button { scheduleTail(force: true) } label: {
                        Image(systemName: "arrow.down").frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }.accessibilityLabel("回到最新消息").padding(12)
                }
            }
            .onAppear { visible = true; scheduleTail() }
            .onDisappear { visible = false }
            .onChange(of: follow) { _, new in if new && policy.manual { scheduleTail(force: true) } }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in scheduleTail() }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in scheduleTail() }
            .task(id: request) {
                guard request != 0 else { return }
                await Task.yield()
                for delay in [0, 90] {
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000) }
                    guard !Task.isCancelled, visible, follow, policy.allowed, !dragging else { return }
                    proxy.scrollTo(DuoEndID.tail, anchor: .bottom)
                }
            }
    }
}

private struct DuoForwardKey: EnvironmentKey {
    static let defaultValue: ((String) -> Void)? = nil
}
extension EnvironmentValues {
    var duoForward: ((String) -> Void)? {
        get { self[DuoForwardKey.self] }
        set { self[DuoForwardKey.self] = newValue }
    }
}

struct DuoReadableText: View {
    @Environment(\.duoForward) private var duoForward
    let raw: String
    let outgoing: Bool
    @AppStorage("duo.textSize") private var size = 16
    @State private var selecting = false
    let onFavorite: (() -> Void)?

    init(raw: String, outgoing: Bool, onFavorite: (() -> Void)? = nil) {
        self.raw = raw
        self.outgoing = outgoing
        self.onFavorite = onFavorite
    }

    private var rendered: AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: raw, options: options)) ?? AttributedString(raw)
    }

    var body: some View {
        Text(rendered)
            .font(.system(size: CGFloat(size)))
            .lineSpacing(CGFloat(size) * 0.32)
            .foregroundStyle(outgoing ? ArkTheme.onInk : Color.primary)
            .fixedSize(horizontal: false, vertical: true)
            .contextMenu {
                if let duoForward, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button { duoForward(raw) } label: { Label("转发到聊天或协作群", systemImage: "arrowshape.turn.up.right") }
                }
                if let onFavorite { Button { onFavorite() } label: { Label("收藏回答", systemImage: "star") } }
                Button { selecting = true } label: { Label("选择部分文字", systemImage: "text.cursor") }
                Button { UIPasteboard.general.string = String(rendered.characters) } label: {
                    Label("复制正文", systemImage: "doc.on.doc")
                }
                Button { UIPasteboard.general.string = raw } label: { Label("复制 Markdown", systemImage: "curlybraces") }
                ShareLink(item: raw) { Label("分享", systemImage: "square.and.arrow.up") }
            }
            .sheet(isPresented: $selecting) {
                NavigationStack {
                    DuoTextSelection(text: String(rendered.characters), size: CGFloat(size))
                        .navigationTitle("选择文字").navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) { Button("完成") { selecting = false } }
                        }
                }
            }
    }
}

private struct DuoTextSelection: UIViewRepresentable {
    let text: String
    let size: CGFloat
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.textContainerInset = UIEdgeInsets(top: 18, left: 16, bottom: 28, right: 16)
        view.font = .systemFont(ofSize: size)
        view.textColor = .label
        return view
    }
    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

private struct MediaAttachmentPill: View {
    let title: String
    let subtitle: String
    let isSyncing: Bool
    let isVideo: Bool
    let isImage: Bool
    let action: (() -> Void)?

    var body: some View {
        let content = HStack(spacing: 9) {
            ZStack {
                Circle()
                    .fill(isVideo ? ArkTheme.ink : ArkTheme.subtleFill)
                    .frame(width: 30, height: 30)
                if isSyncing {
                    ProgressView().controlSize(.mini)
                } else if isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ArkTheme.onInk)
                } else if isImage {
                    Image(systemName: "photo")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title.isEmpty ? String(localized: "Media Attachment") : title)
                    .font(ArkFont.medium(12))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(ArkFont.regular(10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8.5)
        .frame(maxWidth: 240, alignment: .leading)
        .background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
        )

        if let action {
            Button(action: action) { content }.buttonStyle(.plain)
        } else {
            content
        }
    }
}

private struct ToolCallPill: View {
    let tool: SyncedToolCall

    var body: some View {
        HStack(spacing: 5) {
            statusIcon
            Text(tool.name)
                .font(ArkFont.mono(10.5))
                .foregroundStyle(.primary)
            if let summary = tool.summary, !summary.isEmpty {
                Text(summary)
                    .font(ArkFont.regular(11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(ArkTheme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(ArkTheme.hairline, lineWidth: 0.8))
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch tool.status {
        case "running":
            ProgressView().controlSize(.mini)
        case "completed":
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(ArkTheme.emerald)
        case "errored", "failed":
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(ArkTheme.rose)
        default:
            Image(systemName: "terminal.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}

private struct TypingIndicatorBubble: View {
    @State private var phase = 0

    var body: some View {
        HStack(spacing: 4.5) {
            ForEach(0..<3, id: \.self) { idx in
                Circle()
                    .fill(Color.secondary.opacity(phase == idx ? 0.85 : 0.25))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(ArkTheme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(ArkTheme.hairline, lineWidth: 0.8))
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 340_000_000)
                withAnimation(.easeInOut(duration: 0.22)) {
                    phase = (phase + 1) % 3
                }
            }
        }
    }
}

struct InlineApprovalCard: View {
    let item: PendingApprovalItem
    let onDecide: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ArkTheme.amber)
                Text(item.approval.title)
                    .font(ArkFont.semibold(12.5))
                    .lineLimit(1)
                Spacer()
            }

            if let detail = item.approval.detail, !detail.isEmpty {
                Text(detail)
                    .font(ArkFont.mono(10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 7) {
                actionPill(title: String(localized: "Allow"), style: .primary) { onDecide("allow_once") }
                actionPill(title: String(localized: "This Session"), style: .secondary) { onDecide("allow_session") }
                Spacer()
                actionPill(title: String(localized: "Deny"), style: .destructive) { onDecide("deny") }
            }
        }
        .padding(12)
        .background(ArkTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(ArkTheme.amber.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: ArkTheme.amber.opacity(0.08), radius: 10, y: 4)
    }

    private enum PillStyle { case primary, secondary, destructive }

    private func actionPill(title: String, style: PillStyle, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            Text(title)
                .font(ArkFont.semibold(11.5))
                .padding(.horizontal, 12)
                .padding(.vertical, 5.5)
                .foregroundStyle(
                    style == .primary ? ArkTheme.onInk : (style == .destructive ? ArkTheme.rose : .primary)
                )
                .background(
                    style == .primary
                        ? ArkTheme.ink
                        : (style == .destructive ? ArkTheme.rose.opacity(0.10) : ArkTheme.subtleFill),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}
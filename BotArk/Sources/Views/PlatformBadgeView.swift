import SwiftUI
import UIKit
import PhotosUI
import ImageIO

/// BotArk Signature Mobile Design System ("Warm Alabaster Studio + Deep Obsidian Ink + Prismatic Accent")
enum ArkTheme {
    /// Warm museum paper light / deep obsidian night dark
    static let canvas = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.051, green: 0.055, blue: 0.071, alpha: 1) // #0D0E12
            : UIColor(red: 0.980, green: 0.973, blue: 0.961, alpha: 1) // #FAF8F5
    })

    static let surface = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.086, green: 0.094, blue: 0.125, alpha: 1) // #161820
            : UIColor.white
    })

    static let subtleFill = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.065)
            : UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 0.048)
    })

    static let hairline = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.09)
            : UIColor(red: 0.11, green: 0.10, blue: 0.09, alpha: 0.075)
    })

    /// Primary luxury ink (Obsidian in Light / Warm Porcelain in Dark)
    static let ink = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.973, green: 0.969, blue: 0.957, alpha: 1) // #F8F7F4
            : UIColor(red: 0.078, green: 0.082, blue: 0.102, alpha: 1) // #14151A
    })

    static let onInk = Color(uiColor: UIColor { trait in
        trait.userInterfaceStyle == .dark
            ? UIColor(red: 0.078, green: 0.082, blue: 0.102, alpha: 1)
            : UIColor(red: 0.988, green: 0.984, blue: 0.976, alpha: 1)
    })

    /// Always-dark hardware surface (Floating Dock & Sync Bridge Hero Card)
    static let obsidian = Color(red: 0.086, green: 0.090, blue: 0.114) // #16171D
    static let obsidianElevated = Color(red: 0.133, green: 0.141, blue: 0.176)

    static let accent = Color(red: 0.231, green: 0.357, blue: 1.0) // #3B5BFF Luminous Iris
    static let emerald = Color(red: 0.063, green: 0.725, blue: 0.506) // #10B981
    static let amber = Color(red: 0.961, green: 0.620, blue: 0.043) // #F59E0B
    static let rose = Color(red: 0.937, green: 0.267, blue: 0.267) // #EF4444

    /// Soft 4-color prismatic palette inspired by BotArk's 3D glass emblem
    static let prismBlue = Color(red: 0.25, green: 0.52, blue: 1.0)
    static let prismViolet = Color(red: 0.56, green: 0.32, blue: 0.98)
    static let prismAmber = Color(red: 0.98, green: 0.64, blue: 0.20)
    static let prismTeal = Color(red: 0.12, green: 0.76, blue: 0.68)

    static let cardShadow = Color(red: 0.11, green: 0.10, blue: 0.09).opacity(0.05)
}

/// Custom bundled Plus Jakarta Sans + JetBrains Mono typography scale
enum ArkFont {
    static func bold(_ size: CGFloat) -> Font {
        .custom("PlusJakartaSans-Bold", size: size)
    }

    static func semibold(_ size: CGFloat) -> Font {
        .custom("PlusJakartaSans-SemiBold", size: size)
    }

    static func medium(_ size: CGFloat) -> Font {
        .custom("PlusJakartaSans-Medium", size: size)
    }

    static func regular(_ size: CGFloat) -> Font {
        .custom("PlusJakartaSans-Regular", size: size)
    }

    static func mono(_ size: CGFloat) -> Font {
        .custom("JetBrainsMono-Medium", size: size)
    }
}

extension PlatformId {
    var brandColor: Color {
        switch self {
        case .grok: return Color(red: 0.16, green: 0.18, blue: 0.24)
        case .metaMuse: return Color(red: 0.11, green: 0.45, blue: 0.96)
        case .dot: return Color(red: 0.05, green: 0.60, blue: 0.48)
        case .hark: return Color(red: 0.91, green: 0.40, blue: 0.16)
        case .hermes: return Color(red: 0.47, green: 0.31, blue: 0.94)
        case .antigravity: return Color(red: 0.25, green: 0.52, blue: 0.96)
        case .cue: return Color(red: 0.26, green: 0.62, blue: 0.98)
        case .orca: return Color(red: 0.13, green: 0.13, blue: 0.14)
        }
    }
}

extension ConnectionStatus {
    var dotColor: Color {
        switch self {
        case .online: return ArkTheme.emerald
        case .busy: return ArkTheme.accent
        case .attention: return ArkTheme.amber
        case .offline: return .secondary.opacity(0.45)
        case .error: return ArkTheme.rose
        }
    }
}

/// Subtle breathing status dot that feels alive without being distracting
struct LivingPulseDot: View {
    let color: Color
    var size: CGFloat = 7
    var animated: Bool = true
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if animated {
                Circle()
                    .fill(color.opacity(0.32))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(pulsing ? 1.15 : 0.65)
                    .opacity(pulsing ? 0.0 : 0.7)
                    .animation(.easeOut(duration: 1.9).repeatForever(autoreverses: false), value: pulsing)
            }
            Circle()
                .fill(color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.8, height: size * 1.8)
        .onAppear { pulsing = true }
    }
}

struct PlatformIconView: View {
    let platform: PlatformId
    var size: CGFloat = 18

    var body: some View {
        Image(platform.assetImageName)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

struct BotAvatarView: View {
    let bot: SyncedBot
    let status: ConnectionStatus
    var size: CGFloat = 40
    @AppStorage private var custom: Data

    init(bot: SyncedBot, status: ConnectionStatus, size: CGFloat = 40) {
        self.bot = bot
        self.status = status
        self.size = size
        _custom = AppStorage(wrappedValue: Data(), duoKey(bot, "image"))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            avatarCore
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.32, style: .continuous)
                        .strokeBorder(ArkTheme.hairline, lineWidth: 0.8)
                )

            Circle()
                .fill(status.dotColor)
                .frame(width: max(8.5, size * 0.22), height: max(8.5, size * 0.22))
                .overlay(
                    Circle()
                        .stroke(ArkTheme.surface, lineWidth: 1.8)
                )
                .offset(x: 1.5, y: 1.5)
        }
    }

    @ViewBuilder
    private var avatarCore: some View {
        if !bot.usesBridgeAvatar, !custom.isEmpty, let image = UIImage(data: custom) {
            Image(uiImage: image).resizable().scaledToFill()
        } else if let rawAvatar = bot.avatar, let uiImage = Self.decodeBase64Image(rawAvatar) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else if let emoji = bot.emoji, !emoji.isEmpty {
            ZStack {
                bot.platformId.brandColor.opacity(0.11)
                Text(emoji)
                    .font(.system(size: size * 0.46))
            }
        } else {
            ZStack {
                LinearGradient(
                    colors: [bot.platformId.brandColor.opacity(0.14), bot.platformId.brandColor.opacity(0.04)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Image(bot.platformId.assetImageName)
                    .resizable()
                    .scaledToFit()
                    .padding(size * 0.18)
            }
        }
    }

    static func decodeBase64Image(_ raw: String) -> UIImage? {
        if !raw.hasPrefix("data:") && raw.count < 512 && (raw.contains("/") || raw.contains(".")) {
            return nil
        }
        let base64Part: String
        if let commaRange = raw.range(of: ",") {
            base64Part = String(raw[commaRange.upperBound...])
        } else {
            base64Part = raw
        }
        guard let data = Data(base64Encoded: base64Part, options: .ignoreUnknownCharacters) else {
            return nil
        }
        return UIImage(data: data)
    }
}

struct PlatformBadgePill: View {
    let platform: PlatformId

    var body: some View {
        Text(platform.shortLabel)
            .font(ArkFont.semibold(10))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(platform.brandColor.opacity(0.10), in: Capsule())
            .foregroundStyle(platform.brandColor)
    }
}

private extension SyncedBot {
    var usesBridgeAvatar: Bool { platformId == .metaMuse && !isStandaloneWeb }
}

private func duoKey(_ bot: SyncedBot, _ field: String) -> String {
    let parts = [bot.platformId.rawValue, bot.activeAccountId, bot.id]
    return "duo.profile." + field + "." + parts.map { Data($0.utf8).base64EncodedString() }.joined(separator: ".")
}

struct DuoName: View {
    let bot: SyncedBot
    @AppStorage private var alias: String
    init(bot: SyncedBot) {
        self.bot = bot
        _alias = AppStorage(wrappedValue: "", duoKey(bot, "name"))
    }
    var body: some View { Text(alias.isEmpty ? bot.name : alias) }
}

struct DuoProfileButton: View {
    let bot: SyncedBot
    let status: ConnectionStatus
    @State private var editing = false
    var body: some View {
        Button { editing = true } label: {
            BotAvatarView(bot: bot, status: status, size: 32)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).modifier(DuoGlass()).accessibilityLabel("编辑头像和备注名")
        .sheet(isPresented: $editing) {
            DuoProfileEditor(bot: bot, status: status).id(duoKey(bot, "image"))
        }
    }
}

private struct DuoProfileEditor: View {
    let bot: SyncedBot
    let status: ConnectionStatus
    @Environment(\.dismiss) private var dismiss
    @AppStorage private var photo: Data
    @AppStorage private var alias: String
    @State private var item: PhotosPickerItem?
    @State private var failed = false
    @State private var loading = false
    init(bot: SyncedBot, status: ConnectionStatus) {
        self.bot = bot
        self.status = status
        _photo = AppStorage(wrappedValue: Data(), duoKey(bot, "image"))
        _alias = AppStorage(wrappedValue: "", duoKey(bot, "name"))
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 16) {
                        BotAvatarView(bot: bot, status: status, size: 76)
                        VStack(alignment: .leading, spacing: 6) {
                            DuoName(bot: bot).font(.headline)
                            Text(!bot.usesBridgeAvatar && !photo.isEmpty ? "本机照片" : (bot.avatar.flatMap { BotAvatarView.decodeBase64Image($0) } != nil ? "同步头像" : "默认头像"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !bot.usesBridgeAvatar {
                        PhotosPicker(selection: $item, matching: .images) {
                            Label("从相册更换头像", systemImage: "photo")
                        }.disabled(loading)
                        if loading { ProgressView() }
                        if failed { Text("照片无法读取，请换一张再试。").foregroundStyle(.red) }
                        if !photo.isEmpty {
                            Button("恢复同步或默认头像", role: .destructive) { photo = Data() }.disabled(loading)
                        }
                    }
                } footer: {
                    Text(bot.usesBridgeAvatar ? "头像由电脑端 BotArk 同步。请在电脑的「Bot 形象造型」中导入 Muse 虚拟形象。" : "本机照片优先。未设置时使用电脑传来的头像，没有图片时显示表情或平台图标。")
                }
                Section {
                    TextField(bot.name, text: $alias).onChange(of: alias) { _, text in
                        if text.count > 32 { alias = String(text.prefix(32)) }
                    }
                    if !alias.isEmpty { Button("恢复原名") { alias = "" } }
                } header: { Text("本机备注名") } footer: { Text("自动保存到本机，不会修改网页账号或机器人的人格。") }
            }
            .navigationTitle("头像与备注").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.disabled(loading) } }
            .task(id: item) {
                guard let picked = item else { return }
                failed = false
                loading = true
                defer { loading = false; item = nil }
                do {
                    guard let bytes = try await picked.loadTransferable(type: Data.self),
                          let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                          let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                            kCGImageSourceCreateThumbnailFromImageAlways: true,
                            kCGImageSourceCreateThumbnailWithTransform: true,
                            kCGImageSourceThumbnailMaxPixelSize: 512
                          ] as CFDictionary) else { failed = true; return }
                    let side = min(thumbnail.width, thumbnail.height)
                    let rect = CGRect(x: CGFloat((thumbnail.width-side)/2), y: CGFloat((thumbnail.height-side)/2), width: CGFloat(side), height: CGFloat(side))
                    guard let square = thumbnail.cropping(to: rect),
                          let data = UIImage(cgImage: square).jpegData(compressionQuality: 0.84) else { failed = true; return }
                    try Task.checkCancellation()
                    photo = data
                } catch { failed = true }
            }
        }
    }
}

private struct DuoGlass: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
        }
    }
}

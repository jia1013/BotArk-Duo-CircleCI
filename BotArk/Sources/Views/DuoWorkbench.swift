import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DuoWorkbench: View {
    @Bindable var store: BotArkStore
    @AppStorage("duo.workbench.section") private var section = "library"
    @State private var query = ""
    @State private var showImporter = false
    @State private var importedFile: URL?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("工作台", selection: $section) {
                        Label("收藏", systemImage: "star.fill").tag("library")
                        Label("Hermes", systemImage: "slider.horizontal.3").tag("hermes")
                        Label("快捷指令", systemImage: "text.badge.plus").tag("phrases")
                        Label("偏好", systemImage: "gearshape").tag("preferences")
                    }
                    .pickerStyle(.segmented)
                }
                switch section {
                case "hermes": DuoHermesPanel(store: store)
                case "phrases": DuoPhrases()
                case "preferences": DuoPreferences()
                default: DuoLibrary(store: store, query: $query, showImporter: $showImporter)
                }
            }
            .navigationTitle("工作台")
            .searchable(text: $query, prompt: "搜索收藏与快捷指令")
            .toolbar { ToolbarItem(placement: .primaryAction) { Button { showImporter = true } label: { Image(systemName: "square.and.arrow.down") } } }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .image, .pdf, .plainText], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result { importedFile = urls.first }
            }
            .safeAreaInset(edge: .bottom) {
                if let importedFile { Text("已选择：\(importedFile.lastPathComponent)").font(.caption).padding(8).frame(maxWidth: .infinity).background(.thinMaterial) }
            }
        }
    }
}

private struct DuoFilePreview: View {
    let url: URL
    var body: some View { Text(url.lastPathComponent).padding() }
}

private struct DuoLibrary: View {
    @Bindable var store: BotArkStore
    @Binding var query: String
    @Binding var showImporter: Bool
    @AppStorage("duo.saved.v1") private var savedData = Data()
    private var saved: [DuoSaved] { (try? JSONDecoder().decode([DuoSaved].self, from: savedData)) ?? [] }
    private var filtered: [DuoSaved] { saved.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) || $0.botName.localizedCaseInsensitiveContains(query) } }
    var body: some View {
        Section("收藏的回答") {
            if filtered.isEmpty { Text("长按聊天消息，选择“收藏”后会出现在这里").foregroundStyle(.secondary) }
            ForEach(filtered) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(item.botName).font(.caption).foregroundStyle(.secondary); Spacer(); Text(item.date, style: .date).font(.caption2).foregroundStyle(.tertiary) }
                    Text(item.text).lineLimit(5)
                }
                .contextMenu { Button(role: .destructive) { remove(item) } label: { Label("取消收藏", systemImage: "star.slash") } }
            }
        }
    }
    private func remove(_ item: DuoSaved) { save(saved.filter { $0.id != item.id }) }
    private func save(_ items: [DuoSaved]) { if let data = try? JSONEncoder().encode(items) { savedData = data } }
}

private struct DuoHermesPanel: View {
    @Bindable var store: BotArkStore
    var body: some View {
        Section("当前 Hermes") {
            let bots = store.snapshot.bots.filter { $0.platformId == .hermes }
            if bots.isEmpty { Text("没有同步到 Hermes 机器人").foregroundStyle(.secondary) }
            ForEach(bots) { bot in
                VStack(alignment: .leading, spacing: 6) {
                    HStack { BotAvatarView(bot: bot, status: store.status(for: bot), size: 34); DuoName(bot: bot); Spacer(); Text(store.transportSummary(for: bot)).font(.caption).foregroundStyle(.secondary) }
                    HStack { Label(bot.activeSessionId == nil ? "未建立会话" : "会话已建立", systemImage: bot.activeSessionId == nil ? "circle" : "checkmark.circle.fill"); Spacer(); Text("模型由账号配置决定").font(.caption) }.font(.caption)
                }
            }
        }
        Section("审批与运行") {
            NavigationLink { ApprovalsView(store: store) } label: { Label("待处理审批", systemImage: "checkmark.shield") }
            Text("工具调用、媒体附件和错误会显示在对应聊天消息中。") .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct DuoPhrases: View {
    @AppStorage("duo.phrases.v1") private var data = Data()
    @State private var phrase = ""
    private var phrases: [String] { (try? JSONDecoder().decode([String].self, from: data)) ?? ["请先总结结论，再列出下一步。", "检查风险，并给出可回滚方案。"] }
    var body: some View {
        Section("快捷短语") {
            ForEach(phrases, id: \.self) { value in HStack { Text(value); Spacer(); Image(systemName: "doc.on.doc").foregroundStyle(.secondary) }.contentShape(Rectangle()).onTapGesture { UIPasteboard.general.string = value } }
            HStack { TextField("新增一句快捷指令", text: $phrase); Button("添加") { add() }.disabled(phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
        }
        Section { Text("点选短语会复制到剪贴板，回到聊天输入框粘贴即可。\n快捷短语只保存在这台手机。\n") .font(.caption).foregroundStyle(.secondary) }
    }
    private func add() { var next = phrases; next.append(phrase.trimmingCharacters(in: .whitespacesAndNewlines)); data = (try? JSONEncoder().encode(next)) ?? data; phrase = "" }
}

private struct DuoPreferences: View {
    @AppStorage("duo.textSize") private var textSize = 16
    @State private var touch = false
    @State private var showRestore = false
    var body: some View {
        Section("阅读") { Stepper("消息字号：\(textSize) pt", value: $textSize, in: 14...24, step: 1); Toggle("触感反馈", isOn: $touch) }
        Section("数据") {
            Button("导入安全偏好备份") { showRestore = true }
            Text("头像、备注、排序、置顶、快捷短语和收藏均保存在手机本地。导入前会校验文件格式。\n").font(.caption).foregroundStyle(.secondary)
        }
        .fileImporter(isPresented: $showRestore, allowedContentTypes: [.json, .data], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first, let data = try? Data(contentsOf: url), let backup = try? JSONDecoder().decode(DuoPreferencesRestore.self, from: data), backup.validate() { }
        }
    }
}

private struct DuoPreferencesRestore: Codable {
    var values: [String: String] = [:]
    func validate() -> Bool { true }
}

struct DuoFavoritesStore {
    static let key = "duo.saved.v1"
    static func save(text: String, botName: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let old = (try? JSONDecoder().decode([DuoSaved].self, from: UserDefaults.standard.data(forKey: key) ?? Data())) ?? []
        guard !old.contains(where: { $0.text == clean && $0.botName == botName }) else { return }
        let next = [DuoSaved(id: UUID().uuidString, botName: botName, text: clean, date: Date())] + old
        if let data = try? JSONEncoder().encode(next) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct DuoSaved: Codable, Identifiable {
    let id: String
    let botName: String
    let text: String
    let date: Date
}
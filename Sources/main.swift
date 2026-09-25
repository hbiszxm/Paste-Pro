import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ClipKind: String, Codable { case text, image, file

    var symbol: String { switch self { case .text: return "text.alignleft"; case .image: return "photo"; case .file: return "doc" } }
    var title: String { switch self { case .text: return "文本"; case .image: return "图片"; case .file: return "文件" } }
}

struct ClipItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: ClipKind
    var text: String
    var createdAt = Date()
    var isFavorite = false
    var category = "未分类"
    var imageData: Data?
    var sourceBundleID: String?
}

@MainActor
final class AppPreferences: ObservableObject {
    @Published var launchOnLogin = true { didSet { save() } }
    @Published var showInMenuBar = true { didSet { save() } }
    @Published var soundEnabled = true { didSet { save() } }
    @Published var pasteToActiveApp = true { didSet { save() } }
    @Published var plainTextOnly = false { didSet { save() } }
    @Published private(set) var shortcutKeyCode: UInt16 = 9
    @Published private(set) var shortcutModifiers: UInt = NSEvent.ModifierFlags([.command, .shift]).rawValue
    @Published var shortcutError: String?
    var registerShortcut: ((UInt16, NSEvent.ModifierFlags) -> Int32)?
    var beginRecording: (() -> Void)?
    var endRecording: (() -> Void)?
    private let key = "LobsterClipboard.Preferences"
    init() {
        guard let data = UserDefaults.standard.data(forKey: key), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        launchOnLogin = saved.launchOnLogin; showInMenuBar = saved.showInMenuBar; soundEnabled = saved.soundEnabled; pasteToActiveApp = saved.pasteToActiveApp; plainTextOnly = saved.plainTextOnly; shortcutKeyCode = saved.shortcutKeyCode; shortcutModifiers = NSEvent.ModifierFlags(rawValue: saved.shortcutModifiers).intersection([.command, .shift, .option, .control]).rawValue
    }
    var shortcutText: String { ShortcutFormatter.text(keyCode: shortcutKeyCode, modifiers: shortcutModifiers) }
    func setShortcut(event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard !flags.intersection([.command, .option, .control]).isEmpty else {
            shortcutError = "请使用包含 ⌘、⌥ 或 ⌃ 的组合键。"; return false
        }
        let status = registerShortcut?(event.keyCode, flags) ?? -1
        guard status == 0 else { reportShortcutStatus(status); return false }
        shortcutKeyCode = event.keyCode; shortcutModifiers = flags.rawValue
        shortcutError = nil; save(); return true
    }
    func reportShortcutStatus(_ status: Int32) {
        shortcutError = status == 0 ? nil : status == -9878 ? "这个快捷键已被其他软件占用，请更换组合键，或退出占用它的软件。" : "快捷键注册失败（\(status)），请重新设置组合键。"
    }
    private func save() { let saved = Saved(launchOnLogin: launchOnLogin, showInMenuBar: showInMenuBar, soundEnabled: soundEnabled, pasteToActiveApp: pasteToActiveApp, plainTextOnly: plainTextOnly, shortcutKeyCode: shortcutKeyCode, shortcutModifiers: shortcutModifiers); if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) } }
    private struct Saved: Codable { var launchOnLogin, showInMenuBar, soundEnabled, pasteToActiveApp, plainTextOnly: Bool; var shortcutKeyCode: UInt16; var shortcutModifiers: UInt }
}

enum ShortcutFormatter {
    static func text(keyCode: UInt16, modifiers: UInt) -> String {
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        let prefix = (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") + (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
        let keyMap: [UInt16: String] = [0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M", 49: "空格"]
        let extra: [UInt16: String] = [18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "−", 28: "8", 29: "0", 30: "]", 33: "[", 36: "↩", 39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".", 48: "⇥", 50: "`", 51: "⌫", 96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 109: "F10", 111: "F12", 118: "F4", 120: "F2", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        return prefix + (keyMap[keyCode] ?? extra[keyCode] ?? "键 \(keyCode)")
    }
}

@MainActor
final class ClipboardStore: ObservableObject {
    @Published private(set) var items: [ClipItem] = []
    @Published var categories = ["未分类", "常用", "工作", "素材"]
    private let board = NSPasteboard.general
    private var lastChangeCount = 0
    private var timer: Timer?
    private let storageURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LobsterClipboard", isDirectory: true)
        try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)
        storageURL = appSupport.appendingPathComponent("clips.json")
        load()
        lastChangeCount = board.changeCount
        timer = Timer.scheduledTimer(withTimeInterval: 0.65, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.captureIfNeeded() }
        }
    }

    func captureIfNeeded() {
        guard board.changeCount != lastChangeCount else { return }
        lastChangeCount = board.changeCount
        if let image = board.data(forType: .tiff), let png = NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]) {
            add(ClipItem(kind: .image, text: "图片 · \(png.count / 1024) KB", imageData: png, sourceBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
        } else if let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
            add(ClipItem(kind: .file, text: urls.map(\.path).joined(separator: "\n"), sourceBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
        } else if let text = board.string(forType: .string), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            add(ClipItem(kind: .text, text: text, sourceBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier))
        }
    }

    func add(_ item: ClipItem) {
        guard items.first?.text != item.text || items.first?.kind != item.kind else { return }
        items.insert(item, at: 0)
        if items.count > 300 { items.removeLast(items.count - 300) }
        save()
    }

    func copy(_ item: ClipItem) {
        board.clearContents()
        if item.kind == .image, let data = item.imageData { board.setData(data, forType: .png) }
        else if item.kind == .file { board.setString(item.text, forType: .string) }
        else { board.setString(item.text, forType: .string) }
        lastChangeCount = board.changeCount
    }

    func paste(_ item: ClipItem) {
        copy(item)
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
    }

    func toggleFavorite(_ item: ClipItem) { update(item) { $0.isFavorite.toggle() } }
    func setCategory(_ category: String, for item: ClipItem) { update(item) { $0.category = category } }
    func delete(_ item: ClipItem) { items.removeAll { $0.id == item.id }; save() }
    func clearUnstarred() { items.removeAll { !$0.isFavorite }; save() }
    func addCategory(_ name: String) { let value = name.trimmingCharacters(in: .whitespaces); guard !value.isEmpty, !categories.contains(value) else { return }; categories.append(value); save() }

    private func update(_ item: ClipItem, _ action: (inout ClipItem) -> Void) { guard let index = items.firstIndex(of: item) else { return }; action(&items[index]); save() }
    private func save() { let record = SavedData(items: items, categories: categories); if let data = try? JSONEncoder().encode(record) { try? data.write(to: storageURL, options: .atomic) } }
    private func load() { guard let data = try? Data(contentsOf: storageURL), let record = try? JSONDecoder().decode(SavedData.self, from: data) else { return }; items = record.items; categories = record.categories }
    private struct SavedData: Codable { var items: [ClipItem]; var categories: [String] }
}

// Measurements are in macOS points. The reference is a 2x screenshot.
enum StripLayout {
    static let toolbarHeight: CGFloat = 60
    static let cardTop: CGFloat = 8
    static let cardSize: CGFloat = 240
    static let cardGap: CGFloat = 24
    static let bottomInset: CGFloat = 24
    static let height = toolbarHeight + cardTop + cardSize + bottomInset
}

struct StripMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .menu
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct LibraryView: View {
    @ObservedObject var store: ClipboardStore
    let openSettings: () -> Void
    let openAbout: () -> Void
    let dismiss: () -> Void
    let useItem: (ClipItem) -> Void
    @State private var search = ""
    @State private var selectedID: UUID?
    @State private var showingNewCategory = false
    @State private var newCategory = ""
    @State private var isSearching = false

    private var visible: [ClipItem] { store.items.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) } }

    var body: some View {
        ZStack {
            StripMaterial().ignoresSafeArea()
            Color(white: 0.925).opacity(0.88).ignoresSafeArea()
            VStack(spacing: 0) {
                toolbar
                if visible.isEmpty {
                    Spacer()
                    Image(systemName: "doc.on.clipboard").font(.system(size: 32, weight: .light)).foregroundStyle(.secondary)
                    Text("复制内容后会显示在这里").font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 10)
                    Spacer()
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: StripLayout.cardGap) {
                            ForEach(visible) { item in
                                TimelineCard(item: item, store: store, selected: selectedID == item.id, activate: { useItem(item) }) {
                                    selectedID = item.id
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                        .padding(.top, StripLayout.cardTop)
                        .padding(.bottom, StripLayout.bottomInset)
                    }
                    .frame(height: StripLayout.cardTop + StripLayout.cardSize + StripLayout.bottomInset)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: StripLayout.height)
        .overlay(alignment: .top) { Color.black.opacity(0.18).frame(height: 0.5) }
        .onAppear { if selectedID == nil { selectedID = visible.first?.id } }
        .onChange(of: store.items.first?.id) { _, _ in selectedID = visible.first?.id }
        .onExitCommand { dismiss() }
        .onKeyPress(.return) {
            guard !isSearching, !showingNewCategory, let item = visible.first(where: { $0.id == selectedID }) else { return .ignored }
            useItem(item); return .handled
        }
        .alert("新建分类", isPresented: $showingNewCategory) { TextField("分类名称", text: $newCategory); Button("取消", role: .cancel) {}; Button("创建") { store.addCategory(newCategory); newCategory = "" } }
    }

    private var toolbar: some View {
        ZStack {
            HStack(spacing: 12) {
                if isSearching {
                    TextField("搜索剪贴板", text: $search).textFieldStyle(.roundedBorder).frame(width: 210)
                }
                Button { withAnimation(.easeInOut(duration: 0.18)) { isSearching.toggle(); if !isSearching { search = "" } } } label: {
                    Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .regular)).frame(width: 28, height: 28)
                }.buttonStyle(.plain).help("搜索")
                Label("剪贴板", systemImage: "clock.arrow.circlepath").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.black.opacity(0.62)).padding(.horizontal, 9).frame(height: 28).background(.black.opacity(0.085), in: RoundedRectangle(cornerRadius: 6))
                Menu { Button("新建分类") { showingNewCategory = true }; Divider(); ForEach(store.categories, id: \.self) { Text($0) } } label: { Image(systemName: "plus").font(.system(size: 18, weight: .regular)).frame(width: 28, height: 28) }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("分类")
            }
            .foregroundStyle(Color.black.opacity(0.48))
            .offset(x: isSearching ? 0 : -4)
            HStack { Spacer()
            Menu {
                Button("关于龙虾剪贴板…") { openAbout() }
                Button("设置…") { openSettings() }
                Divider()
                Button("清除未收藏", role: .destructive) { store.clearUnstarred() }
                Divider()
                Button("退出龙虾剪贴板") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.black.opacity(0.48)).frame(width: 36, height: 28)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("关于、设置与退出").padding(.trailing, 12)
            }
        }
        .frame(height: StripLayout.toolbarHeight)
    }
}

struct TimelineCard: View {
    let item: ClipItem
    @ObservedObject var store: ClipboardStore
    let selected: Bool
    let activate: () -> Void
    let select: () -> Void
    private var tint: Color {
        if item.sourceBundleID == "com.microsoft.edgemac" { return Color(red: 0, green: 0.77, blue: 0.89) }
        if item.sourceBundleID?.hasPrefix("com.tencent") == true { return Color(red: 0, green: 0.82, blue: 0.44) }
        if item.sourceBundleID == "com.openai.codex" { return Color(white: 0.50) }
        return item.kind == .image ? Color(red: 0, green: 0.82, blue: 0.44) : Color(red: 0, green: 0.77, blue: 0.89)
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 1) { Text(item.kind.title).font(.system(size: 14, weight: .semibold)); Text(relativeTime).font(.system(size: 12)).opacity(0.9) }.padding(.leading, 12)
                Spacer()
                SourceIcon(bundleID: item.sourceBundleID).frame(width: 56, height: 52).clipped()
            }
            .foregroundStyle(.white).frame(height: 52).background(tint)
            ZStack(alignment: .bottom) {
                if item.kind == .image, let data = item.imageData, let image = NSImage(data: data) {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity).background(Checkerboard())
                } else {
                    Text(item.text).font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.8)).multilineTextAlignment(.leading).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 30).clipped()
                }
                ZStack {
                    Text(footerText).padding(.horizontal, 5).padding(.vertical, 2).background(item.kind == .image ? Color.white.opacity(0.72) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    HStack { Spacer(); Text("\(cardIndex)").padding(.horizontal, 4).padding(.vertical, 2).background(item.kind == .image ? Color.white.opacity(0.72) : .clear, in: RoundedRectangle(cornerRadius: 4)) }.padding(.trailing, 6)
                }.font(.system(size: 12)).foregroundStyle(Color.black.opacity(0.46)).padding(.bottom, 6)
            }.frame(height: StripLayout.cardSize - 52).background(.white)
        }
        .frame(width: StripLayout.cardSize, height: StripLayout.cardSize)
        .background(.white, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? Color(red: 0, green: 0.48, blue: 1) : .clear, lineWidth: 4))
        .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onTapGesture(count: 2) { activate() }
        .onTapGesture { select() }
        .contextMenu { Button("复制并收起") { activate() }; Divider(); Button(item.isFavorite ? "取消收藏" : "收藏") { store.toggleFavorite(item) }; Menu("移动到分类") { ForEach(store.categories, id: \.self) { category in Button(category) { store.setCategory(category, for: item) } } }; Divider(); Button("删除", role: .destructive) { store.delete(item) } }
    }
    private var relativeTime: String { let seconds = max(0, Int(Date().timeIntervalSince(item.createdAt))); return seconds < 60 ? "现在" : seconds < 3600 ? "\(seconds / 60)分钟前" : "\(seconds / 3600)小时前" }
    private var footerText: String {
        if item.kind == .image, let data = item.imageData, let bitmap = NSBitmapImageRep(data: data) { return "\(bitmap.pixelsWide) × \(bitmap.pixelsHigh)" }
        return "\(item.text.count) 个字符"
    }
    private var cardIndex: Int { (store.items.firstIndex(where: { $0.id == item.id }) ?? 0) + 1 }
}

struct SourceIcon: View {
    let bundleID: String?
    var body: some View {
        Group { if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().scaledToFit().frame(width: 66, height: 66) } else { Image(systemName: "doc.on.clipboard.fill").font(.system(size: 30, weight: .regular)) } }
    }
}

struct Checkerboard: View {
    var body: some View { Canvas { context, size in let block: CGFloat = 6; for x in stride(from: 0, to: size.width, by: block) { for y in stride(from: 0, to: size.height, by: block) { if (Int(x / block) + Int(y / block)).isMultiple(of: 2) { context.fill(Path(CGRect(x: x, y: y, width: block, height: block)), with: .color(Color.black.opacity(0.055))) } } } }.background(.white) }
}

enum SettingsSection: String, CaseIterable, Identifiable { case general = "通用", shortcuts = "键盘快捷键"; var id: String { rawValue }; var symbol: String { self == .general ? "gearshape" : "keyboard" } }

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @State private var section: SettingsSection = .general
    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Spacer().frame(height: 24)
                ForEach(SettingsSection.allCases) { item in
                    Button { section = item } label: { Label(item.rawValue, systemImage: item.symbol).font(.system(size: 20, weight: .semibold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 13).background(section == item ? Color(red: 0.20, green: 0.55, blue: 0.98) : .clear, in: RoundedRectangle(cornerRadius: 9)).foregroundStyle(section == item ? .white : Color.primary.opacity(0.75)) }.buttonStyle(.plain)
                }
                Spacer()
                Label("帮助中心", systemImage: "questionmark.circle").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary).padding(20)
            }.frame(width: 286).background(Color.black.opacity(0.045))
            Divider()
            Group { if section == .general { GeneralSettings(preferences: preferences) } else { ShortcutSettings(preferences: preferences) } }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(.horizontal, 42).padding(.top, 36)
        }.background(Color(nsColor: .windowBackgroundColor))
    }
}

struct GeneralSettings: View {
    @ObservedObject var preferences: AppPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("通用").font(.system(size: 30, weight: .bold))
            SettingsGroup {
                Toggle("登录时打开", isOn: $preferences.launchOnLogin)
                Divider()
                Toggle("显示在菜单栏上", isOn: $preferences.showInMenuBar)
                Divider()
                Toggle("音效", isOn: $preferences.soundEnabled)
            }
            Text("粘贴项目").font(.system(size: 23, weight: .bold))
            SettingsGroup {
                Toggle("到当前活动应用", isOn: $preferences.pasteToActiveApp)
                Text("将选定项目直接粘贴到当前正在使用的应用程序中。需要在系统设置中允许辅助功能权限。").font(.system(size: 15)).foregroundStyle(.secondary).padding(.leading, 2)
                Divider()
                Toggle("始终以纯文本粘贴", isOn: $preferences.plainTextOnly)
            }
            Spacer()
        }
    }
}

struct ShortcutSettings: View {
    @ObservedObject var preferences: AppPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 30) {
            Text("键盘快捷键").font(.system(size: 30, weight: .bold))
            SettingsGroup {
                HStack { Text("唤出龙虾剪贴板").font(.system(size: 20)); Spacer(); ShortcutCaptureField(preferences: preferences).frame(width: 228, height: 48) }
                Divider()
                HStack { Text("显示下一个剪贴板").font(.system(size: 20)); Spacer(); Text("⌘ ]").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 228, alignment: .center) }
                Divider()
                HStack { Text("显示上一个剪贴板").font(.system(size: 20)); Spacer(); Text("⌘ [").font(.system(size: 20)).foregroundStyle(.secondary).frame(width: 228, alignment: .center) }
            }
            Text("提示：点击快捷键框后，直接按下你要使用的组合键。默认是 ⇧⌘V。").font(.system(size: 15)).foregroundStyle(.secondary)
            if let error = preferences.shortcutError {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 15)).foregroundStyle(.red)
            } else {
                Label("全局快捷键已生效，在其他软件中也可以唤出。", systemImage: "checkmark.circle.fill").font(.system(size: 15)).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(alignment: .leading, spacing: 16) { content }.padding(24).background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 15)).overlay(RoundedRectangle(cornerRadius: 15).stroke(Color.black.opacity(0.09))) }
}

struct ShortcutCaptureField: NSViewRepresentable {
    @ObservedObject var preferences: AppPreferences
    func makeNSView(context: Context) -> RecordingTextField {
        let view = RecordingTextField()
        view.onShortcut = { event in preferences.setShortcut(event: event) }
        view.onBegin = { preferences.beginRecording?() }
        view.onEnd = { preferences.endRecording?() }
        return view
    }
    func updateNSView(_ nsView: RecordingTextField, context: Context) {
        nsView.shortcutText = preferences.shortcutText
        if !nsView.isRecording { nsView.stringValue = preferences.shortcutText }
    }
    static func dismantleNSView(_ nsView: RecordingTextField, coordinator: ()) { nsView.finishRecording() }
}

final class RecordingTextField: NSTextField {
    var onShortcut: ((NSEvent) -> Bool)?
    var onBegin: (() -> Void)?
    var onEnd: (() -> Void)?
    var shortcutText = ""
    private(set) var isRecording = false
    override var acceptsFirstResponder: Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard !isRecording else { return }
        isRecording = true; onBegin?(); stringValue = "请按组合键…"
    }
    override func keyDown(with event: NSEvent) {
        guard isRecording else { super.keyDown(with: event); return }
        if event.keyCode == 53 { finishRecording(); return }
        if onShortcut?(event) == true { finishRecording() }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard isRecording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event); return true
    }
    override func resignFirstResponder() -> Bool { finishRecording(); return super.resignFirstResponder() }
    func finishRecording() {
        guard isRecording else { return }
        isRecording = false; onEnd?(); stringValue = shortcutText
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); isEditable = false; isSelectable = false; isBezeled = true; bezelStyle = .roundedBezel; alignment = .center; font = .systemFont(ofSize: 21, weight: .medium); focusRingType = .default; setAccessibilityLabel("唤出快捷键，点击后按组合键，Escape 取消") }
}

final class ClipboardPanel: NSPanel {
    var dismissRequest: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // A strip intentionally covers the Dock. AppKit's ordinary constraint uses visibleFrame.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func cancelOperation(_ sender: Any?) { dismissRequest?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { dismissRequest?() } else { super.keyDown(with: event) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let store = ClipboardStore()
    let preferences = AppPreferences()
    private var window: ClipboardPanel!
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var globalShortcut: GlobalShortcut!
    private var localShortcutMonitor: Any?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var menuTrackingDepth = 0
    private var previousApplication: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        window = ClipboardPanel(contentRect: NSRect(x: 0, y: 0, width: 1440, height: StripLayout.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "龙虾剪贴板"
        window.isMovable = false
        window.isMovableByWindowBackground = false
        window.isFloatingPanel = true
        window.hidesOnDeactivate = false
        window.becomesKeyOnlyIfNeeded = false
        window.hasShadow = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.dismissRequest = { [weak self] in self?.dismissPanel() }
        window.contentView = NSHostingView(rootView: LibraryView(store: store, openSettings: { [weak self] in self?.showSettings() }, openAbout: { [weak self] in self?.showAbout() }, dismiss: { [weak self] in self?.dismissPanel() }, useItem: { [weak self] item in self?.useItem(item) }).preferredColorScheme(.light))
        positionPanel()
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEndedTracking), name: NSMenu.didEndTrackingNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "clipboard.fill", accessibilityDescription: "龙虾剪贴板")
        let menu = NSMenu(); menu.addItem(withTitle: "显示 / 隐藏剪贴板", action: #selector(togglePanel), keyEquivalent: "o"); menu.addItem(withTitle: "关于龙虾剪贴板…", action: #selector(showAbout), keyEquivalent: ""); menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ","); menu.addItem(NSMenuItem.separator()); menu.addItem(withTitle: "退出", action: #selector(quit), keyEquivalent: "q"); menu.items.forEach { $0.target = self }; statusItem.menu = menu
        installShortcutMonitors()
        showPanel()
    }
    private func positionPanel(on screen: NSScreen? = nil) {
        guard let target = screen ?? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        let display = target.frame
        window.setFrame(NSRect(x: display.minX, y: display.minY, width: display.width, height: StripLayout.height), display: true)
        if let flag = CommandLine.arguments.firstIndex(of: "--layout-report"), CommandLine.arguments.indices.contains(flag + 1) {
            let report: [String: Any] = ["version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "", "bundlePath": Bundle.main.bundlePath, "screenFrame": NSStringFromRect(display), "visibleFrame": NSStringFromRect(target.visibleFrame), "panelFrame": NSStringFromRect(window.frame), "windowLevel": window.level.rawValue, "dockLevel": CGWindowLevelForKey(.dockWindow), "toolbarHeight": StripLayout.toolbarHeight, "cardTop": StripLayout.toolbarHeight + StripLayout.cardTop, "cardSize": StripLayout.cardSize, "bottomInset": StripLayout.bottomInset, "scale": target.backingScaleFactor]
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]), options: .atomic) }
        }
    }
    @objc private func screenParametersChanged() { if window.isVisible { positionPanel(on: window.screen) } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showPanel()
        return true
    }
    @objc private func togglePanel() { if window.isVisible { dismissPanel() } else { showPanel() } }
    private func showPanel() {
        if !window.isVisible, let frontmost = NSWorkspace.shared.frontmostApplication, frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApplication = frontmost }
        positionPanel(); window.makeKeyAndOrderFront(nil); installOutsideClickMonitors()
    }
    private func dismissPanel() {
        window.orderOut(nil)
        if let monitor = globalMouseMonitor { NSEvent.removeMonitor(monitor); globalMouseMonitor = nil }
        if let monitor = localMouseMonitor { NSEvent.removeMonitor(monitor); localMouseMonitor = nil }
    }
    private func useItem(_ item: ClipItem) {
        store.copy(item)
        dismissPanel()
        // Return keyboard focus without activating over an outside click's destination.
        if let target = previousApplication, !target.isTerminated { target.activate() }
    }
    private func installOutsideClickMonitors() {
        guard globalMouseMonitor == nil, localMouseMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            // AppKit invokes event monitors on the main thread. Do not defer this until after the next click.
            MainActor.assumeIsolated {
                guard let self, self.window.isVisible else { return }
                self.dismissPanel()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.window.isVisible, self.menuTrackingDepth == 0,
                  self.window.attachedSheet == nil, let clicked = event.window,
                  clicked !== self.window, clicked.parent !== self.window,
                  self.window.childWindows?.contains(clicked) != true,
                  clicked.styleMask.contains(.titled) else { return event }
            self.dismissPanel()
            return event // Preserve the original click for the destination control.
        }
    }
    @objc private func menuBeganTracking() { menuTrackingDepth += 1 }
    @objc private func menuEndedTracking() { menuTrackingDepth = max(0, menuTrackingDepth - 1) }
    @objc private func activeApplicationChanged(_ notification: Notification) {
        if let recorder = settingsWindow?.firstResponder as? RecordingTextField { recorder.finishRecording() }
        guard window.isVisible, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        dismissPanel()
    }
    @objc private func activeSpaceChanged() { if window.isVisible { dismissPanel() } }
    @objc private func showAbout() { dismissPanel(); NSApp.activate(ignoringOtherApps: true); NSApp.orderFrontStandardAboutPanel(nil) }
    @objc private func showSettings() {
        dismissPanel()
        if let settingsWindow { settingsWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let newWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        newWindow.title = "龙虾剪贴板设置"; newWindow.center(); newWindow.contentView = NSHostingView(rootView: SettingsView(preferences: preferences)); newWindow.isReleasedWhenClosed = false; newWindow.delegate = self; settingsWindow = newWindow; newWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
    }
    func windowDidResignKey(_ notification: Notification) { finishShortcutRecording(in: notification) }
    func windowWillClose(_ notification: Notification) { finishShortcutRecording(in: notification) }
    private func finishShortcutRecording(in notification: Notification) {
        guard let changed = notification.object as? NSWindow, changed === settingsWindow else { return }
        (changed.firstResponder as? RecordingTextField)?.finishRecording()
    }
    private func installShortcutMonitors() {
        globalShortcut = GlobalShortcut { [weak self] in self?.togglePanel() }
        preferences.registerShortcut = { [weak self] keyCode, flags in self?.globalShortcut.register(keyCode: keyCode, modifiers: flags) ?? -1 }
        preferences.beginRecording = { [weak self] in self?.globalShortcut.suspend() }
        preferences.endRecording = { [weak self] in
            guard let self else { return }
            let status = self.globalShortcut.resume()
            if status != 0 { self.preferences.reportShortcutStatus(status) }
        }
        preferences.reportShortcutStatus(globalShortcut.register(keyCode: preferences.shortcutKeyCode, modifiers: NSEvent.ModifierFlags(rawValue: preferences.shortcutModifiers)))
        statusItem.button?.toolTip = "龙虾剪贴板 · \(preferences.shortcutText)"
        localShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if let recorder = NSApp.keyWindow?.firstResponder as? RecordingTextField, recorder.isRecording { return event }
            if event.keyCode == 53, self.window.isVisible, self.menuTrackingDepth == 0, self.window.attachedSheet == nil { self.dismissPanel(); return nil }
            return event
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        dismissPanel(); globalShortcut.suspend()
        if let monitor = localShortcutMonitor { NSEvent.removeMonitor(monitor) }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

@main
struct LobsterClipboardApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

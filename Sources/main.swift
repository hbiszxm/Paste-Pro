import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Combine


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
    @Published private(set) var iCloudSyncStatus = ICloudSyncStatus.preparing
    var registerShortcut: ((UInt16, NSEvent.ModifierFlags) -> Int32)?
    var beginRecording: (() -> Void)?
    var endRecording: (() -> Void)?
    var cloudSaveHandler: ((SettingsSyncDocument) -> Void)?
    private let key = "LobsterClipboard.Preferences"
    private var applyingCloudSettings = false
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
    func settingsSyncDocument(updatedAt: Date = Date()) -> SettingsSyncDocument {
        SettingsSyncDocument(
            updatedAt: updatedAt,
            launchOnLogin: launchOnLogin,
            showInMenuBar: showInMenuBar,
            soundEnabled: soundEnabled,
            pasteToActiveApp: pasteToActiveApp,
            plainTextOnly: plainTextOnly,
            shortcutKeyCode: shortcutKeyCode,
            shortcutModifiers: shortcutModifiers
        )
    }
    func applySettingsSyncDocument(_ document: SettingsSyncDocument) {
        guard document.schemaVersion == SettingsSyncDocument.currentSchemaVersion else {
            iCloudSyncStatus = .failed("设置文件版本过新")
            return
        }
        applyingCloudSettings = true
        launchOnLogin = document.launchOnLogin
        showInMenuBar = document.showInMenuBar
        soundEnabled = document.soundEnabled
        pasteToActiveApp = document.pasteToActiveApp
        plainTextOnly = document.plainTextOnly
        let modifiers = NSEvent.ModifierFlags(rawValue: document.shortcutModifiers).intersection([.command, .shift, .option, .control])
        if document.shortcutKeyCode != shortcutKeyCode || modifiers.rawValue != shortcutModifiers {
            let status = registerShortcut?(document.shortcutKeyCode, modifiers) ?? -1
            if status == 0 {
                shortcutKeyCode = document.shortcutKeyCode
                shortcutModifiers = modifiers.rawValue
                shortcutError = nil
            } else {
                reportShortcutStatus(status)
            }
        }
        applyingCloudSettings = false
        saveLocal()
    }
    func setICloudSyncStatus(_ status: ICloudSyncStatus) { iCloudSyncStatus = status }
    private func save() {
        guard !applyingCloudSettings else { return }
        saveLocal()
        cloudSaveHandler?(settingsSyncDocument())
    }
    private func saveLocal() {
        let saved = Saved(launchOnLogin: launchOnLogin, showInMenuBar: showInMenuBar, soundEnabled: soundEnabled, pasteToActiveApp: pasteToActiveApp, plainTextOnly: plainTextOnly, shortcutKeyCode: shortcutKeyCode, shortcutModifiers: shortcutModifiers)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) }
    }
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



enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "通用", shortcuts = "键盘快捷键"
    var id: String { rawValue }
}

enum SettingsLayout {
    static let contentSize = NSSize(width: 560, height: 400)
}

struct SettingsView: View {
    @ObservedObject var preferences: AppPreferences
    @State private var section: SettingsSection = .general
    var body: some View {
        VStack(spacing: 18) {
            Picker("设置分类", selection: $section) {
                ForEach(SettingsSection.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }.pickerStyle(.segmented).labelsHidden().controlSize(.regular).frame(width: 260)
            Group {
                if section == .general { GeneralSettings(preferences: preferences) }
                else { ShortcutSettings(preferences: preferences) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .font(.system(size: 13)).controlSize(.small).padding(20)
        .frame(width: SettingsLayout.contentSize.width, height: SettingsLayout.contentSize.height, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct GeneralSettings: View {
    @ObservedObject var preferences: AppPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("常规").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Label(preferences.iCloudSyncStatus.title, systemImage: preferences.iCloudSyncStatus.symbol)
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                SettingsGroup {
                    SettingsToggle("登录时打开", isOn: $preferences.launchOnLogin)
                    Divider()
                    SettingsToggle("显示在菜单栏上", isOn: $preferences.showInMenuBar)
                    Divider()
                    SettingsToggle("音效", isOn: $preferences.soundEnabled)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("粘贴项目").font(.system(size: 13, weight: .semibold))
                SettingsGroup {
                    SettingsToggle("到当前活动应用", isOn: $preferences.pasteToActiveApp)
                    Text("将选中内容粘贴到正在使用的应用，需在系统设置中允许辅助功能权限。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Divider()
                    SettingsToggle("始终以纯文本粘贴", isOn: $preferences.plainTextOnly)
                }
            }
        }.toggleStyle(.switch)
    }
}

struct ShortcutSettings: View {
    @ObservedObject var preferences: AppPreferences
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGroup {
                HStack {
                    Text("唤出 Paste Pro")
                    Spacer(minLength: 16)
                    ShortcutCaptureField(preferences: preferences).frame(width: 150, height: 30)
                }
                Divider()
                HStack {
                    Text("显示下一个剪贴板"); Spacer(minLength: 16)
                    Text("⌘ ]").foregroundStyle(.secondary).frame(width: 150, height: 26)
                }
                Divider()
                HStack {
                    Text("显示上一个剪贴板"); Spacer(minLength: 16)
                    Text("⌘ [").foregroundStyle(.secondary).frame(width: 150, height: 26)
                }
            }
            Text("点击输入框后按组合键；按 Esc 取消。默认 ⇧⌘V。")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = preferences.shortcutError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else {
                Label("全局快捷键已生效，可在其他应用中唤出。", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08)))
    }
}

private struct SettingsToggle: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; _isOn = isOn }
    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 16)
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch).accessibilityLabel(title)
        }.frame(height: 22)
    }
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
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); isEditable = false; isSelectable = false; isBezeled = true; bezelStyle = .roundedBezel; alignment = .center; font = .systemFont(ofSize: 14, weight: .medium); focusRingType = .default; setAccessibilityLabel("唤出快捷键，点击后按组合键，Escape 取消") }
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
    let clipActions = ClipboardActions()
    let panelPresentation = PanelPresentationState()
    private let iCloudSync = ICloudDocumentsSync()
    private var actionErrorObserver: AnyCancellable?
    private var menuBarVisibilityObserver: AnyCancellable?
    private var window: ClipboardPanel!
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem!
    private var globalShortcut: GlobalShortcut!
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private var menuTrackingDepth = 0
    private var previousApplication: NSRunningApplication?
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
        window = ClipboardPanel(contentRect: NSRect(x: 0, y: 0, width: 1440, height: StripLayout.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.title = "Paste Pro"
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
        window.contentView = NSHostingView(rootView: LibraryView(store: store, actions: clipActions, presentation: panelPresentation, openSettings: { [weak self] in self?.showSettings() }, openAbout: { [weak self] in self?.showAbout() }, dismiss: { [weak self] in self?.dismissPanel() }, execute: { [weak self] item, command in self?.perform(item, command: command) }).preferredColorScheme(.light))
        actionErrorObserver = clipActions.$errorMessage.compactMap { $0 }.sink { [weak self] message in
            DispatchQueue.main.async { self?.showActionError(message) }
        }
        positionPanel()
        NotificationCenter.default.addObserver(self, selector: #selector(screenParametersChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuBeganTracking), name: NSMenu.didBeginTrackingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(menuEndedTracking), name: NSMenu.didEndTrackingNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeApplicationChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceChanged), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let menuIcon = NSImage(contentsOf: iconURL) {
            menuIcon.size = NSSize(width: 18, height: 18)
            menuIcon.isTemplate = false
            statusItem.button?.image = menuIcon
        } else {
            statusItem.button?.image = NSImage(systemSymbolName: "clipboard.fill", accessibilityDescription: "Paste Pro")
        }
        statusItem.button?.setAccessibilityLabel("Paste Pro")
        let menu = NSMenu(); menu.addItem(withTitle: "显示 / 隐藏剪贴板", action: #selector(togglePanel), keyEquivalent: "o"); menu.addItem(withTitle: "关于 Paste Pro…", action: #selector(showAbout), keyEquivalent: ""); menu.addItem(withTitle: "设置…", action: #selector(showSettings), keyEquivalent: ","); menu.addItem(NSMenuItem.separator()); menu.addItem(withTitle: "退出 Paste Pro", action: #selector(quit), keyEquivalent: "q"); menu.items.forEach { $0.target = self }; statusItem.menu = menu
        menuBarVisibilityObserver = bindMenuBarVisibility(statusItem, to: preferences.$showInMenuBar)
        installShortcutMonitors()
        configureICloudSync()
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
    @objc private func togglePanel() {
        if let sheet = window.attachedSheet { window.orderFront(nil); sheet.makeKeyAndOrderFront(nil); return }
        if window.isVisible { dismissPanel() } else { showPanel() }
    }
    private func showPanel() {
        let isNewPresentation = !window.isVisible
        if isNewPresentation {
            clipActions.captureTarget()
            if let frontmost = NSWorkspace.shared.frontmostApplication, frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApplication = frontmost }
        }
        positionPanel()
        if isNewPresentation { panelPresentation.beginPresentation() }
        window.makeKeyAndOrderFront(nil); installOutsideClickMonitors()
    }
    private func dismissPanel() {
        window.orderOut(nil)
        if let monitor = globalMouseMonitor { NSEvent.removeMonitor(monitor); globalMouseMonitor = nil }
        if let monitor = localMouseMonitor { NSEvent.removeMonitor(monitor); localMouseMonitor = nil }
    }
    private func useItem(_ item: ClipItem) {
        guard store.copy(item) else { return }
        dismissPanel()
        // Return keyboard focus without activating over an outside click's destination.
        if let target = previousApplication, !target.isTerminated { target.activate() }
    }
    private func perform(_ item: ClipItem, command: ClipCommand) {
        switch command {
        case .copy: useItem(item)
        case .paste, .pastePlain:
            let plainText = command == .pastePlain || (item.kind == .text && preferences.plainTextOnly)
            clipActions.paste(item, plainText: plainText, copy: { self.store.copy(item, plainText: plainText, promote: true) }, dismiss: { self.dismissPanel() })
        case .preview:
            dismissPanel(); clipActions.preview(item)
        case .share:
            if let contentView = window.contentView { clipActions.share(item, relativeTo: contentView) }
        }
    }
    private func showActionError(_ message: String) {
        dismissPanel()
        let alert = NSAlert(); alert.messageText = "未能完成操作"; alert.informativeText = message
        if message.contains("辅助功能") {
            alert.addButton(withTitle: "打开辅助功能设置")
            alert.addButton(withTitle: "好")
        } else {
            alert.addButton(withTitle: "好")
        }
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if message.contains("辅助功能"), response == .alertFirstButtonReturn {
            AccessibilityPermission.openSettings()
        }
        clipActions.errorMessage = nil
    }
    private func installOutsideClickMonitors() {
        guard globalMouseMonitor == nil, localMouseMonitor == nil else { return }
        let mouseMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouseMask) { [weak self] _ in
            // AppKit invokes event monitors on the main thread. Do not defer this until after the next click.
            MainActor.assumeIsolated {
                guard let self, self.window.isVisible, self.window.attachedSheet == nil else { return }
                self.dismissPanel()
            }
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: mouseMask.union(.scrollWheel)) { [weak self] event in
            guard let self else { return event }
            if event.type == .scrollWheel,
               self.window.isVisible, self.window.attachedSheet == nil,
               HorizontalWheelSupport.redirectVerticalWheel(event, in: self.window) {
                return nil
            }
            guard self.window.isVisible, self.menuTrackingDepth == 0,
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
        guard window.isVisible, window.attachedSheet == nil, let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        dismissPanel()
    }
    @objc private func activeSpaceChanged() { if window.isVisible, window.attachedSheet == nil { dismissPanel() } }
    @objc private func showAbout() { dismissPanel(); NSApp.activate(ignoringOtherApps: true); NSApp.orderFrontStandardAboutPanel(nil) }
    @objc private func showSettings() {
        dismissPanel()
        if let settingsWindow { settingsWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let newWindow = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsLayout.contentSize), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        newWindow.title = "Paste Pro 设置"
        let host = NSHostingView(rootView: SettingsView(preferences: preferences))
        // This fixed-size utility window must not expand to NSHostingView's ideal size.
        host.sizingOptions = []
        newWindow.contentView = host
        newWindow.setContentSize(SettingsLayout.contentSize)
        newWindow.center()
        newWindow.isReleasedWhenClosed = false; newWindow.delegate = self; settingsWindow = newWindow
        newWindow.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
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
        statusItem.button?.toolTip = "Paste Pro · \(preferences.shortcutText)"
    }
    private func configureICloudSync() {
        let sync = iCloudSync
        store.cloudSaveHandler = { document in
            Task { await sync.saveFavorites(document) }
        }
        preferences.cloudSaveHandler = { document in
            Task { await sync.saveSettings(document) }
        }
        let initialFavorites = store.favoriteSyncDocument()
        let initialSettings = preferences.settingsSyncDocument()
        Task { [weak self, sync, initialFavorites, initialSettings] in
            await sync.start(
                initialFavorites: initialFavorites,
                initialSettings: initialSettings,
                onFavorites: { [weak self] document in
                    Task { @MainActor in _ = self?.store.applyFavoriteSyncDocument(document) }
                },
                onSettings: { [weak self] document in
                    Task { @MainActor in
                        self?.preferences.applySettingsSyncDocument(document)
                        if let self { self.statusItem.button?.toolTip = "Paste Pro · \(self.preferences.shortcutText)" }
                    }
                },
                onStatus: { [weak self] status in
                    Task { @MainActor in self?.preferences.setICloudSyncStatus(status) }
                }
            )
        }
    }
    func applicationWillTerminate(_ notification: Notification) {
        dismissPanel(); globalShortcut.suspend()
        Task { await iCloudSync.stop() }
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    @objc private func quit() { NSApp.terminate(nil) }
}

@main
struct PasteProApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

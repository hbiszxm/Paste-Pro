import AppKit
import SwiftUI

final class CategoryPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// Isolated visual fixture: never reads the user's clipboard history or preferences.
@MainActor
final class CategoryPreviewDelegate: NSObject, NSApplicationDelegate {
    var window: NSPanel!
    var store: ClipboardStore!
    let actions = ClipboardActions()
    func applicationDidFinishLaunching(_ notification: Notification) {
        let dataURL = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("category-preview-data/clips.json")
        store = ClipboardStore(storageURL: dataURL, monitorClipboard: false)
        if store.categories.isEmpty && store.items.isEmpty {
            let first = store.createCategory(name: "33")!
            _ = store.createCategory(name: "111", color: .purple)
            _ = store.createCategory(name: "11")
            let item = ClipItem(kind: .text, text: "分类功能验证\n右键 → 固定 → 选择分类", sourceBundleID: "com.apple.TextEdit")
            store.add(item); store.togglePin(item, to: first.id)
            store.add(ClipItem(kind: .text, text: "第二条验证内容\n可重命名、预览和固定到多个分类", sourceBundleID: "com.apple.TextEdit"))
        }
        window = CategoryPreviewPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.title = "龙虾分类验证"; window.hasShadow = false; window.isOpaque = false
        window.hidesOnDeactivate = false
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
        window.backgroundColor = .clear
        window.contentView = NSHostingView(rootView: LibraryView(store: store, actions: actions,
            openSettings: {}, openAbout: {}, dismiss: { [weak self] in self?.window.orderOut(nil) },
            execute: { [weak self] item, command in
                guard let self else { return }
                if command == .preview { self.actions.preview(item) }
            }).preferredColorScheme(.light))
        show()
    }
    func show() {
        guard let screen = NSScreen.main else { return }
        window.setFrame(NSRect(x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width, height: StripLayout.height), display: true)
        window.makeKeyAndOrderFront(nil)
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { show(); return true }
}

@main struct CategoryPreview {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let delegate = CategoryPreviewDelegate(); app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

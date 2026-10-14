import AppKit
import SwiftUI

/// Actions deliberately retain the app that was active before the clipboard opened.
/// A delayed paste is abandoned if that app, the clipboard, or the permission changes.
@MainActor
final class ClipboardActions: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var targetName = "当前应用"
    @Published var errorMessage: String?

    private var targetApplication: NSRunningApplication?
    private var pasteGeneration = 0
    private var previewWindow: NSWindow?
    private var sharingPicker: NSSharingServicePicker?

    func captureTarget() {
        pasteGeneration += 1
        guard let application = NSWorkspace.shared.frontmostApplication,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        targetApplication = application
        targetName = application.localizedName ?? "当前应用"
    }

    func paste(_ item: ClipItem, plainText: Bool, copy: () -> Bool, dismiss: () -> Void) {
        pasteGeneration += 1
        errorMessage = nil
        guard copy() else {
            errorMessage = "复制失败，未发送粘贴命令。请重新选择这条内容。"
            return
        }
        guard !plainText || item.kind == .text else {
            errorMessage = "图片和文件不能转换为纯文本。内容已复制，可在目标应用中手动粘贴。"
            return
        }
        if !AccessibilityPermission.isTrusted {
            switch AccessibilityPermission.requestOnce() {
            case .trusted:
                break
            case .prompted:
                // The native permission sheet is already visible and includes
                // its own System Settings action, so avoid covering it with a
                // second alert from Paste Pro.
                dismiss()
                return
            case .alreadyPrompted:
                errorMessage = "内容已复制，但 Paste Pro 尚未获得辅助功能权限。请在“系统设置 → 隐私与安全性 → 辅助功能”打开 Paste Pro，然后退出并重新打开 Paste Pro。"
                return
            }
        }
        guard let application = targetApplication, !application.isTerminated,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            errorMessage = "内容已复制，但原来的目标应用已不可用。请切换到需要粘贴的软件后按 ⌘V。"
            return
        }

        let generation = pasteGeneration
        let changeCount = NSPasteboard.general.changeCount
        let pid = application.processIdentifier
        dismiss()
        guard application.isActive || application.activate(options: [.activateAllWindows]) else {
            errorMessage = "内容已复制，但无法切换到“\(targetName)”。请自行切换后按 ⌘V。"
            return
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, self.pasteGeneration == generation else { return }
            guard !application.isTerminated,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
                self.errorMessage = "前台应用已经变化，已取消自动粘贴，避免粘贴到错误的软件。内容仍在系统剪贴板中。"
                return
            }
            guard NSPasteboard.general.changeCount == changeCount else {
                self.errorMessage = "系统剪贴板刚刚发生变化，已取消本次自动粘贴。请重新选择需要的内容。"
                return
            }
            guard AccessibilityPermission.isTrusted,
                  let source = CGEventSource(stateID: .privateState),
                  let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false) else {
                self.errorMessage = "无法发送粘贴命令。内容已复制，请在目标应用中按 ⌘V。"
                return
            }
            down.flags = .maskCommand
            up.flags = .maskCommand
            // Deliver to the captured process, never to an unrelated application.
            down.postToPid(pid)
            up.postToPid(pid)
        }
    }

    func restoreTarget() {
        guard let application = targetApplication, !application.isTerminated,
              application.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        if !application.isActive { application.activate(options: [.activateAllWindows]) }
    }

    func preview(_ item: ClipItem) {
        let window = previewWindow ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        let isNew = previewWindow == nil
        previewWindow = window
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 420, height: 300)
        window.title = item.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "快速查看 · \(item.kind.title)"

        if item.kind == .image, let data = item.imageData, let image = NSImage(data: data) {
            window.contentView = imagePreview(image)
        } else if item.kind == .file {
            window.contentView = filePreview(item)
        } else {
            window.contentView = textPreview(item.text)
        }
        if isNew { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func share(_ item: ClipItem, relativeTo view: NSView) {
        errorMessage = nil
        let items: [Any]
        switch item.kind {
        case .text:
            items = [item.text]
        case .image:
            guard let data = item.imageData, let image = NSImage(data: data) else {
                errorMessage = "这张图片的数据不可用，无法分享。"
                return
            }
            items = [image]
        case .file:
            let urls = fileURLs(item)
            guard !urls.isEmpty, urls.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
                errorMessage = "原文件已移动或删除，无法分享。"
                return
            }
            items = urls
        }
        guard view.window != nil else {
            errorMessage = "请先打开剪贴板面板，再选择分享。"
            return
        }
        let picker = NSSharingServicePicker(items: items)
        sharingPicker = picker
        // The user chooses and confirms the destination in the system sharing UI.
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .maxY)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === previewWindow {
            previewWindow = nil
            if NSApp.isActive && !NSApp.windows.contains(where: { $0 !== window && $0.isVisible && $0.styleMask.contains(.titled) }) {
                restoreTarget()
            }
        }
    }

    private func textPreview(_ text: String) -> NSView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 820, height: 580))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let textView = NSTextView(frame: scroll.contentView.bounds)
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = .systemFont(ofSize: 16)
        textView.textColor = .textColor
        textView.backgroundColor = .textBackgroundColor
        textView.textContainerInset = NSSize(width: 24, height: 22)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        textView.string = text
        scroll.documentView = textView
        return scroll
    }

    private func imagePreview(_ image: NSImage) -> NSView {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 820, height: 580))
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.allowsMagnification = true
        scroll.minMagnification = 0.25
        scroll.maxMagnification = 8
        scroll.backgroundColor = .underPageBackgroundColor
        let imageView = NSImageView(frame: NSRect(x: 0, y: 0, width: 820, height: 560))
        imageView.image = image
        imageView.imageAlignment = .alignCenter
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.setAccessibilityLabel("图片预览，可使用触控板双指缩放")
        scroll.documentView = imageView
        return scroll
    }

    private func fileURLs(_ item: ClipItem) -> [URL] {
        item.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
    }

    private func filePreview(_ item: ClipItem) -> NSView {
        let urls = fileURLs(item)
        if urls.count == 1, let url = urls.first,
           let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
           values.isRegularFile == true, (values.fileSize ?? Int.max) <= 20_000_000 {
            if let image = NSImage(contentsOf: url) { return imagePreview(image) }
            let textExtensions: Set<String> = ["txt", "md", "json", "csv", "log", "swift", "js", "ts", "css", "html", "xml", "yaml", "yml", "sh"]
            if (values.fileSize ?? Int.max) <= 2_000_000,
               textExtensions.contains(url.pathExtension.lowercased()),
               let text = try? String(contentsOf: url, encoding: .utf8) {
                return textPreview(text)
            }
        }
        let details = urls.map { url in
            let exists = FileManager.default.fileExists(atPath: url.path)
            return "\(url.lastPathComponent)\n\(url.path)\(exists ? "" : "\n（原文件已移动或删除）")"
        }.joined(separator: "\n\n")
        return textPreview("文件预览\n\n\(details)\n\n此格式暂不支持内容预览；文件本身没有被修改。")
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

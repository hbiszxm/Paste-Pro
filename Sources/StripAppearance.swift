import AppKit
import SwiftUI

// Measurements are in macOS points. The reference is a 2x screenshot.
enum StripLayout {
    static let toolbarHeight: CGFloat = 60
    static let cardTop: CGFloat = 8
    static let cardSize: CGFloat = 240
    static let cardGap: CGFloat = 24
    static let bottomInset: CGFloat = 24
    static let sourceIconSize: CGFloat = 36
    static let sourceIconSlotWidth: CGFloat = 56
    static let cardHeaderHeight: CGFloat = 52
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


struct SourceIcon: View {
    let bundleID: String?
    var body: some View {
        Group {
            if let bundleID, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "doc.on.clipboard.fill").font(.system(size: 24, weight: .regular))
            }
        }.frame(width: StripLayout.sourceIconSize, height: StripLayout.sourceIconSize)
    }
}

struct Checkerboard: View {
    var body: some View { Canvas { context, size in let block: CGFloat = 6; for x in stride(from: 0, to: size.width, by: block) { for y in stride(from: 0, to: size.height, by: block) { if (Int(x / block) + Int(y / block)).isMultiple(of: 2) { context.fill(Path(CGRect(x: x, y: y, width: block, height: block)), with: .color(Color.black.opacity(0.055))) } } } }.background(.white) }
}

import AppKit
import SwiftUI

@main
struct HorizontalWheelSupportTests {
    private static var checks = 0

    @MainActor
    static func main() {
        expect(HorizontalWheelSupport.horizontalDelta(verticalDelta: -1, precise: false) == 32,
               "mouse wheel down advances right")
        expect(HorizontalWheelSupport.horizontalDelta(verticalDelta: 1, precise: false) == -32,
               "mouse wheel up advances left")
        expect(HorizontalWheelSupport.horizontalDelta(verticalDelta: -7.5, precise: true) == 7.5,
               "precise trackpad deltas remain proportional")
        expect(HorizontalWheelSupport.clampedOffset(current: 100, delta: 32, minimum: 0, maximum: 500) == 132,
               "offset advances inside bounds")
        expect(HorizontalWheelSupport.clampedOffset(current: 490, delta: 32, minimum: 0, maximum: 500) == 500,
               "offset clamps at right edge")
        expect(HorizontalWheelSupport.clampedOffset(current: 5, delta: -32, minimum: 0, maximum: 500) == 0,
               "offset clamps at left edge")
        appKitScrollViewMoves()
        appKitScrollViewResetsForNewPresentation()
        print("PASS HorizontalWheelSupport: \(checks) checks")
    }

    @MainActor
    private static func appKitScrollViewResetsForNewPresentation() {
        let presentation = PanelPresentationState()
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: StripLayout.height),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: ResettableStrip(presentation: presentation))
        panel.contentView = host
        host.frame = panel.contentLayoutRect
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        guard let initial = horizontalScrollView(in: host) else {
            expect(false, "resettable horizontal scroll view is discoverable")
            return
        }
        initial.contentView.scroll(to: NSPoint(x: 420, y: initial.contentView.bounds.origin.y))
        initial.reflectScrolledClipView(initial.contentView)
        expect(initial.contentView.bounds.origin.x > 0, "test strip starts away from the latest card")

        presentation.beginPresentation()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        host.layoutSubtreeIfNeeded()
        guard let reset = horizontalScrollView(in: host) else {
            expect(false, "horizontal scroll view remains discoverable after reset")
            return
        }
        expect(reset.contentView.bounds.origin.x == 0,
               "new panel presentation returns the real horizontal scroll offset to the latest card")
    }

    private static func horizontalScrollView(in host: NSView) -> NSScrollView? {
        descendants(of: host).compactMap { $0 as? NSScrollView }
            .first { ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width }
    }

    @MainActor
    private static func appKitScrollViewMoves() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 800, height: StripLayout.height),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        let content = VStack(spacing: 0) {
            Color.clear.frame(height: StripLayout.toolbarHeight)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    ForEach(0..<10, id: \.self) { _ in Color.blue.frame(width: 240, height: 240) }
                }
            }
        }
        let host = NSHostingView(rootView: content)
        panel.contentView = host
        host.frame = panel.contentLayoutRect
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

        guard let scrollView = descendants(of: host).compactMap({ $0 as? NSScrollView })
            .first(where: { ($0.documentView?.bounds.width ?? 0) > $0.contentView.bounds.width }) else {
            expect(false, "SwiftUI horizontal scroll view is discoverable")
            return
        }
        let before = scrollView.contentView.bounds.origin.x
        expect(HorizontalWheelSupport.redirectVerticalWheel(verticalDelta: -1, precise: false,
                                                            locationInWindow: NSPoint(x: 200, y: 120),
                                                            in: panel),
               "vertical wheel is handled over the card strip")
        expect(scrollView.contentView.bounds.origin.x > before,
               "vertical wheel changes the real horizontal scroll offset")
        let afterCardScroll = scrollView.contentView.bounds.origin.x
        expect(!HorizontalWheelSupport.redirectVerticalWheel(verticalDelta: -1, precise: false,
                                                             locationInWindow: NSPoint(x: 200, y: 300),
                                                             in: panel),
               "wheel over the top toolbar is not redirected")
        expect(scrollView.contentView.bounds.origin.x == afterCardScroll,
               "toolbar wheel leaves the card offset unchanged")
    }

    private static func descendants(of root: NSView) -> [NSView] {
        root.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private static func expect(_ condition: @autoclosure () -> Bool, _ description: String,
                               file: StaticString = #file, line: UInt = #line) {
        checks += 1
        guard condition() else { fatalError("FAIL \(description)", file: file, line: line) }
    }
}

private struct ResettableStrip: View {
    @ObservedObject var presentation: PanelPresentationState

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 20) {
                ForEach(0..<10, id: \.self) { _ in Color.blue.frame(width: 240, height: 240) }
            }
        }
        .id(presentation.generation)
    }
}

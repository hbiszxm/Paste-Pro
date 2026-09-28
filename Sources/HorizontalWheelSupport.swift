import AppKit

enum HorizontalWheelSupport {
    /// Converts a conventional vertical mouse-wheel event into horizontal movement.
    /// Precise trackpad deltas remain one-to-one; stepped mouse wheels get a useful
    /// point distance so one notch visibly advances the timeline.
    static func horizontalDelta(verticalDelta: CGFloat, precise: Bool) -> CGFloat {
        -verticalDelta * (precise ? 1 : 32)
    }

    static func clampedOffset(current: CGFloat, delta: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        min(maximum, max(minimum, current + delta))
    }

    @MainActor
    static func redirectVerticalWheel(_ event: NSEvent, in panel: NSWindow) -> Bool {
        guard event.window === panel,
              abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
              abs(event.scrollingDeltaY) > 0 else { return false }

        return redirectVerticalWheel(verticalDelta: event.scrollingDeltaY,
                                     precise: event.hasPreciseScrollingDeltas,
                                     locationInWindow: event.locationInWindow, in: panel)
    }

    @MainActor
    static func redirectVerticalWheel(verticalDelta: CGFloat, precise: Bool,
                                      locationInWindow: NSPoint, in panel: NSWindow) -> Bool {
        guard abs(verticalDelta) > 0 else { return false }

        // AppKit window coordinates start at the bottom. The toolbar occupies the
        // top of this fixed-height panel; only redirect events over the card strip.
        guard locationInWindow.y < panel.contentLayoutRect.height - StripLayout.toolbarHeight,
              let root = panel.contentView,
              let hit = root.hitTest(root.convert(locationInWindow, from: nil)),
              let scrollView = horizontalScrollView(containing: hit) else { return false }

        let clipView = scrollView.contentView
        guard let documentView = scrollView.documentView else { return false }
        let minimum = documentView.bounds.minX
        let maximum = max(minimum, documentView.bounds.maxX - clipView.bounds.width)
        guard maximum > minimum else { return false }

        let delta = horizontalDelta(verticalDelta: verticalDelta, precise: precise)
        let next = clampedOffset(current: clipView.bounds.origin.x, delta: delta,
                                 minimum: minimum, maximum: maximum)
        guard next != clipView.bounds.origin.x else { return true }
        clipView.scroll(to: NSPoint(x: next, y: clipView.bounds.origin.y))
        scrollView.reflectScrolledClipView(clipView)
        return true
    }

    @MainActor
    private static func horizontalScrollView(containing view: NSView) -> NSScrollView? {
        var candidate: NSView? = view
        while let current = candidate {
            if let scrollView = current as? NSScrollView,
               let documentView = scrollView.documentView,
               documentView.bounds.width > scrollView.contentView.bounds.width {
                return scrollView
            }
            candidate = current.superview
        }
        return nil
    }
}

import AppKit
import Combine

@MainActor private final class VisibilityModel {
    @Published var visible: Bool
    init(_ visible: Bool) { self.visible = visible }
}

@main struct MenuBarVisibilityTests {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        var checks = 0
        func check(_ condition: @autoclosure () -> Bool, _ message: String) {
            guard condition() else { fatalError(message) }
            checks += 1
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let menu = NSMenu()
        menu.addItem(withTitle: "Visibility test", action: nil, keyEquivalent: "")
        item.menu = menu
        item.button?.toolTip = "Isolated visibility regression"
        let model = VisibilityModel(false)
        let observer = bindMenuBarVisibility(item, to: model.$visible)
        check(!item.isVisible, "Saved false must hide on initial subscription")
        model.visible = true
        check(item.isVisible, "Enable must show synchronously")
        model.visible = false
        check(!item.isVisible, "Disable must hide synchronously")
        model.visible = true
        check(item.isVisible, "Enable after hiding must restore")
        check(item.menu === menu, "Toggling must preserve the menu")
        check(item.button?.toolTip == "Isolated visibility regression", "Toggling must preserve the tooltip")
        model.visible = true
        check(item.isVisible, "Repeated enable is idempotent")
        observer.cancel()
        model.visible = false
        check(item.isVisible, "Cancelled binding must not keep observing")
        let restartObserver = bindMenuBarVisibility(item, to: model.$visible)
        check(!item.isVisible, "Rebinding must apply current saved false immediately")
        restartObserver.cancel()
        let enabled = VisibilityModel(true)
        let enabledObserver = bindMenuBarVisibility(item, to: enabled.$visible)
        check(item.isVisible, "Initial true must restore visibility")
        enabledObserver.cancel()
        item.isVisible = false
        print("PASS MenuBarVisibility: \(checks) checks; isolated status item, no production preferences or clipboard access")
    }
}

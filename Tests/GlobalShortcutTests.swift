import AppKit
import Carbon

// Standalone regression executable. No production AppDelegate, user defaults,
// clipboard, windows, or system keyboard events are involved.
@main
struct GlobalShortcutTests {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    static func main() {
        do {
            _ = NSApplication.shared
            try run()
            print("PASS: global registration, conflicts, transactional rebind, suspension/resume, Carbon dispatch, held-key suppression, cleanup")
        } catch {
            fputs("FAIL: \(error)\n", stderr)
            exit(1)
        }
    }

    private static func check(_ value: @autoclosure () throws -> Bool, _ message: String) throws {
        if try !value() { throw Failure(description: message) }
    }

    /// Delivers a Carbon notification only to THIS PROCESS's application target.
    /// This does not post a CGEvent/NSEvent or press a key in another application.
    @MainActor
    private static func deliver(_ kind: UInt32, id: UInt32) throws -> OSStatus {
        var event: EventRef?
        let creation = CreateEvent(nil, OSType(kEventClassKeyboard), kind, GetCurrentEventTime(), 0, &event)
        try check(creation == noErr, "Could not create local Carbon event: \(creation)")
        guard let event else { throw Failure(description: "Carbon returned no event") }
        defer { ReleaseEvent(event) }

        var identifier = EventHotKeyID(signature: 0x4C434C50, id: id)
        let parameter = SetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &identifier
        )
        try check(parameter == noErr, "Could not attach shortcut identifier: \(parameter)")
        return SendEventToEventTarget(event, GetApplicationEventTarget())
    }

    @MainActor
    private static func run() throws {
        let modifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        let keyA = UInt16(kVK_F18)
        let keyB = UInt16(kVK_F19)
        var firstPresses = 0
        var secondPresses = 0
        let first = GlobalShortcut { firstPresses += 1 }
        let second = GlobalShortcut { secondPresses += 1 }
        defer { first.suspend(); second.suspend() }

        let initial = first.register(keyCode: keyA, modifiers: modifiers)
        try check(initial == noErr, "Could not reserve test-only ⌃⌥⇧⌘F18: \(initial); existing registration was left intact")
        try check(first.isRegistered && first.activeKeyCode == keyA && first.activeModifiers == modifiers,
                  "Successful registration must expose the active binding")
        try check(first.register(keyCode: keyA, modifiers: modifiers) == noErr,
                  "Re-registering the current combination must succeed without a conflict")

        try check(second.register(keyCode: keyA, modifiers: modifiers) == OSStatus(eventHotKeyExistsErr),
                  "An occupied exclusive shortcut must report eventHotKeyExistsErr")
        try check(!second.isRegistered && second.lastRegistrationStatus == OSStatus(eventHotKeyExistsErr),
                  "A failed first registration must not look active")
        let secondary = second.register(keyCode: keyB, modifiers: modifiers)
        try check(secondary == noErr, "Could not reserve test-only ⌃⌥⇧⌘F19: \(secondary); existing registration was left intact")

        // IDs are per-process sequence numbers: first success=1, conflict=2,
        // second success=3. This executable has no other shortcut registrar.
        let pressed = UInt32(kEventHotKeyPressed)
        let released = UInt32(kEventHotKeyReleased)
        try check(try deliver(pressed, id: 1) == noErr, "First shortcut event was not handled")
        try check(try deliver(pressed, id: 1) == noErr, "Repeated shortcut event was not handled")
        try check(firstPresses == 1 && secondPresses == 0,
                  "Holding a shortcut must invoke only once and must not invoke another registration")
        try check(try deliver(released, id: 1) == noErr, "Shortcut release was not handled")
        try check(try deliver(pressed, id: 1) == noErr, "Next physical press was not handled")
        try check(firstPresses == 2, "Releasing the key must rearm the shortcut")
        try check(try deliver(pressed, id: 3) == noErr, "Second shortcut event was not handled")
        try check(firstPresses == 2 && secondPresses == 1,
                  "Distinct shortcut IDs must dispatch to their own callbacks")

        try check(first.register(keyCode: keyB, modifiers: modifiers) == OSStatus(eventHotKeyExistsErr),
                  "Rebinding to an occupied key must report a conflict")
        try check(first.isRegistered && first.activeKeyCode == keyA,
                  "Failed rebind must preserve the original active shortcut")
        try check(try deliver(released, id: 1) == noErr, "Old registration stopped handling events after failed rebind")
        try check(try deliver(pressed, id: 1) == noErr, "Old registration stopped receiving presses after failed rebind")
        try check(firstPresses == 3, "Original shortcut must still invoke after a failed rebind")

        first.suspend()
        try check(first.isSuspended && !first.isRegistered && first.activeKeyCode == nil,
                  "Recording suspension must release the active registration")
        _ = try deliver(pressed, id: 1)
        try check(firstPresses == 3, "Suspended registrations must ignore stale queued events")
        try check(first.resume() == noErr && first.isRegistered && !first.isSuspended,
                  "Cancelling a recording must restore its saved shortcut")
        first.suspend()
        try check(first.register(keyCode: keyA, modifiers: modifiers) == noErr,
                  "Recording the same combination must succeed after suspension")
        try check(first.isRegistered && !first.isSuspended,
                  "Successful recording must end suspension")
        try check(first.register(keyCode: keyA, modifiers: []) == OSStatus(paramErr),
                  "Unmodified keys must be rejected")
        try check(first.activeKeyCode == keyA, "An invalid combination must preserve the active binding")

        first.suspend()
        second.suspend()
        var cleanupProbe: GlobalShortcut? = GlobalShortcut(onPressed: {})
        try check(cleanupProbe?.register(keyCode: keyA, modifiers: modifiers) == noErr,
                  "Suspension must release the system registration")
        cleanupProbe = nil
        try check(first.resume() == noErr, "Deinitialization must release the system registration and handler")
    }
}

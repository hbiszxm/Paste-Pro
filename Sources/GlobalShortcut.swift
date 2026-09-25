import AppKit
import Carbon

/// A system-registered shortcut; unlike a global key monitor, this does not
/// depend on Accessibility or Input Monitoring permission.
@MainActor
final class GlobalShortcut {
    private struct Binding: Equatable {
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags

        var carbonModifiers: UInt32 {
            var value: UInt32 = 0
            if modifiers.contains(.command) { value |= UInt32(cmdKey) }
            if modifiers.contains(.shift) { value |= UInt32(shiftKey) }
            if modifiers.contains(.option) { value |= UInt32(optionKey) }
            if modifiers.contains(.control) { value |= UInt32(controlKey) }
            return value
        }
    }

    private static let signature: OSType = 0x4C434C50 // LCLP
    private static var nextID: UInt32 = 1
    private let onPressed: () -> Void
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var binding: Binding?
    private var registrationID: UInt32 = 0
    private var keyIsDown = false
    private var handlerStatus: OSStatus = noErr

    private(set) var isSuspended = false
    private(set) var lastRegistrationStatus: OSStatus = noErr
    var isRegistered: Bool { hotKey != nil }
    var activeKeyCode: UInt16? { isRegistered ? binding?.keyCode : nil }
    var activeModifiers: NSEvent.ModifierFlags? { isRegistered ? binding?.modifiers : nil }

    init(onPressed: @escaping () -> Void) {
        self.onPressed = onPressed
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                // Carbon's application event target dispatches on the main thread.
                return MainActor.assumeIsolated {
                    Unmanaged<GlobalShortcut>.fromOpaque(context).takeUnretainedValue().handle(event)
                }
            },
            eventTypes.count, &eventTypes,
            Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        lastRegistrationStatus = handlerStatus
    }

    /// Rebinds transactionally: a conflict leaves the previous active shortcut
    /// in place. Successful registration also ends recording suspension.
    @discardableResult
    func register(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> OSStatus {
        let normalized = modifiers.intersection([.command, .shift, .option, .control])
        let proposed = Binding(keyCode: keyCode, modifiers: normalized)
        guard handlerStatus == noErr else {
            lastRegistrationStatus = handlerStatus
            return handlerStatus
        }
        guard !normalized.isEmpty else {
            lastRegistrationStatus = OSStatus(paramErr)
            return lastRegistrationStatus
        }
        if proposed == binding, hotKey != nil {
            isSuspended = false
            lastRegistrationStatus = noErr
            return noErr
        }

        var candidate: EventHotKeyRef?
        let candidateID = Self.nextID
        Self.nextID &+= 1
        if Self.nextID == 0 { Self.nextID = 1 }
        // Nonexclusive registration can silently receive no events when an
        // exclusive registrant exists. Exclusive registration reports conflicts.
        let status = RegisterEventHotKey(
            UInt32(proposed.keyCode), proposed.carbonModifiers,
            EventHotKeyID(signature: Self.signature, id: candidateID),
            GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &candidate
        )
        lastRegistrationStatus = status
        guard status == noErr else { return status }
        guard let candidate else {
            lastRegistrationStatus = OSStatus(paramErr)
            return lastRegistrationStatus
        }

        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = candidate
        binding = proposed
        registrationID = candidateID
        keyIsDown = false
        isSuspended = false
        return noErr
    }

    /// Releases the chord while a shortcut recorder is accepting keystrokes.
    func suspend() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        keyIsDown = false
        isSuspended = true
    }

    @discardableResult
    func resume() -> OSStatus {
        guard let binding else {
            isSuspended = false
            return lastRegistrationStatus
        }
        return register(keyCode: binding.keyCode, modifiers: binding.modifiers)
    }

    private func handle(_ event: EventRef) -> OSStatus {
        var identifier = EventHotKeyID()
        let status = GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
        )
        guard status == noErr,
              identifier.signature == Self.signature,
              identifier.id == registrationID,
              hotKey != nil, !isSuspended else { return OSStatus(eventNotHandledErr) }

        switch GetEventKind(event) {
        case UInt32(kEventHotKeyPressed):
            // Carbon sends repeat presses if the user holds the chord. Only
            // the first press toggles the panel; release arms the next press.
            guard !keyIsDown else { return noErr }
            keyIsDown = true
            onPressed()
        case UInt32(kEventHotKeyReleased):
            keyIsDown = false
        default:
            return OSStatus(eventNotHandledErr)
        }
        return noErr
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

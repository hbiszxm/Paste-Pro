enum ClipCommand: Equatable {
    case copy, paste, pastePlain, preview, share
}

enum ClipInteractionPolicy {
    /// A double-click is the fastest path: copy the selected item, return to the
    /// application that was active before Paste Pro opened, and send Command-V.
    static let cardDoubleClickCommand = ClipCommand.paste
}

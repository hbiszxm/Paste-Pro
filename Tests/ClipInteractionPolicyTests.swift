import Foundation

@main
struct ClipInteractionPolicyTests {
    static func main() {
        precondition(ClipInteractionPolicy.cardDoubleClickCommand == .paste,
                     "Double-click must paste into the captured foreground app")
        precondition(ClipInteractionPolicy.cardDoubleClickCommand != .copy,
                     "Double-click must not stop after only copying")
        print("PASS ClipInteractionPolicy: double-click dispatches direct paste")
    }
}

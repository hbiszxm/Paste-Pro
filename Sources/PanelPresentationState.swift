import Combine

@MainActor
final class PanelPresentationState: ObservableObject {
    @Published private(set) var generation = 0

    func beginPresentation() {
        generation &+= 1
    }
}

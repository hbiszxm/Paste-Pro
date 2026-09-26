import AppKit
import Combine

/// Applies the saved initial value and later changes to the same retained item.
/// Hiding the icon does not remove its menu or disable global shortcuts.
@MainActor
func bindMenuBarVisibility(_ item: NSStatusItem, to visibility: Published<Bool>.Publisher) -> AnyCancellable {
    visibility.removeDuplicates().sink { [weak item] visible in
        // @Published emits before storage changes, so use the emitted value.
        item?.isVisible = visible
    }
}

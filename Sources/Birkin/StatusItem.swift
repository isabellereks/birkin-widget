import AppKit
import Combine
import SwiftUI

/// The menu bar icon: a tiny Birkin and how many things are inside.
/// Clicking it opens the picker in a popover.
@MainActor
final class StatusItemController: NSObject {
    private let model: BagModel
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private var cancellables: Set<AnyCancellable> = []

    init(model: BagModel) {
        self.model = model
        // Put the icon on the far right, next to Control Center, the first time.
        // After that, wherever the user ⌘-drags it is remembered by macOS.
        let placedKey = "placedNextToControlCenter"
        if !UserDefaults.standard.bool(forKey: placedKey) {
            UserDefaults.standard.set(0, forKey: "NSStatusItem Preferred Position BirkinStatusItem")
            UserDefaults.standard.set(true, forKey: placedKey)
        }
        super.init()
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.autosaveName = "BirkinStatusItem"
        item.isVisible = true
        if let button = item.button {
            button.image = MenuBarIcon.image
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(toggle)
            button.toolTip = "Birkin"
        }
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: StudioView(model: model, floating: false).padding(14)
        )

        model.$items
            .map(\.count)
            .removeDuplicates()
            .sink { [weak self] count in
                self?.item.button?.title = count > 0 ? " \(count.formatted())" : ""
            }
            .store(in: &cancellables)

        // macOS hides overflowing icons behind the notch without telling apps.
        // Check once things have laid out, and again when screens change.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkVisibility() }
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.checkVisibility() }
            .store(in: &cancellables)
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func checkVisibility() {
        guard let window = item.button?.window, let screen = window.screen ?? NSScreen.main else {
            model.menuBarIconHidden = true
            return
        }
        let frame = window.frame
        var hidden = !window.occlusionState.contains(.visible) || !screen.frame.intersects(frame)
        // On notched displays, icons pushed into the notch gap can't be seen.
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            let notch = NSRect(x: left.maxX, y: left.minY, width: right.minX - left.maxX, height: left.height)
            if frame.midX > notch.minX && frame.midX < notch.maxX { hidden = true }
        }
        model.menuBarIconHidden = hidden
    }
}

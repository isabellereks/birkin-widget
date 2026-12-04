import AppKit
import SwiftUI

@main
struct BirkinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            StudioView(model: delegate.model, floating: false)
                .padding(14)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = BagModel()
    private var controller: BagController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Snapshot.runIfRequested(model: model) {
            NSApp.terminate(nil)
            return
        }
        let controller = BagController(model: model)
        controller.show()
        self.controller = controller
    }
}

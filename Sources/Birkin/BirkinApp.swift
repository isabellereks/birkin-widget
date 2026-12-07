import AppKit
import SwiftUI

@main
struct BirkinApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        // Everything lives in the floating bag and the status item.
        Settings { EmptyView() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = BagModel()
    private var controller: BagController?
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        if Exporter.runIfRequested() || Snapshot.runIfRequested(model: model) {
            NSApp.terminate(nil)
            return
        }
        let controller = BagController(model: model)
        controller.show()
        self.controller = controller
        statusItem = StatusItemController(model: model)
        model.updater.start()
        Textures.prewarm()
        CharmMeshes.prewarm(first: model.charm)
    }
}

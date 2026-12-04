import ServiceManagement

/// "Open at login", via the system login items list.
enum LoginItem {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Returns whether it ended up enabled.
    @discardableResult
    static func set(_ enabled: Bool) -> Bool {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Birkin: couldn't change login item: \(error.localizedDescription)")
        }
        return isEnabled
    }
}

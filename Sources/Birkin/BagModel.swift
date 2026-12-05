import AppKit
import Combine

@MainActor
final class BagModel: ObservableObject {
    @Published var leather: Leather {
        didSet {
            defaults.set(leather.id, forKey: Keys.leather)
            if leather != oldValue { tint = Self.loadTint(leather.id, defaults) }
        }
    }
    /// Hue and intensity tweaks, remembered per colour.
    @Published var tint: Tint { didSet { scheduleTintSave() } }
    private var tintSave: DispatchWorkItem?

    /// Saved once the sliders pause, not on every tick of a drag.
    private func scheduleTintSave() {
        tintSave?.cancel()
        let id = leather.id, value = tint, defaults = defaults
        let work = DispatchWorkItem {
            var all = defaults.dictionary(forKey: Keys.tints) as? [String: [Double]] ?? [:]
            all[id] = value == .none ? nil : [value.hue, value.intensity]
            defaults.set(all, forKey: Keys.tints)
        }
        tintSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
    /// The colour actually painted on the bag.
    var bagColor: NSColor { tint.apply(to: leather.color) }

    private static func loadTint(_ id: String, _ defaults: UserDefaults) -> Tint {
        guard let v = (defaults.dictionary(forKey: Keys.tints) as? [String: [Double]])?[id], v.count == 2 else { return .none }
        return Tint(hue: v[0], intensity: v[1])
    }
    @Published var charm: Charm { didSet { defaults.set(charm.rawValue, forKey: Keys.charm) } }
    @Published var style: BagStyle { didSet { defaults.set(style.rawValue, forKey: Keys.style) } }
    @Published var texture: LeatherTexture { didSet { defaults.set(texture.rawValue, forKey: Keys.texture) } }
    @Published var hardware: Hardware { didSet { defaults.set(hardware.rawValue, forKey: Keys.hardware) } }
    @Published var stitching: Stitching { didSet { defaults.set(stitching.rawValue, forKey: Keys.stitching) } }
    @Published var scale: Double { didSet { defaults.set(scale, forKey: Keys.scale) } }
    @Published var launchAtLogin: Bool = LoginItem.isEnabled {
        didSet { if launchAtLogin != LoginItem.isEnabled { launchAtLogin = LoginItem.set(launchAtLogin) } }
    }
    @Published var idleFloat: Bool { didSet { defaults.set(idleFloat, forKey: Keys.idleFloat) } }
    @Published var alwaysOnTop: Bool { didSet { defaults.set(alwaysOnTop, forKey: Keys.onTop) } }
    /// Arrives in its dust bag on first launch.
    @Published var inDustBag: Bool { didSet { defaults.set(inDustBag, forKey: Keys.dustBag) } }
    /// True when the menu bar is too full and macOS hid our icon behind the notch.
    @Published var menuBarIconHidden = false
    @Published private(set) var items: [BagItem] = []

    let store = BagStore()
    let updater = Updater()
    var onBringHere: (() -> Void)?

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let leather = "leather"
        static let tints = "tints"
        static let style = "style"
        static let charm = "charm"
        static let texture = "texture"
        static let hardware = "hardware"
        static let stitching = "stitching"
        static let scale = "scale"
        static let idleFloat = "idleFloat"
        static let onTop = "alwaysOnTop"
        static let dustBag = "inDustBag"
    }

    init() {
        leather = Leather.with(id: defaults.string(forKey: Keys.leather))
        tint = Self.loadTint(Leather.with(id: defaults.string(forKey: Keys.leather)).id, defaults)
        charm = Charm.with(id: defaults.string(forKey: Keys.charm))
        style = BagStyle.with(id: defaults.string(forKey: Keys.style))
        texture = LeatherTexture(rawValue: defaults.string(forKey: Keys.texture) ?? "") ?? .togo
        hardware = Hardware(rawValue: defaults.string(forKey: Keys.hardware) ?? "") ?? .gold
        stitching = Stitching(rawValue: defaults.string(forKey: Keys.stitching) ?? "") ?? .toneOnTone
        scale = BagScale.clamp(defaults.object(forKey: Keys.scale) as? Double ?? BagScale.default)
        idleFloat = defaults.object(forKey: Keys.idleFloat) as? Bool ?? true
        alwaysOnTop = defaults.object(forKey: Keys.onTop) as? Bool ?? false
        inDustBag = defaults.object(forKey: Keys.dustBag) as? Bool ?? true
        items = store.items
    }

    var countLabel: String {
        switch items.count {
        case 0: "Empty"
        case 1: "1 thing inside"
        default: "\(items.count.formatted()) things inside"
        }
    }

    @discardableResult
    func add(_ urls: [URL], copy: Bool) -> [BagItem] {
        let result = store.add(urls, copy: copy)
        items = store.items
        if !result.errors.isEmpty { present(result.errors, verb: "put in the bag") }
        return result.added
    }

    func takeOut(_ item: BagItem) {
        do { try store.takeOut(item) } catch { present([error], verb: "take out") }
        items = store.items
    }

    func takeOutAll() {
        let errors = store.takeOutAll()
        items = store.items
        if !errors.isEmpty { present(errors, verb: "take out") }
    }

    func openBag() {
        NSWorkspace.shared.open(store.folder)
    }

    func reveal(_ item: BagItem) {
        NSWorkspace.shared.activateFileViewerSelecting([store.url(for: item)])
    }

    func icon(for item: BagItem) -> NSImage {
        NSWorkspace.shared.icon(forFile: store.url(for: item).path)
    }

    private func present(_ errors: [Error], verb: String) {
        let alert = NSAlert()
        alert.messageText = errors.count == 1
            ? "Couldn’t \(verb) one item"
            : "Couldn’t \(verb) \(errors.count) items"
        alert.informativeText = errors.prefix(3).map(\.localizedDescription).joined(separator: "\n")
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}

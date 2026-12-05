import AppKit
import SwiftUI
import simd

/// The picker: colour, leather and hardware, plus what's inside.
/// Kept deliberately small so it reads like a native widget.
struct StudioView: View {
    @ObservedObject var model: BagModel
    /// The floating card next to the bag draws its own background;
    /// the menu bar version also shows settings.
    var floating = true
    @State private var showMore: Bool

    init(model: BagModel, floating: Bool = true, expanded: Bool = false) {
        self.model = model
        self.floating = floating
        _showMore = State(initialValue: expanded)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            section("Colour") { colors }
            section("Leather") { textures }
            section("Hardware") {
                Picker("", selection: binding(\.hardware)) {
                    ForEach(Hardware.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            if floating {
                Button { withAnimation(.snappy(duration: 0.25)) { showMore.toggle() } } label: {
                    HStack(spacing: 4) {
                        Text("Settings")
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(showMore ? 180 : 0))
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if !floating || showMore { settings }
        }
        .padding(18)
        .frame(width: 272)
        .background {
            if floating {
                Glass(material: .popover)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.16), radius: 18, y: 8)
            }
        }
        .padding(floating ? 20 : 0)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.leather.name)
                    .font(.system(size: 15, weight: .semibold))
                    .contentTransition(.interpolate)
                Text("\(model.texture.name) · \(model.hardware.name)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(action: model.openBag) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(model.items.count.formatted())
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText(value: Double(model.items.count)))
                    Text("inside")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            .help("Open the bag in Finder")
        }
        .animation(.snappy(duration: 0.25), value: model.items.count)
        .animation(.snappy(duration: 0.25), value: model.leather)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
    }

    /// Evenly spaced across the card's width.
    private func grid(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 0), count: count)
    }

    private var colors: some View {
        LazyVGrid(columns: grid(7), spacing: 10) {
            ForEach(Leather.all) { leather in
                Dot(selected: leather == model.leather) {
                    Circle().fill(Color(nsColor: leather.color))
                }
                .onTapGesture { select { model.leather = leather } }
                .help(leather.name)
            }
        }
    }

    private var textures: some View {
        VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: grid(LeatherTexture.allCases.count), spacing: 0) {
                ForEach(LeatherTexture.allCases) { texture in
                    Dot(selected: texture == model.texture) {
                        Image(nsImage: TexturePreview.image(texture, color: model.leather.color))
                            .resizable()
                            .interpolation(.high)
                            .clipShape(Circle())
                    }
                    .onTapGesture { select { model.texture = texture } }
                    .help("\(texture.name) — \(texture.subtitle)")
                }
            }
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            row("Size") {
                Slider(value: $model.scale, in: BagScale.range)
                    .frame(width: 120)
                    .help("You can also pinch the bag, or ⌥-scroll over it")
            }
            row("In dust bag") { Toggle("", isOn: $model.inDustBag).labelsHidden() }
            row("Float gently") { Toggle("", isOn: $model.idleFloat).labelsHidden() }
            row("Stay above windows") { Toggle("", isOn: $model.alwaysOnTop).labelsHidden() }
            row("Open at login") { Toggle("", isOn: $model.launchAtLogin).labelsHidden() }
            UpdateRow(updater: model.updater)
            Divider().padding(.vertical, 8)
            HStack(spacing: 14) {
                Button("Bring Here") { model.onBringHere?() }
                Button("Empty Bag") { model.takeOutAll() }
                    .disabled(model.items.isEmpty)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
    }

    private func row<Control: View>(_ title: String, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            Text(title).font(.system(size: 12))
            Spacer()
            control()
        }
        .frame(height: 28)
    }

    private func binding<V>(_ keyPath: ReferenceWritableKeyPath<BagModel, V>) -> Binding<V> {
        Binding(get: { model[keyPath: keyPath] }, set: { v in select { model[keyPath: keyPath] = v } })
    }

    private func select(_ change: () -> Void) {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(.snappy(duration: 0.22)) { change() }
    }
}

/// Version, and an update button when a newer release is out.
private struct UpdateRow: View {
    @ObservedObject var updater: Updater

    var body: some View {
        HStack {
            Text("Version \(updater.currentVersion)").font(.system(size: 12))
            Spacer()
            switch updater.state {
            case .available(let version):
                Button("Update to \(version)") { updater.install() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            case .installing:
                ProgressView().controlSize(.small)
                Text("Updating…").font(.system(size: 11)).foregroundStyle(.secondary)
            case .checking:
                ProgressView().controlSize(.small)
            case .upToDate:
                Button("Up to date") { updater.check() }
                    .buttonStyle(.borderless).font(.system(size: 11)).foregroundStyle(.secondary)
            case .failed:
                Button("Retry") { updater.check() }
                    .buttonStyle(.borderless).font(.system(size: 11))
            case .idle:
                Button("Check for Updates") { updater.check() }
                    .buttonStyle(.borderless).font(.system(size: 11))
            }
        }
        .frame(height: 28)
    }
}

/// A 24pt circle with a thin ring when selected, like the system accent colour picker.
private struct Dot<Fill: View>: View {
    let selected: Bool
    @ViewBuilder var fill: Fill

    var body: some View {
        fill
            .frame(width: 24, height: 24)
            .overlay(Circle().strokeBorder(.black.opacity(0.1), lineWidth: 0.5))
            .padding(selected ? 3 : 0)
            .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.6 : 0), lineWidth: 1.5))
            .frame(width: 24, height: 24)
            .contentShape(Circle())
            .animation(.snappy(duration: 0.2), value: selected)
    }
}

// MARK: - Texture previews

/// Small lit swatches of each leather, shaded from its normal map.
@MainActor
enum TexturePreview {
    private static var cache: [String: NSImage] = [:]

    static func image(_ texture: LeatherTexture, color: NSColor) -> NSImage {
        let key = "\(texture.rawValue)-\(color.description)"
        if let hit = cache[key] { return hit }

        let normal = Textures.normalMap(for: texture)
        let size = 96
        var src = [UInt8](repeating: 0, count: 256 * 256 * 4)
        if let ctx = CGContext(data: &src, width: 256, height: 256, bitsPerComponent: 8, bytesPerRow: 256 * 4,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) {
            ctx.draw(normal, in: CGRect(x: 0, y: 0, width: 256, height: 256))
        }
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let base = SIMD3<Double>(Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent))
        let light = simd_normalize(SIMD3<Double>(-0.45, 0.55, 0.7))
        let half = simd_normalize(light + SIMD3(0, 0, 1))
        let gloss = 1 - Double(texture.roughness)
        let bump = Double(texture.normalIntensity)
        var out = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let i = (y * 256 + x) * 4
                var n = SIMD3<Double>(Double(src[i]) / 127.5 - 1, Double(src[i + 1]) / 127.5 - 1, Double(src[i + 2]) / 127.5 - 1)
                n = simd_normalize(SIMD3(n.x * bump, n.y * bump, n.z))
                // Soft falloff across the swatch so it reads as a curved piece of leather.
                let fx = Double(x) / Double(size) - 0.35, fy = Double(y) / Double(size) - 0.3
                let vignette = 1 - 0.35 * (fx * fx + fy * fy)
                let diffuse = 0.45 + 0.6 * max(0, simd_dot(n, light))
                let spec = pow(max(0, simd_dot(n, half)), 8 + gloss * 60) * (0.1 + gloss * 0.6)
                let c = base * diffuse * vignette + SIMD3(repeating: spec)
                let o = (y * size + x) * 4
                out[o] = UInt8(max(0, min(255, c.x * 255)))
                out[o + 1] = UInt8(max(0, min(255, c.y * 255)))
                out[o + 2] = UInt8(max(0, min(255, c.z * 255)))
            }
        }
        let provider = CGDataProvider(data: Data(out) as CFData)!
        let cg = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!,
                         bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                         provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        let image = NSImage(cgImage: cg, size: NSSize(width: size, height: size))
        cache[key] = image
        return image
    }
}

// MARK: - Floating panel

final class StudioPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Shows the studio in a floating glass card next to the bag.
@MainActor
final class StudioPanelController {
    private let model: BagModel
    private var panel: StudioPanel?
    private var monitors: [Any] = []

    init(model: BagModel) {
        self.model = model
    }

    var isOpen: Bool { panel?.isVisible == true }

    func toggle(near bagFrame: NSRect, expanded: Bool = false) {
        isOpen ? close() : open(near: bagFrame, expanded: expanded)
    }

    func open(near bagFrame: NSRect, expanded: Bool = false) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // Fresh content each time, so it opens collapsed or with settings showing.
        let host = NSHostingView(rootView: StudioView(model: model, floating: true, expanded: expanded))
        host.wantsLayer = true
        panel.contentView = host
        let size = panel.contentView?.fittingSize ?? NSSize(width: 304, height: 280)
        let screen = NSScreen.screens.first { $0.frame.intersects(bagFrame) } ?? NSScreen.main ?? NSScreen.screens[0]
        let vf = screen.visibleFrame
        var x = bagFrame.maxX - bagFrame.width * 0.18
        if x + size.width > vf.maxX { x = bagFrame.minX + bagFrame.width * 0.18 - size.width }
        var y = bagFrame.midY - size.height / 2
        x = min(max(x, vf.minX), vf.maxX - size.width)
        y = min(max(y, vf.minY), vf.maxY - size.height)
        panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        panel.makeKey()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
        if let layer = panel.contentView?.layer {
            let pop = CASpringAnimation(keyPath: "transform.scale")
            pop.fromValue = 0.94
            pop.toValue = 1
            pop.damping = 16
            pop.stiffness = 260
            pop.duration = pop.settlingDuration
            layer.add(pop, forKey: "pop")
        }
        installDismissMonitors()
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        removeMonitors()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    private func makePanel() -> StudioPanel {
        let panel = StudioPanel(
            contentRect: NSRect(x: 0, y: 0, width: 304, height: 280),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: StudioView(model: model, floating: true))
        host.wantsLayer = true
        panel.contentView = host
        return panel
    }

    private func installDismissMonitors() {
        removeMonitors()
        if let m = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: [.keyDown], handler: { [weak self] event in
            if event.keyCode == 53 {  // Esc
                MainActor.assumeIsolated { self?.close() }
                return nil
            }
            return event
        }) {
            monitors.append(m)
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }
}

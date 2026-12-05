import AppKit
import SceneKit
import simd

/// Little keychain friends that hang off the bag and swing on their own.
/// All original characters: soft vinyl figures and a fur pompom, each on a
/// split ring and a short chain.
enum Charm: String, CaseIterable, Identifiable {
    case none, mochi, frog, cloud, pom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .none: "No keychain"
        case .mochi: "Mochi"
        case .frog: "Frog"
        case .cloud: "Cloud"
        case .pom: "Pompom"
        }
    }

    static func with(id: String?) -> Charm { Charm(rawValue: id ?? "") ?? .none }
}

/// Where a keychain clips on, in bag space (before the bag's display scale).
struct CharmMount {
    var position: SIMD3<Float>
    /// 0 = on the front (it leans out over the panel); -1 / +1 = on the
    /// left / right side (it can swing outwards but not into the bag).
    var side: Float = 0
    /// How far it leans away from the bag when hanging still (radians).
    var lean: Float = 0.3
}

@MainActor
enum CharmBuilder {
    /// The whole keychain, hanging straight down from the origin (the split ring).
    /// `metal` is the bag's hardware, so the ring and chain match it.
    /// `fur` gets the bag's colour for the pompom.
    static func make(_ charm: Charm, metal: SCNMaterial, fur: SCNMaterial) -> SCNNode? {
        guard charm != .none else { return nil }
        let root = SCNNode()

        // Split ring and a short chain of three links.
        let ring = SCNTorus(ringRadius: 0.011, pipeRadius: 0.0018)
        ring.ringSegmentCount = 32
        ring.pipeSegmentCount = 8
        ring.materials = [metal]
        let ringNode = SCNNode(geometry: ring)
        ringNode.simdEulerAngles = [.pi / 2, 0, 0]
        ringNode.simdPosition = [0, -0.009, 0]
        root.addChildNode(ringNode)
        let link = SCNTorus(ringRadius: 0.0055, pipeRadius: 0.0014)
        link.ringSegmentCount = 20
        link.pipeSegmentCount = 6
        link.materials = [metal]
        for i in 0..<5 {
            let l = SCNNode(geometry: link)
            l.simdScale = [1, 1, 1.5]
            l.simdEulerAngles = [.pi / 2, Float(i % 2) * .pi / 2, 0]
            l.simdPosition = [0, -0.024 - Float(i) * 0.0125, 0]
            root.addChildNode(l)
        }
        // Little screw eye going into the figure.
        let eye = SCNCylinder(radius: 0.0022, height: 0.008)
        eye.materials = [metal]
        let eyeNode = SCNNode(geometry: eye)
        eyeNode.simdPosition = [0, -0.085, 0]
        root.addChildNode(eyeNode)

        let figure = SCNNode()
        figure.simdPosition = [0, -0.089, 0]
        // About 7 cm tall, like a real blind-box keychain.
        figure.simdScale = SIMD3(repeating: 1.75)
        root.addChildNode(figure)
        switch charm {
        case .none: break
        case .mochi: mochi(figure)
        case .frog: frog(figure)
        case .cloud: cloud(figure)
        case .pom: pom(figure, fur: fur)
        }
        root.enumerateHierarchy { node, _ in node.castsShadow = true }
        return root
    }

    // MARK: Materials

    private static func vinyl(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, roughness: Double = 0.42) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        m.roughness.contents = NSNumber(value: roughness)
        m.metalness.contents = NSNumber(value: 0)
        // Soft-touch vinyl: a faint sheen, never plasticky.
        m.clearCoat.contents = NSNumber(value: 0.15)
        m.clearCoatRoughness.contents = NSNumber(value: 0.35)
        return m
    }

    private static let ink = vinyl(0.07, 0.06, 0.07, roughness: 0.25)
    private static let blush = vinyl(0.98, 0.62, 0.66, roughness: 0.6)

    private static func sphere(_ r: CGFloat, _ m: SCNMaterial, at p: SIMD3<Float>,
                               scale: SIMD3<Float> = [1, 1, 1], in parent: SCNNode) {
        let s = SCNSphere(radius: r)
        s.segmentCount = 36
        s.materials = [m]
        let n = SCNNode(geometry: s)
        n.simdPosition = p
        n.simdScale = scale
        parent.addChildNode(n)
    }

    /// Two dot eyes and rosy cheeks on a face whose front is at depth `z`.
    private static func face(_ parent: SCNNode, y: Float, z: Float, spread: Float, cheeks: Bool = true) {
        for sx: Float in [-1, 1] {
            sphere(0.0042, ink, at: [sx * spread, y, z], scale: [1, 1.2, 0.6], in: parent)
            // A tiny catch-light in each eye.
            sphere(0.0012, vinyl(1, 1, 1, roughness: 0.2), at: [sx * spread - 0.0012, y + 0.0016, z + 0.0026], in: parent)
            if cheeks {
                sphere(0.0075, blush, at: [sx * (spread + 0.011), y - 0.009, z - 0.0016], scale: [1, 0.6, 0.25], in: parent)
            }
        }
    }

    /// A small smile: a thin crescent.
    private static func smile(_ parent: SCNNode, y: Float, z: Float, width: CGFloat = 0.009) {
        let path = NSBezierPath()
        path.appendArc(withCenter: .zero, radius: width, startAngle: 200, endAngle: 340)
        path.appendArc(withCenter: CGPoint(x: 0, y: width * 0.25), radius: width * 0.85, startAngle: 340, endAngle: 200, clockwise: true)
        path.close()
        let shape = SCNShape(path: path, extrusionDepth: 0.0012)
        shape.materials = [ink]
        let n = SCNNode(geometry: shape)
        n.simdPosition = [0, y, z]
        parent.addChildNode(n)
    }

    // MARK: Characters

    /// A squishy rice-cake blob with a sprout on top.
    private static func mochi(_ f: SCNNode) {
        let body = vinyl(0.97, 0.95, 0.91, roughness: 0.55)
        sphere(0.046, body, at: [0, -0.038, 0], scale: [1.18, 0.86, 1], in: f)
        face(f, y: -0.036, z: 0.0455, spread: 0.014)
        smile(f, y: -0.046, z: 0.045, width: 0.006)
        // Sprout: a stem and two leaves.
        let green = vinyl(0.45, 0.72, 0.36, roughness: 0.5)
        let stem = SCNCylinder(radius: 0.0022, height: 0.012)
        stem.materials = [green]
        let stemNode = SCNNode(geometry: stem)
        stemNode.simdPosition = [0.006, 0.0, 0]
        f.addChildNode(stemNode)
        for sx: Float in [-1, 1] {
            let leaf = SCNSphere(radius: 0.009)
            leaf.segmentCount = 24
            leaf.materials = [green]
            let n = SCNNode(geometry: leaf)
            n.simdScale = [1, 0.45, 0.6]
            n.simdPosition = [0.006 + sx * 0.008, 0.006, 0]
            n.simdEulerAngles = [0, 0, sx * 0.5]
            f.addChildNode(n)
        }
    }

    /// A round little frog with bulging eyes.
    private static func frog(_ f: SCNNode) {
        let skin = vinyl(0.42, 0.68, 0.38)
        let belly = vinyl(0.86, 0.92, 0.66, roughness: 0.5)
        sphere(0.044, skin, at: [0, -0.042, 0], scale: [1.22, 0.82, 0.95], in: f)
        sphere(0.03, belly, at: [0, -0.05, 0.022], scale: [1.2, 0.8, 0.55], in: f)
        for sx: Float in [-1, 1] {
            // Eye bumps on top, with white eyeballs and black pupils.
            sphere(0.016, skin, at: [sx * 0.024, -0.012, 0.008], in: f)
            sphere(0.011, vinyl(0.98, 0.98, 0.96, roughness: 0.3), at: [sx * 0.024, -0.011, 0.018], in: f)
            sphere(0.0055, ink, at: [sx * 0.024, -0.011, 0.0275], scale: [1, 1, 0.6], in: f)
            // Feet peeking out at the bottom.
            sphere(0.011, skin, at: [sx * 0.03, -0.074, 0.02], scale: [1.3, 0.5, 1], in: f)
            sphere(0.0065, blush, at: [sx * 0.034, -0.036, 0.034], scale: [1, 0.6, 0.3], in: f)
        }
        smile(f, y: -0.03, z: 0.04, width: 0.012)
    }

    /// A sleepy puffy cloud.
    private static func cloud(_ f: SCNNode) {
        let puff = vinyl(0.95, 0.96, 1.0, roughness: 0.6)
        for (x, y, r) in [(Float(-0.034), Float(-0.05), CGFloat(0.024)), (-0.012, -0.032, 0.031),
                          (0.018, -0.036, 0.028), (0.038, -0.052, 0.021), (0.002, -0.058, 0.026)] {
            sphere(r, puff, at: [x, y, 0], scale: [1, 1, 0.75], in: f)
        }
        // Closed, sleepy eyes: little arcs.
        for sx: Float in [-1, 1] {
            let path = NSBezierPath()
            path.appendArc(withCenter: .zero, radius: 0.0055, startAngle: 200, endAngle: 340)
            path.appendArc(withCenter: CGPoint(x: 0, y: 0.0012), radius: 0.0045, startAngle: 340, endAngle: 200, clockwise: true)
            path.close()
            let shape = SCNShape(path: path, extrusionDepth: 0.0012)
            shape.materials = [ink]
            let n = SCNNode(geometry: shape)
            n.simdPosition = [sx * 0.014 + 0.002, -0.04, 0.0235]
            f.addChildNode(n)
            sphere(0.0065, blush, at: [sx * 0.026 + 0.002, -0.05, 0.02], scale: [1, 0.6, 0.3], in: f)
        }
        smile(f, y: -0.05, z: 0.0235, width: 0.005)
    }

    /// A fluffy fur pompom in the bag's colour.
    private static func pom(_ f: SCNNode, fur: SCNMaterial) {
        // A short leather tab, then the fluff: a dense core plus tufts so the
        // silhouette is soft and irregular.
        sphere(0.045, fur, at: [0, -0.05, 0], in: f)
        var rng = SplitMix(7)
        for _ in 0..<26 {
            let u = Float(rng.unit()) * 2 - 1, a = Float(rng.unit()) * 2 * .pi
            let d = SIMD3<Float>(sqrt(1 - u * u) * cos(a), u, sqrt(1 - u * u) * sin(a))
            sphere(CGFloat(0.016 + Float(rng.unit()) * 0.008), fur, at: SIMD3<Float>(0, -0.05, 0) + d * 0.036, in: f)
        }
    }
}

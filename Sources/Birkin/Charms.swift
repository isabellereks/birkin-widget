import AppKit
import SceneKit
import simd

/// Little keychain friends that hang off the bag and swing on their own.
/// Plush friends, lacquered cherries, enamel flowers and a fur pompom, each
/// on a split ring.
enum Charm: String, CaseIterable, Identifiable {
    case none, cherry, bunny, bear, flowers, pom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .none: "No keychain"
        case .cherry: "Cherries"
        case .bunny: "Bunny"
        case .bear: "Bear"
        case .flowers: "Flowers"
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

        // Split ring.
        let ring = SCNTorus(ringRadius: 0.011, pipeRadius: 0.0018)
        ring.ringSegmentCount = 32
        ring.pipeSegmentCount = 8
        ring.materials = [metal]
        let ringNode = SCNNode(geometry: ring)
        ringNode.simdEulerAngles = [.pi / 2, 0, 0]
        ringNode.simdPosition = [0, -0.009, 0]
        root.addChildNode(ringNode)
        if charm == .flowers {
            flowers(root, metal: metal)
        } else {
            // A short chain of links, then the figure.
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
            let figure = SCNNode()
            figure.simdPosition = [0, -0.087, 0]
            // About 7 cm tall, like a real bag charm.
            figure.simdScale = SIMD3(repeating: 1.75)
            root.addChildNode(figure)
            switch charm {
            case .none, .flowers: break
            case .cherry: cherry(figure)
            case .bunny: bunny(figure)
            case .bear: bear(figure)
            case .pom:
                // A little metal eye screwed into the fluff.
                let eye = SCNCylinder(radius: 0.0022, height: 0.008)
                eye.materials = [metal]
                let eyeNode = SCNNode(geometry: eye)
                eyeNode.simdPosition = [0, -0.002, 0]
                figure.addChildNode(eyeNode)
                pom(figure, fur: fur)
            }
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

    // MARK: Charms

    /// Soft plush with a brushed-fabric nap.
    private static func plush(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        m.roughness.contents = NSNumber(value: 1)
        m.metalness.contents = NSNumber(value: 0)
        if let scan = Textures.fabric("fleece") {
            // Scanned polar fleece: a 27 cm sample over spheres ~8 cm round.
            m.normal.contents = scan.normal
            m.roughness.contents = scan.roughness
            m.ambientOcclusion.contents = scan.occlusion
            m.multiply.contents = scan.detail
            for p in [m.normal, m.roughness, m.ambientOcclusion, m.multiply] {
                p.contentsTransform = SCNMatrix4MakeScale(0.6, 0.6, 1)
                p.wrapS = .repeat
                p.wrapT = .repeat
                p.mipFilter = .linear
            }
        } else {
            m.normal.contents = Textures.cotton()
            m.normal.intensity = 0.8
            m.normal.wrapS = .repeat
            m.normal.wrapT = .repeat
            m.normal.contentsTransform = SCNMatrix4MakeScale(6, 6, 1)
        }
        return m
    }

    /// Hard glossy lacquer or enamel.
    private static func lacquer(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SCNMaterial {
        let m = vinyl(r, g, b, roughness: 0.18)
        m.clearCoat.contents = NSNumber(value: 1)
        m.clearCoatRoughness.contents = NSNumber(value: 0.05)
        return m
    }

    /// A round rod from `a` to `b`.
    private static func rod(_ a: SIMD3<Float>, _ b: SIMD3<Float>, radius: CGFloat, _ m: SCNMaterial, in parent: SCNNode) {
        let d = b - a, len = simd_length(d)
        let c = SCNCapsule(capRadius: radius, height: CGFloat(len) + radius * 2)
        c.radialSegmentCount = 12
        c.materials = [m]
        let n = SCNNode(geometry: c)
        n.simdPosition = (a + b) / 2
        n.simdOrientation = simd_quatf(from: [0, 1, 0], to: d / len)
        parent.addChildNode(n)
    }

    /// A little fabric loop the plush hangs from.
    private static func loop(_ m: SCNMaterial, in parent: SCNNode) {
        let t = SCNTorus(ringRadius: 0.0045, pipeRadius: 0.0013)
        t.materials = [m]
        let n = SCNNode(geometry: t)
        n.simdEulerAngles = [.pi / 2, 0, 0]
        n.simdPosition = [0, 0.001, 0]
        parent.addChildNode(n)
    }

    /// A lop-eared bunny sitting up, with a cotton tail.
    private static func bunny(_ f: SCNNode) {
        let fluff = plush(0.97, 0.95, 0.9)
        let pink = plush(0.96, 0.74, 0.76)
        loop(fluff, in: f)
        // Head.
        sphere(0.025, fluff, at: [0, -0.026, 0], scale: [1.08, 0.95, 0.95], in: f)
        // A pear-shaped body, sitting.
        sphere(0.027, fluff, at: [0, -0.08, -0.002], scale: [1, 1.25, 0.9], in: f)
        sphere(0.025, fluff, at: [0, -0.1, 0.002], scale: [1.1, 0.8, 0.95], in: f)
        sphere(0.009, fluff, at: [0, -0.1, -0.025], in: f)
        for sx: Float in [-1, 1] {
            // Long ears flopping out and down from the top of the head.
            let pivot = SCNNode()
            pivot.simdPosition = [sx * 0.016, -0.01, -0.002]
            pivot.simdEulerAngles = [0, 0, sx * 1.05]
            f.addChildNode(pivot)
            sphere(0.011, fluff, at: [0, -0.028, 0], scale: [1, 2.7, 0.42], in: pivot)
            sphere(0.0075, pink, at: [0, -0.028, 0.0028], scale: [1, 2.9, 0.25], in: pivot)
            // Little arms and big hind feet.
            rod([sx * 0.02, -0.058, 0.004], [sx * 0.028, -0.082, 0.012], radius: 0.0075, fluff, in: f)
            sphere(0.0105, fluff, at: [sx * 0.015, -0.118, 0.012], scale: [1, 0.7, 1.45], in: f)
            sphere(0.0055, pink, at: [sx * 0.015, -0.118, 0.026], scale: [1, 0.85, 0.3], in: f)
        }
        face(f, y: -0.024, z: 0.023, spread: 0.0095)
        sphere(0.0034, pink, at: [0, -0.032, 0.0238], scale: [1.3, 0.8, 0.5], in: f)
    }

    /// A little teddy with a ribbon bow.
    private static func bear(_ f: SCNNode) {
        let fur = plush(0.74, 0.55, 0.38)
        let muzzle = plush(0.94, 0.86, 0.74)
        loop(fur, in: f)
        sphere(0.027, fur, at: [0, -0.028, 0], scale: [1.08, 0.95, 0.95], in: f)
        sphere(0.028, fur, at: [0, -0.08, -0.002], scale: [1, 1.15, 0.9], in: f)
        sphere(0.016, muzzle, at: [0, -0.087, 0.012], scale: [1, 1.15, 0.7], in: f)
        for sx: Float in [-1, 1] {
            sphere(0.0095, fur, at: [sx * 0.021, -0.008, -0.002], scale: [1, 1, 0.6], in: f)
            sphere(0.0058, muzzle, at: [sx * 0.021, -0.008, 0.0022], scale: [1, 1, 0.3], in: f)
            rod([sx * 0.021, -0.06, 0.004], [sx * 0.03, -0.086, 0.012], radius: 0.0085, fur, in: f)
            sphere(0.0115, fur, at: [sx * 0.014, -0.114, 0.01], scale: [1, 0.8, 1.35], in: f)
            sphere(0.006, muzzle, at: [sx * 0.014, -0.114, 0.025], scale: [1, 0.9, 0.3], in: f)
        }
        sphere(0.0115, muzzle, at: [0, -0.036, 0.021], scale: [1.25, 0.85, 0.75], in: f)
        sphere(0.0037, ink, at: [0, -0.032, 0.0292], scale: [1.35, 0.9, 0.7], in: f)
        face(f, y: -0.022, z: 0.0238, spread: 0.0105, cheeks: false)
        // Ribbon bow under the chin.
        let ribbon = vinyl(0.93, 0.55, 0.62, roughness: 0.35)
        for sx: Float in [-1, 1] {
            let n = SCNNode()
            n.simdPosition = [sx * 0.008, -0.053, 0.022]
            n.simdEulerAngles = [0, 0, sx * 0.25]
            f.addChildNode(n)
            sphere(0.0075, ribbon, at: .zero, scale: [1.25, 0.8, 0.4], in: n)
        }
        sphere(0.0038, ribbon, at: [0, -0.053, 0.0245], scale: [1, 1, 0.7], in: f)
    }

    /// Two glossy cherries on a shared stem, with a leaf.
    private static func cherry(_ f: SCNNode) {
        let red = lacquer(0.74, 0.04, 0.09)
        let stem = vinyl(0.36, 0.42, 0.18, roughness: 0.45)
        let leaf = lacquer(0.3, 0.58, 0.24)
        let top: SIMD3<Float> = [0, 0.002, 0]
        for (sx, drop, z) in [(Float(-1), Float(0.062), Float(0.004)), (1, 0.072, -0.004)] {
            let bend: SIMD3<Float> = [sx * 0.01, -0.028, z * 0.5]
            let end: SIMD3<Float> = [sx * 0.017, -drop + 0.015, z]
            rod(top, bend, radius: 0.0017, stem, in: f)
            rod(bend, end, radius: 0.0017, stem, in: f)
            // A cherry is a sphere pinched in at the stem.
            sphere(0.019, red, at: [sx * 0.018, -drop, z], scale: [1.05, 0.96, 1], in: f)
            sphere(0.0045, stem, at: [sx * 0.017, -drop + 0.017, z], scale: [1, 0.4, 1], in: f)
        }
        let n = SCNNode()
        n.simdPosition = [0.012, -0.006, 0.003]
        n.simdEulerAngles = [0.3, 0, -0.55]
        f.addChildNode(n)
        sphere(0.009, leaf, at: [0.008, 0, 0], scale: [1.9, 0.75, 0.22], in: n)
        sphere(0.003, stem, at: top, in: f)
    }

    /// A five-petal enamel flower with a gold rim and centre.
    private static func flower(_ r: CGFloat, enamel: SCNMaterial, metal: SCNMaterial) -> SCNNode {
        func outline(_ radius: CGFloat) -> NSBezierPath {
            let path = NSBezierPath()
            let steps = 180
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
                // Round petals with soft notches between them.
                let petal = pow(abs(cos(2.5 * t)), 0.55)
                let rr = radius * (0.58 + 0.42 * petal)
                let p = CGPoint(x: rr * sin(t), y: rr * cos(t))
                i == 0 ? path.move(to: p) : path.line(to: p)
            }
            path.close()
            return path
        }
        let node = SCNNode()
        let rim = SCNShape(path: outline(r), extrusionDepth: r * 0.16)
        rim.chamferRadius = r * 0.05
        rim.materials = [metal]
        node.addChildNode(SCNNode(geometry: rim))
        let fill = SCNShape(path: outline(r * 0.86), extrusionDepth: r * 0.18)
        fill.chamferRadius = r * 0.04
        fill.materials = [enamel]
        let fillNode = SCNNode(geometry: fill)
        fillNode.simdPosition = [0, 0, 0.002]
        node.addChildNode(fillNode)
        let dot = SCNSphere(radius: r * 0.17)
        dot.materials = [metal]
        let dotNode = SCNNode(geometry: dot)
        dotNode.simdPosition = [0, 0, Float(r) * 0.1]
        dotNode.simdScale = [1, 1, 0.55]
        node.addChildNode(dotNode)
        return node
    }

    /// Three enamel flowers, each on its own short chain.
    private static func flowers(_ root: SCNNode, metal: SCNMaterial) {
        let enamel = lacquer(0.97, 0.96, 0.94)
        let r: Float = 0.042
        let link = SCNTorus(ringRadius: 0.0042, pipeRadius: 0.0011)
        link.ringSegmentCount = 16
        link.pipeSegmentCount = 6
        link.materials = [metal]
        let hub: SIMD3<Float> = [0, -0.021, 0]
        for (x, y, z, tilt) in [(Float(-0.03), Float(-0.062), Float(0.006), Float(0.28)),
                                (0.032, -0.092, -0.006, -0.2), (0.004, -0.138, 0.012, 0.08)] {
            let top = SIMD3<Float>(x, y, z)
            // Links from the ring down to the jump ring on the flower.
            let d = top - hub, len = simd_length(d)
            let count = max(1, Int(len / 0.0095))
            for i in 0..<count {
                let l = SCNNode(geometry: link)
                l.simdScale = [1, 1, 1.4]
                l.simdPosition = hub + d * ((Float(i) + 0.5) / Float(count))
                l.simdOrientation = simd_quatf(from: [0, 1, 0], to: d / len)
                    * simd_quatf(angle: .pi / 2, axis: [1, 0, 0])
                    * simd_quatf(angle: Float(i % 2) * .pi / 2, axis: [0, 0, 1])
                root.addChildNode(l)
            }
            let f = flower(CGFloat(r), enamel: enamel, metal: metal)
            f.simdPosition = top + SIMD3(0, -r - 0.002, 0)
            f.simdEulerAngles = [0, 0, tilt]
            root.addChildNode(f)
        }
    }

    /// A fluffy fur pompom in the bag's colour.
    private static func pom(_ f: SCNNode, fur: SCNMaterial) {
        // A dense core plus tufts so the silhouette is soft and irregular.
        sphere(0.045, fur, at: [0, -0.05, 0], in: f)
        var rng = SplitMix(7)
        for _ in 0..<26 {
            let u = Float(rng.unit()) * 2 - 1, a = Float(rng.unit()) * 2 * .pi
            let d = SIMD3<Float>(sqrt(1 - u * u) * cos(a), u, sqrt(1 - u * u) * sin(a))
            sphere(CGFloat(0.016 + Float(rng.unit()) * 0.008), fur, at: SIMD3<Float>(0, -0.05, 0) + d * 0.036, in: f)
        }
    }
}

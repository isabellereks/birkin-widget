import SceneKit
import simd

@inline(__always) func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - a) / (b - a)))
    return t * t * (3 - 2 * t)
}

/// A Birkin 30, built procedurally in SceneKit. 1 scene unit = 30 cm.
///
/// Anatomy, as on the real bag:
/// - Body: flat front and back panels joined to gussets that fold inwards at the
///   top. Saddle-stitched seams, four metal feet, a lined interior.
/// - Flap (rabat): a lid over the top plus a front drop about 8 cm deep.
///   The handles pass through it.
/// - Sangles: two straps that wrap around the sides onto the front of the flap
///   and meet in the middle.
/// - Touret (turn-lock): fixed to the front panel; it comes up through slots in
///   the flap and sangles. It has a plate and a twist bar.
/// - Cadenas (padlock): clipped through the touret.
/// - Clochette: a leather bell holding the key, hanging off a handle and
///   resting against the flap.
///
/// Opening goes in the real order: twist the touret, slip the sangles off,
/// fold the flap back over the back handle, then the gussets unfold and the
/// mouth widens.
@MainActor
final class BagRig {
    static let hitMask = 1 << 1
    static let iconMask = 1 << 2

    /// Distance from the bottom of the bag to the top of the handles.
    static let handleTop: Float = 1.06
    /// Where the pivot sits in the scene.
    static let pivotBase = SIMD3<Float>(0, 0.5, 0)
    /// The front of the flap tilts back to follow the front panel.
    static let dropTilt: Float = -0.32
    /// Where a falling file disappears, in bag space.
    static let mouth = SIMD3<Float>(0, 0.5, 0)

    let scene = SCNScene()
    let camera = SCNNode()
    let pivot = SCNNode()
    let bag = SCNNode()
    let icons = SCNNode()

    private var blended: [BlendedMesh] = []
    private let frontHandle = SCNNode()
    private let backHandle = SCNNode()
    private let flapHinge = SCNNode()
    private let dropHinge = SCNNode()
    private var sangles: [(node: SCNNode, base: SIMD3<Float>, side: Float)] = []
    private let touret = SCNNode()
    private let twistBar = SCNNode()
    private let lockPivot = SCNNode()
    private let clochePivot = SCNNode()

    private let leather = SCNMaterial()
    private let trim = SCNMaterial()
    private let interior = SCNMaterial()
    private let metal = SCNMaterial()
    private let edge = SCNMaterial()
    private let thread = SCNMaterial()

    // Rest positions that move as the bag opens.
    private let hingeRest = SIMD3<Float>(0, 0.744, -0.16)
    private let touretRest = SIMD3<Float>(0, 0.611, 0.189)
    private let clocheRest = SIMD3<Float>(0.17, 0.9, 0.118)
    private let clocheRestTilt: Float = -0.39

    init() {
        setUpScene()
        setUpMaterials()
        buildBody()
        buildHandles()
        buildFlap()
        buildHardware()
        buildClochette()
        bag.enumerateHierarchy { node, _ in node.categoryBitMask = Self.hitMask }
        bag.addChildNode(icons)
        pose(open: 0, lockAngle: 0, clocheAngle: 0, roll: 0)
    }

    // MARK: - Appearance

    func apply(leather color: Leather, texture: LeatherTexture, hardware: Hardware) {
        let normal = Textures.normalMap(for: texture)
        for (material, tiling) in [(leather, texture.tiling), (trim, texture.tiling * 0.3)] {
            material.diffuse.contents = color.color
            material.roughness.contents = NSNumber(value: Double(texture.roughness))
            material.clearCoat.contents = NSNumber(value: Double(texture.clearCoat))
            material.clearCoatRoughness.contents = NSNumber(value: 0.12)
            material.normal.contents = normal
            material.normal.intensity = texture.normalIntensity
            material.normal.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
        }
        interior.diffuse.contents = color.color.blended(withFraction: 0.5, of: .black)
        edge.diffuse.contents = color.color.blended(withFraction: 0.18, of: .black)
        // Tone-on-tone thread, a touch lighter than the leather.
        thread.diffuse.contents = color.color.blended(withFraction: 0.22, of: .white)
        metal.diffuse.contents = hardware.color
    }

    // MARK: - Pose

    /// - open: 0 closed … 1 fully open.
    /// - lockAngle / clocheAngle: world angles of the dangling pieces.
    /// - roll: current swing of the bag, so dangling pieces hang straight down.
    func pose(open a: Float, lockAngle: Float, clocheAngle: Float, roll: Float) {
        let twist = smoothstep(0.0, 0.14, a)
        let slip = smoothstep(0.08, 0.3, a)
        let lift = smoothstep(0.22, 0.85, a)
        let fold = smoothstep(0.45, 1.0, a)
        let mouth = smoothstep(0.5, 1.0, a)

        // Touret bar turns from horizontal (locked) to vertical.
        twistBar.simdEulerAngles = [0, 0, .pi / 2 * (1 - twist)]

        // Sangles slip outwards and lift off the touret.
        for s in sangles {
            s.node.simdPosition = s.base + SIMD3(s.side * 0.07 * slip, 0, 0.018 * slip * (1 - lift))
        }

        // Flap folds back over the back handle; the front drop bends at its edge.
        flapHinge.simdPosition = hingeRest + SIMD3(0, 0, -0.05 * mouth)
        flapHinge.simdEulerAngles = [-1.85 * lift, 0, 0]
        dropHinge.simdEulerAngles = [Self.dropTilt + 2.47 * fold, 0, 0]

        // Gussets unfold, the panels move apart and take the handles with them.
        for mesh in blended { mesh.set(mouth) }
        frontHandle.simdPosition = [0, 0, 0.1 * mouth]
        backHandle.simdPosition = [0, 0, -0.1 * mouth]
        touret.simdPosition = touretRest + SIMD3(0, 0, 0.045 * mouth)

        // Padlock hangs straight down from the touret.
        lockPivot.simdOrientation = simd_quatf(angle: -Self.dropTilt, axis: [1, 0, 0])
            * simd_quatf(angle: lockAngle - roll, axis: [0, 0, 1])

        // The clochette rests on the flap; once the flap is up it hangs free.
        clochePivot.simdPosition = clocheRest + SIMD3(0, 0, 0.1 * mouth)
        clochePivot.simdOrientation = simd_quatf(angle: clocheRestTilt * (1 - lift), axis: [1, 0, 0])
            * simd_quatf(angle: clocheAngle - roll, axis: [0, 0, 1])
    }

    // MARK: - Scene

    private func setUpScene() {
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = Textures.environment()
        scene.lightingEnvironment.intensity = 1.0

        let cam = SCNCamera()
        cam.fieldOfView = 20
        cam.zNear = 0.1
        cam.zFar = 30
        camera.camera = cam
        camera.simdPosition = [0, 0.62, 6]
        camera.simdEulerAngles = [-atan(0.67 / 6), 0, 0]
        scene.rootNode.addChildNode(camera)

        // Key light with soft shadows, so the flap shades the body and the
        // hardware sits on the leather instead of floating.
        let key = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.intensity = 700
        light.color = NSColor(srgbRed: 1, green: 0.97, blue: 0.93, alpha: 1)
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 2048, height: 2048)
        light.shadowRadius = 4
        light.shadowSampleCount = 8
        light.shadowColor = NSColor(white: 0, alpha: 0.35)
        light.shadowBias = 2
        light.orthographicScale = 1.4
        light.zNear = 0.1
        light.zFar = 20
        light.automaticallyAdjustsShadowProjection = false
        key.light = light
        key.simdPosition = [-2.5, 4, 5]
        key.look(at: SCNVector3(0, 0.2, 0))
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light!.type = .ambient
        fill.light!.intensity = 160
        scene.rootNode.addChildNode(fill)

        pivot.simdPosition = Self.pivotBase
        scene.rootNode.addChildNode(pivot)
        bag.simdPosition = [0, -Self.handleTop, 0]
        pivot.addChildNode(bag)
    }

    private func setUpMaterials() {
        for m in [leather, trim, interior, edge, thread] {
            m.lightingModel = .physicallyBased
            m.metalness.contents = NSNumber(value: 0)
            m.normal.wrapS = .repeat
            m.normal.wrapT = .repeat
        }
        interior.roughness.contents = NSNumber(value: 0.85)
        interior.isDoubleSided = true
        edge.roughness.contents = NSNumber(value: 0.35)
        thread.roughness.contents = NSNumber(value: 0.75)

        // Satin-polished hardware.
        metal.lightingModel = .physicallyBased
        metal.metalness.contents = NSNumber(value: 1)
        metal.roughness.contents = NSNumber(value: 0.26)
    }

    // MARK: - Body

    /// Closed: the gussets fold in, narrowing the top to ~8 cm.
    private static let closedSections: [Mesh.Section] = [
        .init(y: 0.000, w: 0.95, d: 0.47, n: 6),
        .init(y: 0.010, w: 0.99, d: 0.52, n: 8),
        .init(y: 0.030, w: 1.000, d: 0.533, n: 9),
        .init(y: 0.120, w: 1.000, d: 0.533, n: 9),
        .init(y: 0.280, w: 0.997, d: 0.51, n: 9),
        .init(y: 0.420, w: 0.993, d: 0.46, n: 9, pinch: 0.012),
        .init(y: 0.530, w: 0.989, d: 0.40, n: 9, pinch: 0.03),
        .init(y: 0.620, w: 0.985, d: 0.335, n: 9, pinch: 0.05),
        .init(y: 0.680, w: 0.982, d: 0.29, n: 9, pinch: 0.065),
        .init(y: 0.733, w: 0.98, d: 0.26, n: 9, pinch: 0.08),
    ]

    /// Open: the gussets unfold and the mouth widens.
    private static let openSections: [Mesh.Section] = closedSections.map { s in
        guard s.y >= 0.42 else { return s }
        let t = (s.y - 0.42) / (0.733 - 0.42)
        return Mesh.Section(y: s.y, w: s.w + 0.006 * t, d: max(s.d, 0.47 - 0.05 * t), n: s.n, pinch: 0)
    }

    private func buildBody() {
        let body = BlendedMesh(
            Mesh.bagBodyMesh(Self.closedSections, segments: 96, inset: 0.022, liningFrom: 0.42),
            Mesh.bagBodyMesh(Self.openSections, segments: 96, inset: 0.022, liningFrom: 0.42),
            materials: [leather, interior])
        bag.addChildNode(body.node)
        blended.append(body)

        // Seams where the front and back panels meet the gussets: a raised
        // edge with a row of saddle stitching beside it on the panel.
        for sx: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                for part in 0..<2 {
                    func build(_ sections: [Mesh.Section]) -> RawMesh {
                        var path: [SIMD3<Float>] = []
                        var normals: [SIMD3<Float>] = []
                        for s in sections.dropFirst(2) {
                            let c = pow(Float(0.5), 1 / s.n)
                            let p = s.pinched([sx * s.w / 2 * c, sz * s.d / 2 * c])
                            let out = simd_normalize(SIMD3<Float>(p.x, 0, p.y))
                            if part == 0 {
                                path.append(SIMD3(p.x, s.y, p.y) + out * 0.004)
                                normals.append(out)
                            } else {
                                // Just inside the seam, on the face of the panel.
                                let inward = SIMD3<Float>(-sx * 0.016, 0, 0)
                                path.append(SIMD3(p.x, s.y, p.y) + inward + SIMD3(0, 0, sz * 0.002))
                                normals.append([0, 0, sz])
                            }
                        }
                        if part == 0 { return Mesh.tubeMesh(path, radius: 0.0065, sides: 6) }
                        return Mesh.stitchesMesh(along: path, normals: normals, count: 54)
                    }
                    let seam = BlendedMesh(build(Self.closedSections), build(Self.openSections),
                                           materials: [part == 0 ? edge : thread])
                    bag.addChildNode(seam.node)
                    blended.append(seam)
                }
            }
        }

        // Four metal feet.
        for x: Float in [-0.41, 0.41] {
            for z: Float in [-0.19, 0.19] {
                let foot = SCNCylinder(radius: 0.022, height: 0.016)
                foot.materials = [metal]
                let node = SCNNode(geometry: foot)
                node.simdPosition = [x, -0.006, z]
                bag.addChildNode(node)
            }
        }
    }

    // MARK: - Handles

    /// Rolled handles, about 10 cm high, attached to each panel with a tab and two studs.
    private func buildHandles() {
        for (node, side) in [(frontHandle, Float(1)), (backHandle, Float(-1))] {
            var path: [SIMD3<Float>] = []
            let steps = 40
            for i in 0...steps {
                let a = Float(i) / Float(steps) * .pi
                let x = 0.2 * spow(cos(a), 0.7)
                let y = 0.69 + (Self.handleTop - 0.69) * spow(sin(a), 0.75)
                let z = side * (0.075 + 0.03 * sin(a))
                path.append([x, y, z])
            }
            let handle = Mesh.tube(path, radius: 0.024, sides: 16)
            handle.materials = [leather]
            node.addChildNode(SCNNode(geometry: handle))

            for x: Float in [-0.2, 0.2] {
                let tab = box(0.06, 0.075, 0.01, chamfer: 0.004, material: trim)
                tab.simdPosition = [x, 0.69, side * 0.098]
                node.addChildNode(tab)
                for dy: Float in [-0.018, 0.018] {
                    let stud = SCNSphere(radius: 0.0075)
                    stud.segmentCount = 12
                    stud.materials = [metal]
                    let s = SCNNode(geometry: stud)
                    s.simdPosition = [x, 0.69 + dy, side * 0.103]
                    s.simdScale = [1, 1, 0.5]
                    node.addChildNode(s)
                }
            }
            bag.addChildNode(node)
        }
    }

    // MARK: - Flap & sangles

    private func buildFlap() {
        flapHinge.simdPosition = hingeRest
        bag.addChildNode(flapHinge)

        // Lid, hinged at the back edge, slightly wider than the body.
        let lid = box(1.0, 0.022, 0.305, chamfer: 0.011, material: trim)
        lid.simdPosition = [0, 0, 0.1525]
        flapHinge.addChildNode(lid)
        let lidStitch = Mesh.stitches(
            along: [[-0.486, 0.0115, 0.29], [-0.486, 0.0115, 0.014], [0.486, 0.0115, 0.014], [0.486, 0.0115, 0.29]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2] - 0.1525) },
            normals: Array(repeating: [0, 1, 0], count: 4))
        lidStitch.materials = [thread]
        lid.addChildNode(SCNNode(geometry: lidStitch))

        // Front drop (~8 cm), hinged along the lid's front edge.
        dropHinge.simdPosition = [0, 0, 0.305]
        flapHinge.addChildNode(dropHinge)
        let drop = box(1.0, 0.25, 0.022, chamfer: 0.011, material: trim)
        drop.simdPosition = [0, -0.125, 0]
        dropHinge.addChildNode(drop)
        let dropStitch = Mesh.stitches(
            along: [[-0.486, 0.12, 0.0115], [-0.486, -0.111, 0.0115], [0.486, -0.111, 0.0115], [0.486, 0.12, 0.0115]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2]) },
            normals: Array(repeating: [0, 0, 1], count: 4))
        dropStitch.materials = [thread]
        drop.addChildNode(SCNNode(geometry: dropStitch))

        // Sangles: wrap round the sides of the flap and run to the touret.
        for side: Float in [-1, 1] {
            let sangle = SCNNode()
            let base = SIMD3<Float>(0, -0.015, 0)
            let front = box(0.43, 0.062, 0.009, chamfer: 0.0045, material: trim)
            front.simdPosition = [side * 0.29, 0, 0.0155]
            sangle.addChildNode(front)
            let wrap = box(0.009, 0.062, 0.07, chamfer: 0.0045, material: trim)
            wrap.simdPosition = [side * 0.5045, 0, -0.016]
            sangle.addChildNode(wrap)
            for dy: Float in [-0.024, 0.024] {
                let row = Mesh.stitches(
                    along: [[side * 0.09, dy, 0.0205], [side * 0.495, dy, 0.0205]].map { SIMD3<Float>($0[0], $0[1], $0[2]) },
                    normals: [[0, 0, 1], [0, 0, 1]], spacing: 0.012)
                row.materials = [thread]
                sangle.addChildNode(SCNNode(geometry: row))
            }
            sangle.simdPosition = base
            drop.addChildNode(sangle)
            sangles.append((sangle, base, side))
        }
    }

    // MARK: - Touret & padlock

    private func buildHardware() {
        touret.simdPosition = touretRest
        touret.simdEulerAngles = [Self.dropTilt, 0, 0]
        bag.addChildNode(touret)

        // Post anchoring it to the front panel (visible once the flap is up).
        let post = box(0.05, 0.032, 0.05, chamfer: 0.008, material: metal)
        post.simdPosition = [0, 0, -0.002]
        touret.addChildNode(post)
        let plate = box(0.13, 0.072, 0.012, chamfer: 0.006, material: metal)
        plate.simdPosition = [0, 0, 0.026]
        touret.addChildNode(plate)
        // Twist bar: horizontal when locked, turned upright to open.
        twistBar.simdPosition = [0, 0, 0.038]
        touret.addChildNode(twistBar)
        let bar = box(0.028, 0.064, 0.016, chamfer: 0.008, material: metal)
        twistBar.addChildNode(bar)

        lockPivot.simdPosition = [0, -0.012, 0.048]
        touret.addChildNode(lockPivot)
        let shackle = SCNTorus(ringRadius: 0.027, pipeRadius: 0.0058)
        shackle.ringSegmentCount = 36
        shackle.materials = [metal]
        let shackleNode = SCNNode(geometry: shackle)
        shackleNode.simdEulerAngles = [.pi / 2, 0, 0]
        shackleNode.simdPosition = [0, -0.03, 0]
        lockPivot.addChildNode(shackleNode)
        let lockBody = box(0.086, 0.074, 0.03, chamfer: 0.016, material: metal)
        lockBody.simdPosition = [0, -0.088, 0]
        lockPivot.addChildNode(lockBody)
    }

    // MARK: - Clochette

    /// Leather bell holding the padlock key, on a strap looped round the front handle.
    private func buildClochette() {
        bag.addChildNode(clochePivot)
        let strap = box(0.02, 0.16, 0.006, chamfer: 0.003, material: trim)
        strap.simdPosition = [0, -0.08, 0]
        clochePivot.addChildNode(strap)

        let bell = Mesh.loft([
            .init(y: -0.085, w: 0.07, d: 0.022, n: 4),
            .init(y: -0.08, w: 0.084, d: 0.03, n: 4),
            .init(y: -0.02, w: 0.082, d: 0.03, n: 4),
            .init(y: 0.04, w: 0.07, d: 0.028, n: 4),
            .init(y: 0.07, w: 0.055, d: 0.024, n: 3.5),
            .init(y: 0.085, w: 0.03, d: 0.016, n: 3),
        ], segments: 32, uvScale: 1)
        bell.materials = [leather, leather]
        let bellNode = SCNNode(geometry: bell)
        bellNode.simdPosition = [0, -0.245, 0]
        clochePivot.addChildNode(bellNode)
        let stitch = Mesh.stitches(
            along: [[-0.033, -0.07, 0.0155], [-0.031, 0.03, 0.0145], [0, 0.07, 0.013], [0.031, 0.03, 0.0145], [0.033, -0.07, 0.0155]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2]) },
            normals: Array(repeating: [0, 0, 1], count: 5), spacing: 0.01, length: 0.007)
        stitch.materials = [thread]
        bellNode.addChildNode(SCNNode(geometry: stitch))
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, chamfer: CGFloat, material: SCNMaterial) -> SCNNode {
        let geometry = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
        geometry.chamferSegmentCount = 4
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    // MARK: - Falling files

    func makeIcon(_ image: NSImage) -> SCNNode {
        let plane = SCNPlane(width: 0.3, height: 0.3)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.categoryBitMask = Self.iconMask
        node.constraints = [SCNBillboardConstraint()]
        icons.addChildNode(node)
        return node
    }
}

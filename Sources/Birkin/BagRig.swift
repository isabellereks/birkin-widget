import SceneKit
import simd

@inline(__always) nonisolated func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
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
    nonisolated static let dropTilt: Float = -0.45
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
    private let sangleFrame = SCNNode()
    private let sangleRest = SIMD3<Float>(0, 0.744 - 0.125 * cos(0.45), 0.086 + 0.125 * sin(0.45))
    private let lockPivot = SCNNode()
    private let clochePivot = SCNNode()

    private let leather = SCNMaterial()
    private let trim = SCNMaterial()
    private let interior = SCNMaterial()
    private let metal = SCNMaterial()
    private let edge = SCNMaterial()
    private let thread = SCNMaterial()
    /// The flap's own copies of the leather, so it can stop writing depth
    /// while it swings past the handles.
    private let flapTrim = SCNMaterial()
    private let flapInterior = SCNMaterial()
    private let cotton = SCNMaterial()

    // Dust bag.
    private let dustBag = SCNNode()
    private var dustCloth: BlendedMesh?
    private var cords: [SCNNode] = []

    // Rest positions that move as the bag opens.
    private let hingeRest = SIMD3<Float>(0, 0.744, -0.09)
    private let touretRest = SIMD3<Float>(0, 0.618, 0.149)
    private let clocheRest = SIMD3<Float>(0.17, 0.9, 0.09)
    private let clocheRestTilt: Float = -0.39

    init() {
        setUpScene()
        setUpMaterials()
        buildBody()
        buildHandles()
        buildFlap()
        buildHardware()
        buildClochette()
        buildDustBag()
        bag.enumerateHierarchy { node, _ in node.categoryBitMask = Self.hitMask }
        bag.addChildNode(icons)
        pose(open: 0, dropAngle: Self.dropTilt, lockAngle: 0, clocheAngle: 0, roll: 0)
        setDust(1)
    }

    // MARK: - Appearance

    func apply(leather color: Leather, texture: LeatherTexture, hardware: Hardware) {
        let normal = Textures.normalMap(for: texture)
        for (material, tiling) in [(leather, texture.tiling), (trim, texture.tiling * 0.3)] {
            material.diffuse.contents = color.color
            material.roughness.contents = Textures.roughnessMap(for: texture)
            material.roughness.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
            material.roughness.wrapS = .repeat
            material.roughness.wrapT = .repeat
            material.multiply.contents = Textures.mottle()
            material.multiply.contentsTransform = SCNMatrix4MakeScale(tiling * 0.12, tiling * 0.12, 1)
            material.multiply.wrapS = .repeat
            material.multiply.wrapT = .repeat
            material.clearCoat.contents = NSNumber(value: Double(texture.clearCoat))
            material.clearCoatRoughness.contents = NSNumber(value: 0.12)
            material.normal.contents = normal
            material.normal.intensity = texture.normalIntensity
            material.normal.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
        }
        interior.diffuse.contents = color.color.blended(withFraction: 0.28, of: .black)
        interior.normal.contents = normal
        interior.normal.intensity = texture.normalIntensity * 0.7
        interior.normal.contentsTransform = SCNMatrix4MakeScale(texture.tiling * 0.3, texture.tiling * 0.3, 1)
        edge.diffuse.contents = color.color.blended(withFraction: 0.18, of: .black)
        // Tone-on-tone thread, a touch lighter than the leather.
        thread.diffuse.contents = color.color.blended(withFraction: 0.22, of: .white)
        metal.diffuse.contents = hardware.color
        mirror(trim, into: flapTrim)
        mirror(interior, into: flapInterior)
    }

    // MARK: - Pose

    /// - open: 0 closed … 1 fully open.
    /// - lockAngle / clocheAngle: world angles of the dangling pieces.
    /// - roll: current swing of the bag, so dangling pieces hang straight down.
    /// How far the lid has rolled back (radians) at a given opening progress.
    /// Comes to rest just past upright, behind the handles.
    nonisolated static func lidAngle(open a: Float) -> Float {
        -2.05 * smoothstep(0.18, 1.0, a)
    }

    /// Angle of the front of the flap relative to the lid. Lifting the flap by
    /// its front edge unfolds it, so it ends as one flat panel standing up
    /// behind the handles with its underside showing.
    /// The physics springs towards this so the leather sways and settles.
    nonisolated static func dropTarget(open a: Float) -> Float {
        dropTilt + (-.pi / 2 - dropTilt) * smoothstep(0.1, 0.75, a)
    }

    /// - open: 0 closed … 1 fully open.
    /// - dropAngle: current angle of the front of the flap (sprung, see `dropTarget`).
    /// - lockAngle / clocheAngle: world angles of the dangling pieces.
    /// - roll: current swing of the bag, so dangling pieces hang straight down.
    func pose(open a: Float, dropAngle: Float, lockAngle: Float, clocheAngle: Float, roll: Float) {
        let twist = smoothstep(0.0, 0.15, a)
        let peel = smoothstep(0.06, 0.3, a)
        let lift = smoothstep(0.2, 0.6, a)
        let mouth = smoothstep(0.35, 0.95, a)

        // 1. The touret bar turns from horizontal (locked) to upright.
        twistBar.simdEulerAngles = [0, 0, .pi / 2 * (1 - twist)]

        // 2. Each sangle lifts off the touret, and once the flap is out from
        //    under it, settles flat against the front of the bag (sangles are
        //    attached to the body, not the flap).
        // The front panel stands up straighter and moves forward as the bag
        // opens; the sangles and touret ride on it.
        let settle = smoothstep(0.3, 0.65, a)
        let panelTilt = Self.dropTilt * (1 - 0.35 * mouth)
        sangleFrame.simdPosition = sangleRest + SIMD3(0, 0, 0.03 * mouth - 0.022 * settle * (1 - mouth))
        sangleFrame.simdEulerAngles = [panelTilt, 0, 0]
        for s in sangles {
            s.node.simdEulerAngles = [0, s.side * 0.18 * peel * (1 - settle), 0]
        }

        // While the flap is moving it doesn't write depth, so the handles
        // (drawn after it) stay in front instead of being sliced through.
        let passing = a > 0.02 && a < 0.98
        flapTrim.writesToDepthBuffer = !passing
        flapInterior.writesToDepthBuffer = !passing

        // 3. The flap rolls back; its front hangs and swings from the crease.
        flapHinge.simdPosition = hingeRest + SIMD3(0, 0, -0.055 * mouth)
        flapHinge.simdEulerAngles = [Self.lidAngle(open: a), 0, 0]
        dropHinge.simdEulerAngles = [dropAngle, 0, 0]

        // 4. The gussets unfold and the panels part, taking the handles with them.
        for mesh in blended { mesh.set(mouth) }
        frontHandle.simdPosition = [0, 0, 0.055 * mouth]
        backHandle.simdPosition = [0, 0, -0.055 * mouth]
        touret.simdPosition = touretRest + SIMD3(0, 0, 0.03 * mouth)
        touret.simdEulerAngles = [Self.dropTilt * (1 - 0.35 * mouth), 0, 0]

        // Padlock hangs straight down from the touret.
        lockPivot.simdOrientation = simd_quatf(angle: -Self.dropTilt * (1 - 0.35 * mouth), axis: [1, 0, 0])
            * simd_quatf(angle: lockAngle - roll, axis: [0, 0, 1])

        // The clochette rests on the flap; once the flap lifts it hangs free.
        clochePivot.simdPosition = clocheRest + SIMD3(0, 0, 0.055 * mouth)
        clochePivot.simdOrientation = simd_quatf(angle: clocheRestTilt * (1 - lift), axis: [1, 0, 0])
            * simd_quatf(angle: clocheAngle - roll, axis: [0, 0, 1])
    }

    private func mirror(_ src: SCNMaterial, into dst: SCNMaterial) {
        dst.lightingModel = src.lightingModel
        for (s, d) in [(src.diffuse, dst.diffuse), (src.roughness, dst.roughness), (src.metalness, dst.metalness),
                       (src.normal, dst.normal), (src.multiply, dst.multiply), (src.clearCoat, dst.clearCoat),
                       (src.clearCoatRoughness, dst.clearCoatRoughness)] {
            d.contents = s.contents
            d.intensity = s.intensity
            d.contentsTransform = s.contentsTransform
            d.wrapS = s.wrapS
            d.wrapT = s.wrapT
        }
    }

    // MARK: - Scene

    private func setUpScene() {
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = Textures.environment()
        scene.lightingEnvironment.intensity = 0.75

        let cam = SCNCamera()
        cam.fieldOfView = 20
        cam.zNear = 0.1
        cam.zFar = 30
        // Soft contact shadows in creases, under the flap and around hardware.
        cam.screenSpaceAmbientOcclusionIntensity = 0.9
        cam.screenSpaceAmbientOcclusionRadius = 0.06
        cam.screenSpaceAmbientOcclusionNormalThreshold = 0.3
        cam.screenSpaceAmbientOcclusionDepthThreshold = 0.05
        camera.camera = cam
        camera.simdPosition = [0, 0.62, 6]
        camera.simdEulerAngles = [-atan(0.67 / 6), 0, 0]
        scene.rootNode.addChildNode(camera)

        // Key light with soft shadows, so the flap shades the body and the
        // hardware sits on the leather instead of floating.
        let key = SCNNode()
        let light = SCNLight()
        light.type = .directional
        light.intensity = 950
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
        fill.light!.intensity = 90
        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light!.type = .directional
        rim.light!.intensity = 520
        rim.light!.color = NSColor(srgbRed: 0.95, green: 0.97, blue: 1, alpha: 1)
        rim.simdPosition = [3, 2.5, -4]
        rim.look(at: SCNVector3(0, 0.2, 0))
        scene.rootNode.addChildNode(rim)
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
        .init(y: 0.120, w: 1.000, d: 0.525, n: 9),
        .init(y: 0.280, w: 0.997, d: 0.48, n: 9, pinch: 0.01),
        .init(y: 0.420, w: 0.993, d: 0.415, n: 9, pinch: 0.035),
        .init(y: 0.530, w: 0.989, d: 0.345, n: 9, pinch: 0.065),
        .init(y: 0.620, w: 0.985, d: 0.275, n: 9, pinch: 0.095),
        .init(y: 0.680, w: 0.982, d: 0.215, n: 9, pinch: 0.115),
        .init(y: 0.733, w: 0.98, d: 0.15, n: 9, pinch: 0.135),
    ]

    /// Open: the gussets unfold and the mouth widens.
    private static let openSections: [Mesh.Section] = closedSections.map { s in
        guard s.y >= 0.42 else { return s }
        let t = (s.y - 0.42) / (0.733 - 0.42)
        return Mesh.Section(y: s.y, w: s.w + 0.004 * t, d: s.d + 0.11 * t, n: s.n, pinch: s.pinch * 0.45)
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
                let z = side * (0.05 + 0.03 * sin(a))
                path.append([x, y, z])
            }
            let handle = Mesh.tube(path, radius: 0.024, sides: 16)
            handle.materials = [leather]
            let handleNode = SCNNode(geometry: handle)
            // Drawn after the flap, so while the flap swings past (through the
            // slits on a real Birkin) it passes behind the handles cleanly.
            handleNode.renderingOrder = 20
            node.addChildNode(handleNode)

            for x: Float in [-0.2, 0.2] {
                let tab = box(0.06, 0.075, 0.01, chamfer: 0.004, material: trim)
                tab.simdPosition = [x, 0.69, side * 0.073]
                node.addChildNode(tab)
                for dy: Float in [-0.018, 0.018] {
                    let stud = SCNSphere(radius: 0.0075)
                    stud.segmentCount = 12
                    stud.materials = [metal]
                    let s = SCNNode(geometry: stud)
                    s.simdPosition = [x, 0.69 + dy, side * 0.078]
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
        let lid = box(1.0, 0.022, 0.176, chamfer: 0.011, material: trim)
        lid.geometry?.materials = [flapTrim, flapTrim, flapTrim, flapTrim, flapTrim, flapInterior]
        lid.renderingOrder = 10
        lid.simdPosition = [0, 0, 0.088]
        flapHinge.addChildNode(lid)
        let lidStitch = Mesh.stitches(
            along: [[-0.486, 0.0115, 0.166], [-0.486, 0.0115, 0.012], [0.486, 0.0115, 0.012], [0.486, 0.0115, 0.166]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2] - 0.088) },
            normals: Array(repeating: [0, 1, 0], count: 4))
        lidStitch.materials = [thread]
        let lidStitchNode = SCNNode(geometry: lidStitch)
        lidStitchNode.renderingOrder = 5
        lid.addChildNode(lidStitchNode)

        // Front drop (~8 cm), hinged along the lid's front edge.
        // Tucked back by the chamfer so lid and drop read as one piece when straight.
        dropHinge.simdPosition = [0, -0.0, 0.165]
        flapHinge.addChildNode(dropHinge)
        let drop = box(1.0, 0.25, 0.022, chamfer: 0.011, material: trim)
        drop.geometry?.materials = [flapTrim, flapTrim, flapInterior, flapTrim, flapTrim, flapTrim]
        drop.renderingOrder = 10
        drop.simdPosition = [0, -0.125, 0]
        dropHinge.addChildNode(drop)
        let dropStitch = Mesh.stitches(
            along: [[-0.486, 0.12, 0.0115], [-0.486, -0.111, 0.0115], [0.486, -0.111, 0.0115], [0.486, 0.12, 0.0115]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2]) },
            normals: Array(repeating: [0, 0, 1], count: 4))
        dropStitch.materials = [thread]
        let dropStitchNode = SCNNode(geometry: dropStitch)
        dropStitchNode.renderingOrder = 5
        drop.addChildNode(dropStitchNode)

        // Sangles: attached to the body. They wrap round the sides, over the
        // closed flap, and run to the touret. This frame matches the flap front.
        sangleFrame.simdPosition = sangleRest
        sangleFrame.simdEulerAngles = [Self.dropTilt, 0, 0]
        bag.addChildNode(sangleFrame)
        for side: Float in [-1, 1] {
            // Pivot at the side of the flap, where the sangle wraps round.
            let sangle = SCNNode()
            let base = SIMD3<Float>(side * 0.5, -0.015, 0.0155)
            let front = box(0.43, 0.062, 0.009, chamfer: 0.0045, material: trim)
            front.simdPosition = [side * -0.21, 0, 0]
            sangle.addChildNode(front)
            let wrap = box(0.009, 0.062, 0.07, chamfer: 0.0045, material: trim)
            wrap.simdPosition = [side * 0.0045, 0, -0.0315]
            sangle.addChildNode(wrap)
            for dy: Float in [-0.024, 0.024] {
                let row = Mesh.stitches(
                    along: [[side * -0.41, dy, 0.005], [side * -0.005, dy, 0.005]].map { SIMD3<Float>($0[0], $0[1], $0[2]) },
                    normals: [[0, 0, 1], [0, 0, 1]], spacing: 0.012)
                row.materials = [thread]
                sangle.addChildNode(SCNNode(geometry: row))
            }
            let sanglePlate = box(0.05, 0.058, 0.01, chamfer: 0.005, material: metal)
            sanglePlate.simdPosition = [side * -0.385, 0, 0.009]
            sangle.addChildNode(sanglePlate)
            for dy: Float in [-0.017, 0.017] {
                let stud = SCNSphere(radius: 0.0075)
                stud.segmentCount = 12
                stud.materials = [metal]
                let studNode = SCNNode(geometry: stud)
                studNode.simdPosition = [side * -0.035, dy, 0.006]
                studNode.simdScale = [1, 1, 0.55]
                sangle.addChildNode(studNode)
            }
            sangle.simdPosition = base
            sangleFrame.addChildNode(sangle)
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

        // The padlock key, poking out of the bottom of the clochette.
        let shaft = SCNCylinder(radius: 0.0045, height: 0.075)
        shaft.materials = [metal]
        let shaftNode = SCNNode(geometry: shaft)
        shaftNode.simdPosition = [0, -0.36, 0]
        clochePivot.addChildNode(shaftNode)
        let bit = box(0.016, 0.022, 0.004, chamfer: 0.0015, material: metal)
        bit.simdPosition = [0.009, -0.385, 0]
        clochePivot.addChildNode(bit)
    }

    // MARK: - Dust bag

    /// The cream cotton drawstring bag it arrives in. Gathered at the top with
    /// the handles poking out, two cords with knotted ends hanging at the front.
    private func buildDustBag() {
        cotton.lightingModel = .physicallyBased
        cotton.diffuse.contents = NSColor(srgbRed: 0.93, green: 0.9, blue: 0.84, alpha: 1)
        cotton.roughness.contents = NSNumber(value: 0.95)
        cotton.metalness.contents = NSNumber(value: 0)
        cotton.normal.contents = Textures.cotton()
        cotton.normal.intensity = 0.5
        cotton.normal.wrapS = .repeat
        cotton.normal.wrapT = .repeat
        cotton.normal.contentsTransform = SCNMatrix4MakeScale(10, 10, 1)
        cotton.isDoubleSided = true

        // (y, width, depth, fold depth). Cinched at 0.8 around the handle bases,
        // with a ruffle above the drawstring.
        let wrapped: [(Float, Float, Float, Float)] = [
            (-0.04, 1.0, 0.54, 0.006), (-0.005, 1.15, 0.64, 0.01), (0.2, 1.19, 0.67, 0.012),
            (0.45, 1.18, 0.66, 0.014), (0.62, 1.17, 0.64, 0.016), (0.72, 1.15, 0.6, 0.02),
            (0.77, 1.08, 0.5, 0.024), (0.80, 0.8, 0.36, 0.026), (0.82, 0.57, 0.26, 0.022),
            (0.84, 0.53, 0.25, 0.015), (0.87, 0.6, 0.3, 0.022), (0.9, 0.67, 0.34, 0.026),
        ]
        // Loosened: the drawstring lets go and the top opens wide.
        let loose: [(Float, Float, Float, Float)] = wrapped.map { y, w, d, g in
            let t = smoothstep(0.6, 0.9, y)
            return (y, w + (1.2 - w) * t, d + (0.7 - d) * t, g * (1 - 0.5 * t))
        }
        func mesh(_ rows: [(Float, Float, Float, Float)]) -> RawMesh {
            Mesh.clothMesh(rows.map { Mesh.Section(y: $0.0, w: $0.1, d: $0.2, n: 4.5) },
                           gathers: rows.map(\.3), folds: 17, segments: 160)
        }
        let cloth = BlendedMesh(mesh(wrapped), mesh(loose), materials: [cotton])
        dustCloth = cloth
        dustBag.addChildNode(cloth.node)

        // Drawstring cords with knotted ends.
        for x: Float in [-0.035, 0.035] {
            let pivot = SCNNode()
            pivot.simdPosition = [x, 0.83, 0.125]
            let cord = SCNCylinder(radius: 0.006, height: 0.2)
            cord.materials = [cotton]
            let cordNode = SCNNode(geometry: cord)
            cordNode.simdPosition = [0, -0.1, 0]
            pivot.addChildNode(cordNode)
            let knot = SCNSphere(radius: 0.014)
            knot.materials = [cotton]
            let knotNode = SCNNode(geometry: knot)
            knotNode.simdPosition = [0, -0.205, 0]
            pivot.addChildNode(knotNode)
            dustBag.addChildNode(pivot)
            cords.append(pivot)
        }

        dustBag.enumerateHierarchy { node, _ in node.categoryBitMask = Self.hitMask }
        bag.addChildNode(dustBag)
    }

    /// 0 wrapped … 1 out of the dust bag. The drawstring loosens, then the
    /// cloth slips down off the bag and drops away.
    func setDust(_ u: Float, cordAngle: Float = 0, roll: Float = 0) {
        let loosen = smoothstep(0, 0.35, u)
        let slide = smoothstep(0.25, 1, u)
        dustCloth?.set(loosen)
        dustBag.simdPosition = [0, -1.6 * slide * slide, 0]
        dustBag.opacity = CGFloat(1 - smoothstep(0.75, 1, u))
        dustBag.isHidden = u > 0.995
        for (i, cord) in cords.enumerated() {
            let spread: Float = i == 0 ? -1 : 1
            cord.simdPosition = [spread * (0.035 + 0.25 * loosen), 0.83, 0.125 + 0.21 * loosen]
            cord.simdEulerAngles = [-0.25 * (1 - loosen), 0, cordAngle * (i == 0 ? 1 : 0.8) - roll + spread * 0.1]
        }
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

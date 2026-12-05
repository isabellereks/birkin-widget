import Metal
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
/// The leather colour after the owner's tint.
struct TintedLeather { let color: NSColor }

@MainActor
final class BagRig {
    static let hitMask = 1 << 1
    static let iconMask = 1 << 2

    /// Distance from the bottom of the bag to the top of the handles.
    static let handleTop: Float = 1.10
    /// Where the pivot sits in the scene.
    static let pivotBase = SIMD3<Float>(0, 0.5, 0)
    /// The front of the flap tilts back to follow the front panel.
    nonisolated static let dropTilt: Float = -0.27
    /// Squeezes the model's width to a real B30's proportions (measured from photos).
    nonisolated static let widthScale: Float = 0.98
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
    /// The handle arcs, hinged where they meet the panels so they can flop.
    private let frontArc = SCNNode()
    private let backArc = SCNNode()
    private static let handleBase: Float = 0.69
    private static let handleBaseZ: Float = 0.05
    /// Rolled handles ~1 cm across.
    private static let handleRadius: Float = 0.0175
    private static let frontArcOrigin = SIMD3<Float>(0, 0.69, 0.05)
    private let flapHinge = SCNNode()
    private let dropHinge = SCNNode()
    private var sangles: [(node: SCNNode, base: SIMD3<Float>, side: Float)] = []
    private let touret = SCNNode()
    private let twistBar = SCNNode()
    private let sangleFrame = SCNNode()
    /// Leather joining the back of the rim to the flap's hinge, so there's no
    /// gap when the flap folds back (the flap is part of the back panel).
    private let hingeStrip = SCNNode()
    private var sangleTips: [(node: SCNNode, side: Float)] = []
    /// The lid's ends, bent down while it's closed and flattening as it lifts.
    private var lidEnds: [(node: SCNNode, side: Float)] = []
    private var slotHoles: [SCNNode] = []
    /// How far down the front of the flap the sangles and the touret sit.
    private static let sangleDrop: Float = 0.165
    private static let touretDrop: Float = 0.18
    /// The lid is flat across the middle; its ends bend down by this angle.
    nonisolated private static let lidWing: CGFloat = 0.33
    nonisolated private static let lidDroop: Float = 0.2
    private let sangleRest = SIMD3<Float>(0, 0.744 - BagRig.sangleDrop * cos(0.27), 0.098 + BagRig.sangleDrop * sin(0.27))
    private let lockPivot = SCNNode()
    /// Keychain charm: clipped to the right handle leg on the Birkin, or
    /// wherever a design says.
    private let charmPivot = SCNNode()
    private let fur = SCNMaterial()
    private var charmMount = CharmMount(position: [0.168, 0.79, 0.112], side: 0, lean: 0.4)
    private(set) var charm: Charm = .none
    private var lastFrontTilt: Float = 0
    private let clochePivot = SCNNode()

    private let leather = SCNMaterial()
    private let trim = SCNMaterial()
    private let interior = SCNMaterial()
    private let metal = SCNMaterial()
    private let edge = SCNMaterial()
    private let thread = SCNMaterial()
    /// Handles get their own copy with deeper grain, so it reads on the thin rolls.
    private let handleLeather = SCNMaterial()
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
    private let hingeRest = SIMD3<Float>(0, 0.744, -0.062)
    private let touretRest = SIMD3<Float>(0, 0.744 - BagRig.touretDrop * cos(0.27), 0.098 + BagRig.touretDrop * sin(0.27))
    /// Both hang from one leather loop round the handle leg: the clochette
    /// from its left side, the padlock from its right, side by side.
    /// Set from the actual handle shape, so the strap really wraps the handle.
    private var loopCentre = SIMD3<Float>(-0.165, 0.8, 0.114)
    private var loopAxis = SIMD3<Float>(0, 1, 0)
    private var clocheRest = SIMD3<Float>(-0.177, 0.79, 0.11)
    private var lockRest = SIMD3<Float>(-0.152, 0.79, 0.11)
    /// Both rest against the sloped front panel (open or closed), so they lean out.
    private let clocheRestTilt: Float = -0.3

    let style: BagStyle
    /// The bag being drawn, when it isn't a Birkin.
    private let design: BagDesign?
    /// The bag's own scale (proportions of the Birkin size, or the design's
    /// display scale). The controller multiplies its squash and hover into this.
    let baseScale: SIMD3<Float>
    /// Where dropped files start falling from and vanish, in bag space.
    let dropStartY: Float
    let mouthY: Float

    init(style: BagStyle = .birkin30) {
        self.style = style
        design = BagDesigns.make(style)
        let hang: Float
        if let design {
            baseScale = SIMD3(repeating: design.displayScale)
            hang = design.hangTop * design.displayScale
            dropStartY = design.dropStartY
            mouthY = design.mouthY
        } else {
            baseScale = style.birkinProportions * SIMD3(Self.widthScale, 1, 1)
            hang = Self.handleTop * baseScale.y
            dropStartY = 1.2
            mouthY = 0.3
        }
        setUpScene()
        bag.simdPosition = [0, -hang, 0]
        bag.simdScale = baseScale
        setUpMaterials()
        if let design {
            design.build(BagKit(root: bag, leather: leather, trim: trim, handleLeather: handleLeather,
                                interior: interior, flapInterior: flapInterior, metal: metal, edge: edge, thread: thread))
        } else {
            buildBody()
            buildHandles()
            buildFlap()
            buildHardware()
            buildClochette()
            buildSideBands()
        }
        buildDustBag()
        if let design { charmMount = design.charmMount }
        charmPivot.simdPosition = charmMount.position
        if design == nil {
            // Rides on the front handle, like the clochette.
            charmPivot.simdPosition = charmMount.position - Self.frontArcOrigin
            frontArc.addChildNode(charmPivot)
        } else {
            bag.addChildNode(charmPivot)
        }
        fur.lightingModel = .physicallyBased
        fur.roughness.contents = NSNumber(value: 1)
        fur.metalness.contents = NSNumber(value: 0)
        fur.normal.contents = Textures.cotton()
        fur.normal.intensity = 1
        fur.normal.wrapS = .repeat
        fur.normal.wrapT = .repeat
        fur.normal.contentsTransform = SCNMatrix4MakeScale(3, 3, 1)
        fur.fresnelExponent = 0
        // Extruded shapes are only tessellated when first drawn: draw once,
        // tiny and off screen, so their real vertices can be re-mapped too.
        let warm = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        warm.scene = scene
        warm.pointOfView = camera
        _ = warm.snapshot(atTime: 0, with: CGSize(width: 8, height: 8), antialiasingMode: .none)
        remapLeatherUVs()
        collectShapeFixes()
        bag.enumerateHierarchy { node, _ in node.categoryBitMask = Self.hitMask }
        bag.addChildNode(icons)
        bag.addChildNode(makeContactShadow())
        pose(open: 0, dropAngle: Self.dropTilt, lockAngle: 0, clocheAngle: 0, roll: 0)
        setDust(1)
    }

    // MARK: - Appearance

    private var appliedFinish: (LeatherTexture, Hardware)?

    func apply(leather base: Leather, tint: Tint = .none, texture: LeatherTexture, hardware: Hardware,
               stitching: Stitching = .toneOnTone, animated: Bool = false) {
        let color = TintedLeather(color: tint.apply(to: base.color))
        // Only the colour changed (a swatch, or dragging the tint sliders):
        // repaint, without rebuilding materials and their shaders.
        if let (t, h) = appliedFinish, t == texture, h == hardware {
            // Colours fade into each other rather than snapping.
            SCNTransaction.begin()
            SCNTransaction.animationDuration = animated ? 0.28 : 0
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            paint(color.color, stitching: stitching)
            SCNTransaction.commit()
            return
        }
        appliedFinish = (texture, hardware)
        let normal = Textures.normalMap(for: texture)
        // Every leather part is mapped at true size now, so straps and flap
        // share the body's grain.
        for (material, tiling) in [(leather, texture.tiling), (trim, texture.tiling)] {
            material.diffuse.contents = color.color
            material.roughness.contents = Textures.roughnessMap(for: texture)
            material.roughness.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
            material.roughness.wrapS = .repeat
            material.roughness.wrapT = .repeat
            material.ambientOcclusion.contents = Textures.occlusionMap(for: texture)
            material.ambientOcclusion.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
            material.ambientOcclusion.wrapS = .repeat
            material.ambientOcclusion.wrapT = .repeat
            material.multiply.contents = Textures.mottle()
            material.multiply.contentsTransform = SCNMatrix4MakeScale(tiling * 0.12, tiling * 0.12, 1)
            material.multiply.wrapS = .repeat
            material.multiply.wrapT = .repeat
            // Never exactly zero: one shader for every leather, so switching
            // to a glossy one doesn't stall on a shader compile.
            material.clearCoat.contents = NSNumber(value: max(0.002, Double(texture.clearCoat)))
            material.clearCoatRoughness.contents = NSNumber(value: 0.12)
            material.normal.contents = normal
            material.normal.intensity = texture.normalIntensity
            material.normal.contentsTransform = SCNMatrix4MakeScale(tiling, tiling, 1)
        }
        interior.diffuse.contents = (color.color.blended(withFraction: 0.5, of: NSColor(srgbRed: 0.42, green: 0.38, blue: 0.4, alpha: 1)) ?? color.color).blended(withFraction: 0.3, of: .black)
        interior.normal.contents = normal
        interior.normal.intensity = texture.normalIntensity * 0.7
        interior.normal.contentsTransform = SCNMatrix4MakeScale(texture.tiling * 0.3, texture.tiling * 0.3, 1)
        edge.diffuse.contents = color.color.blended(withFraction: 0.18, of: .black)
        // Tone-on-tone thread, a touch lighter than the leather.
        thread.diffuse.contents = stitching.color(on: color.color)
        metal.diffuse.contents = hardware.color
        metal.roughness.contents = NSNumber(value: Double(hardware.roughness))
        mirror(leather, into: handleLeather)
        let handleTiling = texture.tiling * 1.25
        handleLeather.normal.intensity = min(1, texture.normalIntensity * 1.9)
        // Handles are handled leather: dry and matte, no sheen.
        handleLeather.roughness.contents = NSNumber(value: 0.97)
        handleLeather.clearCoat.contents = NSNumber(value: 0)
        handleLeather.fresnelExponent = 0
        handleLeather.normal.contentsTransform = SCNMatrix4MakeScale(handleTiling, handleTiling, 1)
        handleLeather.roughness.contentsTransform = SCNMatrix4MakeScale(handleTiling, handleTiling, 1)
        handleLeather.ambientOcclusion.contentsTransform = SCNMatrix4MakeScale(handleTiling, handleTiling, 1)
        mirror(trim, into: flapTrim)
        mirror(interior, into: flapInterior)
        // The flap's underside is lined in chèvre (goatskin) in the same colour,
        // a shade deeper, with its own fine grain whatever the outside leather.
        let lining = Textures.normalMap(for: .chevre)
        let liningTiling = LeatherTexture.chevre.tiling * 0.35
        // Same colour as the outside, a shade deeper, never grey.
        flapInterior.diffuse.contents = color.color.blended(withFraction: 0.14, of: .black) ?? color.color
        flapInterior.normal.contents = lining
        flapInterior.normal.intensity = 0.6
        flapInterior.normal.contentsTransform = SCNMatrix4MakeScale(liningTiling, liningTiling, 1)
        flapInterior.ambientOcclusion.contents = Textures.occlusionMap(for: .chevre)
        flapInterior.ambientOcclusion.contentsTransform = SCNMatrix4MakeScale(liningTiling, liningTiling, 1)
        flapInterior.roughness.contents = NSNumber(value: 0.8)
        flapInterior.clearCoat.contents = NSNumber(value: 0)
        syncShapeMaterials()
        fur.diffuse.contents = color.color.blended(withFraction: 0.12, of: .white) ?? color.color
    }

    // MARK: - Keychain

    func setCharm(_ charm: Charm) {
        guard charm != self.charm else { return }
        self.charm = charm
        charmPivot.childNodes.forEach { $0.removeFromParentNode() }
        guard let node = CharmBuilder.make(charm, metal: metal, fur: fur) else { return }
        node.enumerateHierarchy { n, _ in n.categoryBitMask = Self.hitMask }
        charmPivot.addChildNode(node)
    }

    /// - angle: the charm pendulum's world angle; roll: the bag's swing.
    func poseCharm(angle: Float, roll: Float, dust: Float) {
        charmPivot.isHidden = dust < 0.7 || charm == .none
        let swing = angle - roll
        if charmMount.side == 0 {
            // On the front: leans out over the panel, swings side to side.
            let tilt = -charmMount.lean - (design == nil ? lastFrontTilt : 0)
            charmPivot.simdOrientation = simd_quatf(angle: tilt, axis: [1, 0, 0])
                * simd_quatf(angle: swing, axis: [0, 0, 1])
        } else {
            // On a side: free to swing outwards, cushioned against the bag.
            let s = charmMount.side
            var out = -s * swing
            let rest = charmMount.lean
            if out < rest { out = rest - (rest - out) * 0.12 }
            charmPivot.simdOrientation = simd_quatf(angle: -s * out, axis: [0, 0, 1])
                * simd_quatf(angle: -0.12, axis: [1, 0, 0])
        }
    }

    private func paint(_ c: NSColor, stitching: Stitching) {
        // The pompom is dyed to match, a touch lighter and softer.
        fur.diffuse.contents = c.blended(withFraction: 0.12, of: .white) ?? c
        for m in [leather, trim, handleLeather, flapTrim] { m.diffuse.contents = c }
        let inside = (c.blended(withFraction: 0.5, of: NSColor(srgbRed: 0.42, green: 0.38, blue: 0.4, alpha: 1)) ?? c)
            .blended(withFraction: 0.3, of: .black)
        interior.diffuse.contents = inside
        edge.diffuse.contents = c.blended(withFraction: 0.18, of: .black)
        thread.diffuse.contents = stitching.color(on: c)
        flapInterior.diffuse.contents = c.blended(withFraction: 0.14, of: .black) ?? c
        for pair in shapeCopies { pair.copy.diffuse.contents = pair.original.diffuse.contents }
    }

    /// Extruded shapes (flap, tabs) stretch the whole texture over their
    /// bounding box and aren't tessellated until drawn, so instead each gets
    /// its own copy of the leather scaled to its real size.
    private var shapeFixes: [(node: SCNNode, originals: [SCNMaterial], size: SIMD2<Float>)] = []
    private var shapeCopies: [(original: SCNMaterial, copy: SCNMaterial)] = []

    private func collectShapeFixes() {
        let leatherish: [SCNMaterial] = [leather, trim, flapTrim, flapInterior]
        bag.enumerateHierarchy { node, _ in
            guard let shape = node.geometry as? SCNShape,
                  shape.materials.contains(where: { m in leatherish.contains { $0 === m } }),
                  let path = shape.path else { return }
            let b = path.bounds
            shapeFixes.append((node, shape.materials, [Float(max(b.width, 0.001)), Float(max(b.height, 0.001))]))
        }
    }

    private func syncShapeMaterials() {
        shapeCopies.removeAll()
        for fix in shapeFixes {
            fix.node.geometry?.materials = fix.originals.map { original in
                guard let copy = original.copy() as? SCNMaterial else { return original }
                // Matched by eye to the body's grain size.
                let scale = SCNMatrix4MakeScale(CGFloat(fix.size.x) * 2.5, CGFloat(fix.size.y) * 2.5, 1)
                for prop in [copy.diffuse, copy.normal, copy.roughness, copy.ambientOcclusion] {
                    prop.contentsTransform = SCNMatrix4Mult(scale, prop.contentsTransform)
                }
                shapeCopies.append((original, copy))
                return copy
            }
        }
    }

    // MARK: - Pose

    /// - open: 0 closed … 1 fully open.
    /// - lockAngle / clocheAngle: world angles of the dangling pieces.
    /// - roll: current swing of the bag, so dangling pieces hang straight down.
    /// How far the lid has rolled back (radians) at a given opening progress.
    /// Comes to rest just past upright, behind the handles.
    nonisolated static func lidAngle(open a: Float) -> Float {
        -3.3 * smoothstep(0.12, 1.0, a)
    }

    /// Angle of the front of the flap relative to the lid. Lifting the flap by
    /// its front edge unfolds it, so it ends as one flat panel standing up
    /// behind the handles with its underside showing.
    /// The physics springs towards this so the leather sways and settles.
    nonisolated static func dropTarget(open a: Float) -> Float {
        // The flap is stiff leather: it swings back as one piece, so the front
        // keeps its angle to the lid (the physics adds only a little give).
        dropTilt
    }

    /// - open: 0 closed … 1 fully open.
    /// - dropAngle: current angle of the front of the flap (sprung, see `dropTarget`).
    /// - lockAngle / clocheAngle: world angles of the dangling pieces.
    /// - roll: current swing of the bag, so dangling pieces hang straight down.
    func pose(open a: Float, dropAngle: Float, lockAngle: Float, clocheAngle: Float, roll: Float,
              frontHandleTilt: Float = 0, backHandleTilt: Float = 0, full: Float = 0, flapFlex: Float = 0,
              lockLift: Float = 0, clocheLift: Float = 0) {
        if let design {
            design.pose(BagPose(open: a, roll: roll, lockAngle: lockAngle, clocheAngle: clocheAngle,
                                lockLift: lockLift, clocheLift: clocheLift, frontHandleTilt: frontHandleTilt,
                                backHandleTilt: backHandleTilt, full: full, flapFlex: flapFlex))
            return
        }
        let twist = smoothstep(0.0, 0.12, a)
        let lift = smoothstep(0.2, 0.6, a)
        let mouth = smoothstep(0.35, 0.95, a)

        // 1. The touret's bar turns from upright (locked) to flat, in line with
        //    the slots in the sangle tips.
        twistBar.simdEulerAngles = [0, 0, .pi / 2 * (1 - twist)]

        // 2. Each sangle lifts off the touret, and once the flap is out from
        //    under it, settles flat against the front of the bag (sangles are
        //    attached to the body, not the flap).
        // The front panel stands up straighter and moves forward as the bag
        // opens; the sangles and touret ride on it.
        let settle = smoothstep(0.3, 0.65, a)
        let panelTilt = Self.dropTilt * (1 - 0.35 * mouth)
        // Ride on the front panel as it moves forward; once the flap is out from
        // under them they come down only as far as the panel's surface.
        sangleFrame.simdPosition = sangleRest + SIMD3(0, 0, 0.02 * mouth - 0.008 * settle)
        sangleFrame.simdEulerAngles = [panelTilt, 0, 0]
        // 2. Each sangle tip lifts straight off the bar, swings aside, and
        //    comes to rest flat beside the touret.
        let tipLift = smoothstep(0.1, 0.24, a)
        let aside = smoothstep(0.18, 0.4, a)
        let down = smoothstep(0.34, 0.6, a)
        for s in sangles {
            let up = tipLift * (1 - down)
            s.node.simdPosition = s.base + SIMD3(0, 0, 0.03 * up)
            s.node.simdEulerAngles = [0, s.side * 0.26 * up, 0]
        }
        for t in sangleTips {
            t.node.simdPosition = [t.side * 0.2 * aside, 0, 0]
        }
        for hole in slotHoles { hole.isHidden = aside < 0.35 }

        // While the flap is moving it doesn't write depth, so the handles
        // (drawn after it) stay in front instead of being sliced through.
        let passing = a > 0.02 && a < 0.98
        if flapTrim.writesToDepthBuffer == passing {
            flapTrim.writesToDepthBuffer = !passing
            flapInterior.writesToDepthBuffer = !passing
            for pair in shapeCopies where pair.original === flapTrim || pair.original === flapInterior {
                pair.copy.writesToDepthBuffer = !passing
            }
        }

        // 3. The flap rolls back; its front hangs and swings from the crease.
        flapHinge.simdPosition = hingeRest + SIMD3(0, 0, -0.03 * mouth)
        hingeStrip.simdPosition = hingeRest + SIMD3(0, -0.012, 0.004 - 0.03 * mouth)
        flapHinge.simdEulerAngles = [Self.lidAngle(open: a) + flapFlex * (1 - lift), 0, 0]
        dropHinge.simdEulerAngles = [dropAngle, 0, 0]
        let flatten = smoothstep(0.06, 0.35, a)
        for end in lidEnds { end.node.simdEulerAngles = [0, 0, -end.side * Self.lidDroop * (1 - flatten)] }

        // 4. The gussets unfold and the panels part, taking the handles with them.
        for mesh in blended { mesh.set(mouth, full: full) }
        frontHandle.simdPosition = [0, 0, 0.03 * mouth]
        backHandle.simdPosition = [0, 0, -0.03 * mouth]
        // Handles pivot at their bases: once the flap is off them the front one
        // flops forward and the back one leans back (sprung, see BagPhysics).
        frontArc.simdEulerAngles = [frontHandleTilt, 0, 0]
        lastFrontTilt = frontHandleTilt
        backArc.simdEulerAngles = [backHandleTilt, 0, 0]
        touret.simdPosition = touretRest + SIMD3(0, 0, 0.02 * mouth)
        touret.simdEulerAngles = [Self.dropTilt * (1 - 0.35 * mouth), 0, 0]

        // Padlock hangs from the handle beside the clochette, resting on the flap.
        // (These hang from the front handle, so they ride along as it flops and
        // counter-rotate to keep hanging down.)
        lockPivot.simdPosition = lockRest - Self.frontArcOrigin
        lockPivot.simdOrientation = simd_quatf(angle: clocheRestTilt - lockLift - frontHandleTilt, axis: [1, 0, 0])
            * simd_quatf(angle: lockAngle - roll + 0.06, axis: [0, 0, 1])

        // The clochette rests on the flap; once the flap lifts it hangs free.
        clochePivot.simdPosition = clocheRest - Self.frontArcOrigin
        clochePivot.simdOrientation = simd_quatf(angle: clocheRestTilt - clocheLift - frontHandleTilt, axis: [1, 0, 0])
            * simd_quatf(angle: clocheAngle - roll - 0.03, axis: [0, 0, 1])
    }

    private func mirror(_ src: SCNMaterial, into dst: SCNMaterial) {
        dst.lightingModel = src.lightingModel
        for (s, d) in [(src.diffuse, dst.diffuse), (src.roughness, dst.roughness), (src.metalness, dst.metalness),
                       (src.normal, dst.normal), (src.multiply, dst.multiply), (src.ambientOcclusion, dst.ambientOcclusion), (src.clearCoat, dst.clearCoat),
                       (src.clearCoatRoughness, dst.clearCoatRoughness)] {
            d.contents = s.contents
            d.intensity = s.intensity
            d.contentsTransform = s.contentsTransform
            d.wrapS = s.wrapS
            d.wrapT = s.wrapT
            d.mipFilter = .linear
        }
    }

    // MARK: - Scene

    private func setUpScene() {
        scene.background.contents = NSColor.clear
        scene.lightingEnvironment.contents = Textures.environment()
        scene.lightingEnvironment.intensity = 0.82

        let cam = SCNCamera()
        // Wider view for the roomier window; the bag stays the same size on screen.
        cam.fieldOfView = 25.11
        cam.zNear = 0.1
        cam.zFar = 30
        // Soft contact shadows in creases, under the flap and around hardware.
        cam.screenSpaceAmbientOcclusionIntensity = 0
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
        light.intensity = 1000
        light.color = NSColor(srgbRed: 0.98, green: 0.98, blue: 1.0, alpha: 1)
        light.castsShadow = true
        light.shadowMapSize = CGSize(width: 1024, height: 1024)
        light.shadowRadius = 10
        light.shadowSampleCount = 4
        light.shadowColor = NSColor(white: 0, alpha: 0.3)
        light.shadowBias = 2
        light.orthographicScale = 1.4
        light.zNear = 0.1
        light.zFar = 20
        light.automaticallyAdjustsShadowProjection = false
        key.light = light
        // Upper left and in front, like a soft studio window: the front reads
        // bright, the gussets and base fall gently into shade.
        key.simdPosition = [-3, 4.6, 4.4]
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
        bag.simdScale = [Self.widthScale, 1, 1]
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
        metal.roughness.contents = NSNumber(value: 0.2)
    }

    // MARK: - Body

    /// Width at height y, measured from photos of real B30s: the sides flare
    /// out low down (the leather slumps over the base), most of it in the
    /// bottom quarter, then rise almost straight to ~90% of the base width
    /// under the flap. The base seam tucks in just at the bottom.
    nonisolated private static func width(_ y: Float) -> Float {
        let flare = 0.8995 + 0.15 * exp(-y / 0.1925)
        let tuck = 0.06 * (1 - smoothstep(0, 0.07, y))
        return flare - tuck
    }

    /// Depth (front to back) every 0.077 up from the base, measured from side
    /// photos: a bell, not a triangle. The gusset stays full through the lower
    /// third, then folds in steeply to ~4 cm under the flap.
    nonisolated private static let depthKnots: [Float] = [0.502, 0.528, 0.515, 0.482, 0.43, 0.376, 0.308, 0.236, 0.182, 0.14, 0.11]

    nonisolated private static func depth(_ y: Float) -> Float {
        let k = depthKnots
        let u = min(Float(k.count - 1) - 1e-4, max(0, y / 0.077))
        let i = Int(u), t = u - Float(i)
        let p0 = k[max(0, i - 1)], p1 = k[i], p2 = k[min(k.count - 1, i + 1)], p3 = k[min(k.count - 1, i + 2)]
        // Catmull-Rom, so the panels stay smooth.
        let a = 2 * p1, b = p2 - p0, c = 2 * p0 - 5 * p1 + 4 * p2 - p3, d = 3 * p1 - p0 - 3 * p2 + p3
        return 0.5 * (a + b * t + c * t * t + d * t * t * t)
    }

    /// How far the front and back panels lean back at height y.
    nonisolated private static func lean(_ y: Float) -> Float {
        let e: Float = 0.012
        return atan((depth(y - e) - depth(y + e)) / 2 / (2 * e))
    }

    /// The top line arches: beyond the flat middle of the lid the body's top
    /// corners come down with the lid's ends, fading out toward the sangle.
    nonisolated private static func arch(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let over = max(0, abs(p.x) - Float(lidWing))
        guard over > 0 else { return p }
        var q = p
        q.y -= over * tan(lidDroop) * smoothstep(0.6, 0.733, p.y)
        return q
    }

    nonisolated private static func pinch(_ y: Float) -> Float {
        0.05 * min(1, max(0, (y - 0.12) / (0.733 - 0.12)))
    }

    /// Soft, handled leather: the gussets belly out low and fold in diagonal
    /// creases toward the top; the panels have a few shallow dents. Baked into
    /// the shell so it costs nothing per frame.
    nonisolated static func relief(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let y = p.y
        guard y > 0.03 && y < 0.725 else { return p }
        let edge = smoothstep(0.03, 0.09, y) * (1 - smoothstep(0.66, 0.725, y))
        let hw = max(0.05, width(y) / 2), hd = max(0.05, depth(y) / 2)
        let sideness = smoothstep(0.82, 0.97, abs(p.x) / hw)
        var q = p
        if sideness > 0 {
            let zf = min(1, abs(p.z) / hd)
            let middle = 1 - zf * zf
            // Belly: the lower gusset sags outward.
            let belly = 0.004 * sin(min(1, y / 0.62) * .pi) * (1 - smoothstep(0.35, 0.62, y) * 0.6) * middle
            // The pleat: a narrow inward fold down the middle of the gusset,
            // deepest at the top and dying out toward the base, with a soft
            // ridge either side of it.
            let az = abs(p.z)
            let rise = smoothstep(0.18, 0.7, y)
            // Shallow flat-bottomed channel between two crisp fold lines.
            // One soft centre crease near the top, fading a third of the way down.
            let crease = 0.007 * smoothstep(0.38, 0.72, y) * exp(-az * az / (0.014 * 0.014))
            let creases = crease + 0.0035 * rise * exp(-az * az / (0.04 * 0.04))
            q.x += (p.x > 0 ? 1 : -1) * sideness * edge * (belly - creases)
        }
        let panel = 1 - sideness
        if panel > 0 {
            // Two broad, shallow dents where the leather has relaxed.
            let u = p.x / hw
            let d1 = exp(-(pow((u - 0.35) / 0.3, 2) + pow((y - 0.3) / 0.12, 2))) * 0.004
            let d2 = exp(-(pow((u + 0.4) / 0.25, 2) + pow((y - 0.42) / 0.09, 2))) * 0.003
            q.z -= (p.z > 0 ? 1 : -1) * panel * edge * (d1 + d2) * (1 - smoothstep(0.85, 0.98, abs(u)))
        }
        return q
    }

    private static let closedSections: [Mesh.Section] = [
        .init(y: 0.000, w: width(0.02) - 0.022, d: depth(0.0) - 0.026, n: 10),
        .init(y: 0.007, w: width(0.02) - 0.004, d: depth(0.007) - 0.005, n: 13),
        .init(y: 0.020, w: width(0.02), d: depth(0.02), n: 14),
    ] + stride(from: Float(0.06), through: 0.733, by: 0.03).map { y in
        let yy = min(y, 0.733)
        return Mesh.Section(y: yy, w: width(yy), d: depth(yy), n: 14, pinch: pinch(yy), bulge: 0.007)
    } + [Mesh.Section(y: 0.733, w: width(0.733), d: depth(0.733), n: 14, pinch: pinch(0.733), bulge: 0.007)]

    /// Stuffed full: the body swells through the middle; the top stays slim.
    private static let fullSections: [Mesh.Section] = closedSections.map { s in
        // Swells through the lower and middle body only, clear of the flap.
        let swell = sin(min(1, max(0, s.y / 0.5)) * .pi)
        return Mesh.Section(y: s.y, w: s.w + 0.018 * swell, d: s.d + 0.1 * swell, n: s.n,
                            pinch: s.pinch * 0.7, bulge: s.bulge + 0.022 * swell)
    }

    /// Open: the gussets unfold and the mouth widens.
    private static let openSections: [Mesh.Section] = closedSections.map { s in
        guard s.y >= 0.42 else { return s }
        let t = (s.y - 0.42) / (0.733 - 0.42)
        return Mesh.Section(y: s.y, w: s.w + 0.004 * t, d: s.d + 0.06 * t, n: s.n, pinch: s.pinch * 0.75, bulge: s.bulge)
    }

    private func buildBody() {
        let body = BlendedMesh(
            Mesh.bagBodyMesh(Self.closedSections, segments: 256, inset: 0.022, liningFrom: 0.42, relief: Self.relief, warp: Self.arch),
            Mesh.bagBodyMesh(Self.openSections, segments: 256, inset: 0.022, liningFrom: 0.42, relief: Self.relief, warp: Self.arch),
            full: Mesh.bagBodyMesh(Self.fullSections, segments: 256, inset: 0.022, liningFrom: 0.42, relief: Self.relief, warp: Self.arch),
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
                                path.append(Self.arch(SIMD3(p.x, s.y, p.y) + out * 0.004))
                                normals.append(out)
                            } else {
                                // Just inside the seam, on the face of the panel.
                                let inward = SIMD3<Float>(-sx * 0.016, 0, 0)
                                path.append(Self.arch(SIMD3(p.x, s.y, p.y) + inward + SIMD3(0, 0, sz * (0.004 + s.bulge))))
                                normals.append([0, 0, sz])
                            }
                        }
                        if part == 0 { return Mesh.tubeMesh(path, radius: 0.0055, sides: 8) }
                        return Mesh.stitchesMesh(along: path, normals: normals, count: 54)
                    }
                    let seam = BlendedMesh(build(Self.closedSections), build(Self.openSections),
                                           full: build(Self.fullSections),
                                           materials: [part == 0 ? edge : thread])
                    bag.addChildNode(seam.node)
                    blended.append(seam)
                }
            }
        }

        // Saddle stitching along the base of the front and back panels.
        for sz: Float in [-1, 1] {
            let bx = Self.width(0.028) / 2 - 0.03, bz = sz * (Self.depth(0.028) / 2 + 0.003)
            let base = Mesh.stitches(
                along: [[-bx, 0.028, bz], [bx, 0.028, bz]],
                normals: [[0, 0, sz], [0, 0, sz]])
            base.materials = [thread]
            bag.addChildNode(SCNNode(geometry: base))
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

    /// Rolled handles about 10 cm high and ~11 cm apart, attached to each panel
    /// with a tab and two studs.
    private func buildHandles() {
        for (node, side) in [(frontHandle, Float(1)), (backHandle, Float(-1))] {
            var path: [SIMD3<Float>] = []
            let steps = 40
            for i in 0...steps {
                let a = Float(i) / Float(steps) * .pi
                // Tall, rounded arch. The front handle comes up through the
                // flap; the back one is stitched to the outside of the back panel.
                let base: Float = side > 0 ? 0.69 : 0.67
                let x = 0.167 * spow(cos(a), 0.8)
                let y = base + (Self.handleTop - base) * spow(sin(a), 0.58)
                // Seen from the side the two handles lean in towards each
                // other, ~3 cm apart at the top, as on the real bag.
                let lean = smoothstep(0.74, Self.handleTop, y)
                let z = side > 0
                    ? 0.05 + 0.07 * smoothstep(0.672, 0.705, y) - 0.068 * lean
                    : -(0.094 + 0.015 * (1 - smoothstep(0.67, 0.76, y)) - 0.044 * lean)
                path.append([x, y, z])
            }
            if side > 0 {
                // The clochette strap wraps the front handle's left leg at its base,
                // just where it comes out of the flap.
                let targetY: Float = 0.716
                var anchor = path[path.count - 1], axis = SIMD3<Float>(0, 1, 0)
                for i in stride(from: path.count - 1, to: 0, by: -1) where path[i].x <= 0 {
                    let lo = path[i], hi = path[i - 1]
                    if lo.y <= targetY && hi.y >= targetY {
                        let t = (targetY - lo.y) / max(1e-5, hi.y - lo.y)
                        anchor = lo + (hi - lo) * t
                        axis = simd_normalize(hi - lo)
                        break
                    }
                }
                loopCentre = anchor
                loopAxis = axis
                // Straps hang from the front of the band, one each side.
                // Strap tops start inside the band, so they come straight out of it.
                clocheRest = loopCentre + SIMD3(-0.02, 0.006, -0.006)
                lockRest = loopCentre + SIMD3(0.024, 0.006, -0.006)
            }
            let handle = Mesh.tube(path, radius: Self.handleRadius, sides: 20)
            handle.materials = [handleLeather]
            let handleNode = SCNNode(geometry: handle)
            // Drawn after the flap, so while the flap swings past (through the
            // slits on a real Birkin) it passes behind the handles cleanly.
            handleNode.renderingOrder = 20
            let arc = side > 0 ? frontArc : backArc
            let pivot: SIMD3<Float> = side > 0 ? [0, Self.handleBase, Self.handleBaseZ] : [0, 0.67, -0.109]
            arc.simdPosition = pivot
            handleNode.simdPosition = -pivot
            arc.addChildNode(handleNode)
            node.addChildNode(arc)

            for x: Float in [-0.17, 0.17] where side < 0 {
                // Back: a stitched leather tab under each handle end, coming
                // to a point below, like the real bag (no visible studs).
                let p = NSBezierPath()
                p.move(to: NSPoint(x: -0.036, y: 0.04))
                p.line(to: NSPoint(x: 0.036, y: 0.04))
                p.line(to: NSPoint(x: 0.04, y: -0.04))
                p.line(to: NSPoint(x: 0, y: -0.086))
                p.line(to: NSPoint(x: -0.04, y: -0.04))
                p.close()
                let shape = SCNShape(path: p, extrusionDepth: 0.008)
                shape.chamferRadius = 0.0018
                shape.materials = [trim]
                let tab = SCNNode(geometry: shape)
                let tabY: Float = 0.64
                tab.simdPosition = [x, tabY, -(Self.depth(tabY) / 2 + 0.007 + 0.0045)]
                tab.simdEulerAngles = [Self.lean(tabY), 0, 0]
                node.addChildNode(tab)
                var outline: [SIMD3<Float>] = []
                outline.append([-0.028, 0.036, -0.0045])
                outline.append([-0.031, -0.036, -0.0045])
                outline.append([0, -0.072, -0.0045])
                outline.append([0.031, -0.036, -0.0045])
                outline.append([0.028, 0.036, -0.0045])
                let st = Mesh.stitches(along: outline, normals: Array(repeating: [0, 0, -1], count: outline.count),
                                       spacing: 0.009, length: 0.0065)
                st.materials = [thread]
                tab.addChildNode(SCNNode(geometry: st))
            }
            for x: Float in [-0.17, 0.17] where side > 0 {
                let tab = box(0.06, 0.075, 0.01, chamfer: 0.004, material: trim)
                tab.simdPosition = side > 0 ? [x, 0.69, 0.073] : [x, 0.662, -0.139]
                node.addChildNode(tab)
                for dy: Float in [-0.018, 0.018] {
                    let stud = SCNSphere(radius: 0.0075)
                    stud.segmentCount = 12
                    stud.materials = [metal]
                    let s = SCNNode(geometry: stud)
                    s.simdPosition = side > 0 ? [x, 0.69 + dy, 0.078] : [x, 0.662 + dy, -0.144]
                    s.simdScale = [1, 1, 0.5]
                    node.addChildNode(s)
                }
            }
            bag.addChildNode(node)
        }
    }

    // MARK: - Flap & sangles

    /// Flat leather piece cut from an outline, extruded to leather thickness.
    /// Element order: outer face, inner face, cut edge (+ chamfers).
    private func cutPiece(_ path: NSBezierPath, outer: SCNMaterial, inner: SCNMaterial,
                          outerIsPositiveZ: Bool) -> SCNNode {
        path.windingRule = .evenOdd
        path.flatness = 0.002
        let shape = SCNShape(path: path, extrusionDepth: 0.02)
        shape.chamferRadius = 0.005
        let front = outerIsPositiveZ ? outer : inner
        let back = outerIsPositiveZ ? inner : outer
        shape.materials = [front, back, outer, front, back]
        let node = SCNNode(geometry: shape)
        node.renderingOrder = 10
        return node
    }

    private static func rect(_ r: NSRect, radius: CGFloat = 0) -> NSBezierPath {
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius)
    }

    private func buildFlap() {
        flapHinge.simdPosition = hingeRest
        bag.addChildNode(flapHinge)
        let wing = Float(Self.lidWing)
        let strip = box(CGFloat(2 * wing), 0.034, 0.03, chamfer: 0.008, material: trim)
        hingeStrip.addChildNode(strip)
        // Its ends bend down with the lid's.
        for side: Float in [-1, 1] {
            let bend = SCNNode()
            bend.simdPosition = [side * wing, 0, 0]
            bend.simdEulerAngles = [0, 0, -side * Self.lidDroop]
            let end = box(0.475 - CGFloat(wing) + 0.008, 0.034, 0.03, chamfer: 0.008, material: trim)
            end.simdPosition = [side * (0.475 - wing - 0.008) / 2, 0, 0]
            bend.addChildNode(end)
            hingeStrip.addChildNode(bend)
        }
        hingeStrip.simdPosition = hingeRest + SIMD3(0, -0.012, 0.004)
        bag.addChildNode(hingeStrip)

        // Lid. Cut with notches where the front handle comes through and slots
        // for the back handle, and angled ears at the front corners.
        // Drawn in (x, distance from hinge), then laid flat. Its ends fold
        // down over the gussets, so the top line arches like the real bag's.
        let depth: CGFloat = 0.168, half: CGFloat = 0.47
        let lidPath = NSBezierPath()
        lidPath.move(to: NSPoint(x: -Self.lidWing, y: 0))
        lidPath.line(to: NSPoint(x: Self.lidWing, y: 0))
        lidPath.line(to: NSPoint(x: Self.lidWing, y: depth))
        // Right notch, centre tab, left notch.
        for (outer, inner) in [(CGFloat(0.31), CGFloat(0.23)), (-0.23, -0.31)] {
            lidPath.line(to: NSPoint(x: outer, y: depth))
            lidPath.line(to: NSPoint(x: outer, y: depth - 0.045))
            lidPath.curve(to: NSPoint(x: inner, y: depth - 0.045),
                          controlPoint1: NSPoint(x: outer, y: depth - 0.065),
                          controlPoint2: NSPoint(x: inner, y: depth - 0.065))
            lidPath.line(to: NSPoint(x: inner, y: depth))
        }
        lidPath.line(to: NSPoint(x: -Self.lidWing, y: depth))
        lidPath.close()
        // Slot for the touret.
        lidPath.append(Self.rect(NSRect(x: -0.026, y: depth - 0.034, width: 0.052, height: 0.012), radius: 0.004))
        let lid = cutPiece(lidPath, outer: flapTrim, inner: flapInterior, outerIsPositiveZ: false)
        lid.simdEulerAngles = [.pi / 2, 0, 0]
        flapHinge.addChildNode(lid)
        let lidStitch = Mesh.stitches(along: [[-wing, 0.0105, 0.012], [wing, 0.0105, 0.012]],
                                      normals: Array(repeating: [0, 1, 0], count: 2))
        lidStitch.materials = [thread]
        let lidStitchNode = SCNNode(geometry: lidStitch)
        lidStitchNode.renderingOrder = 5
        flapHinge.addChildNode(lidStitchNode)
        // The ends, each with an angled ear at the front corner, bent down.
        let span = half - Self.lidWing
        for side: CGFloat in [-1, 1] {
            let hinge = SCNNode()
            hinge.simdPosition = [Float(side) * wing, 0, 0]
            hinge.simdEulerAngles = [0, 0, -Float(side) * Self.lidDroop]
            flapHinge.addChildNode(hinge)
            lidEnds.append((hinge, Float(side)))
            let p = NSBezierPath()
            p.move(to: NSPoint(x: -side * 0.004, y: 0))
            p.line(to: NSPoint(x: side * span, y: 0))
            p.line(to: NSPoint(x: side * span, y: depth - 0.075))
            p.line(to: NSPoint(x: side * (span - 0.07), y: depth))
            p.line(to: NSPoint(x: -side * 0.004, y: depth))
            p.close()
            let end = cutPiece(p, outer: flapTrim, inner: flapInterior, outerIsPositiveZ: false)
            end.simdEulerAngles = [.pi / 2, 0, 0]
            hinge.addChildNode(end)
            let e = Float(side) * Float(span - 0.014)
            let st = Mesh.stitches(along: [[0, 0.0105, 0.012], [e, 0.0105, 0.012], [e, 0.0105, 0.14]],
                                   normals: Array(repeating: [0, 1, 0], count: 3))
            st.materials = [thread]
            let stNode = SCNNode(geometry: st)
            stNode.renderingOrder = 5
            hinge.addChildNode(stNode)
        }
        // How far the front edge drops at the very ends.
        let sag = CGFloat(Float(span) * sin(Self.lidDroop))

        // Front of the flap (~8 cm), hinged along the lid's front edge, with
        // rounded bottom corners and the slot the touret comes up through.
        dropHinge.simdPosition = [0, 0, Float(depth) - 0.008]
        flapHinge.addChildNode(dropHinge)
        let dropPath = NSBezierPath()
        let tabs: [(CGFloat, CGFloat)] = [(-0.41, -0.215), (-0.125, 0.125), (0.215, 0.41)]
        let band: CGFloat = -0.14, tabBottom: CGFloat = -0.25, cut: CGFloat = 0.024
        dropPath.move(to: NSPoint(x: -half, y: -sag))
        dropPath.line(to: NSPoint(x: -half, y: -0.075))
        dropPath.line(to: NSPoint(x: -0.41, y: band))
        for (index, (x0, x1)) in tabs.enumerated() {
            if index > 0 {
                // Pointed leather tab under each handle hole.
                let mid = (tabs[index - 1].1 + x0) / 2
                dropPath.line(to: NSPoint(x: mid - 0.028, y: band))
                dropPath.line(to: NSPoint(x: mid - 0.028, y: band - 0.075))
                dropPath.line(to: NSPoint(x: mid, y: tabBottom + 0.006))
                dropPath.line(to: NSPoint(x: mid + 0.028, y: band - 0.075))
                dropPath.line(to: NSPoint(x: mid + 0.028, y: band))
            }
            dropPath.line(to: NSPoint(x: x0, y: band))
            dropPath.line(to: NSPoint(x: x0, y: tabBottom + cut))
            dropPath.line(to: NSPoint(x: x0 + cut, y: tabBottom))
            dropPath.line(to: NSPoint(x: x1 - cut, y: tabBottom))
            dropPath.line(to: NSPoint(x: x1, y: tabBottom + cut))
            dropPath.line(to: NSPoint(x: x1, y: band))
        }
        dropPath.line(to: NSPoint(x: 0.41, y: band))
        dropPath.line(to: NSPoint(x: half, y: -0.075))
        dropPath.line(to: NSPoint(x: half, y: -sag))
        dropPath.line(to: NSPoint(x: Self.lidWing, y: 0))
        dropPath.line(to: NSPoint(x: -Self.lidWing, y: 0))
        dropPath.close()
        dropPath.append(Self.rect(NSRect(x: -0.026, y: -CGFloat(Self.touretDrop) - 0.026, width: 0.052, height: 0.052), radius: 0.006))
        for cx in [CGFloat(-0.167), 0.167] {
            dropPath.append(NSBezierPath(ovalIn: NSRect(x: cx - 0.03, y: -0.068, width: 0.06, height: 0.056)))
        }
        let drop = cutPiece(dropPath, outer: flapTrim, inner: flapInterior, outerIsPositiveZ: true)
        dropHinge.addChildNode(drop)
        for cx: Float in [-0.167, 0.167] {
            let ring: [SIMD3<Float>] = (0...28).map { i in
                let t = Float(i) / 28 * 2 * .pi
                return [cx + 0.043 * cos(t), -0.04 + 0.04 * sin(t), 0.0105]
            }
            let ringStitch = Mesh.stitches(along: ring, normals: Array(repeating: [0, 0, 1], count: ring.count),
                                           spacing: 0.011, length: 0.007)
            ringStitch.materials = [thread]
            let node = SCNNode(geometry: ringStitch)
            node.renderingOrder = 5
            dropHinge.addChildNode(node)
        }
        let endSag = -0.012 - Float(sag) * 0.9
        var dropStitchPath: [SIMD3<Float>] = [[-0.456, endSag, 0.0105], [-wing, -0.012, 0.0105],
                                              [wing, -0.012, 0.0105], [0.456, endSag, 0.0105]]
        let dropStitch = Mesh.stitches(along: dropStitchPath, normals: Array(repeating: [0, 0, 1], count: 4))
        for (x0, x1) in tabs {
            let i: Float = 0.012, z: Float = 0.0105
            let l = Float(x0) + i, r = Float(x1) - i
            let bottom = Float(tabBottom) + i, c = Float(cut)
            dropStitchPath = [[l, -0.135, z], [l, bottom + c, z], [l + c, bottom, z], [r - c, bottom, z], [r, bottom + c, z], [r, -0.135, z]]
            let tabStitch = Mesh.stitches(along: dropStitchPath, normals: Array(repeating: [0, 0, 1], count: dropStitchPath.count))
            tabStitch.materials = [thread]
            let node = SCNNode(geometry: tabStitch)
            node.renderingOrder = 5
            dropHinge.addChildNode(node)
        }
        dropStitch.materials = [thread]
        let dropStitchNode = SCNNode(geometry: dropStitch)
        dropStitchNode.renderingOrder = 5
        dropHinge.addChildNode(dropStitchNode)

        // Sangles: attached to the body. They wrap round the sides, over the
        // closed flap, and run in to the touret. This frame matches the flap front.
        sangleFrame.simdPosition = sangleRest
        sangleFrame.simdEulerAngles = [Self.dropTilt, 0, 0]
        bag.addChildNode(sangleFrame)
        let slot = SCNMaterial()
        slot.diffuse.contents = NSColor(white: 0.06, alpha: 1)
        slot.lightingModel = .constant
        for side: Float in [-1, 1] {
            // Pivot at the side of the flap, where the sangle wraps round.
            let sangle = SCNNode()
            let base = SIMD3<Float>(side * 0.462, -0.015, 0.0145)
            let front = box(0.444, 0.056, 0.008, chamfer: 0.0035, material: trim)
            front.simdPosition = [side * -0.222, 0, 0]
            sangle.addChildNode(front)
            // Wraps round the corner and runs back along the side, tucking into
            // the gusset's fold.
            let wrap = box(0.008, 0.056, 0.04, chamfer: 0.0035, material: trim)
            wrap.simdPosition = [side * -0.01, 0, -0.018]
            sangle.addChildNode(wrap)
            for dy: Float in [-0.021, 0.021] {
                let row = Mesh.stitches(
                    along: [[side * -0.415, dy, 0.0045], [side * -0.006, dy, 0.0045]].map { SIMD3<Float>($0[0], $0[1], $0[2]) },
                    normals: [[0, 0, 1], [0, 0, 1]], spacing: 0.011, length: 0.0075)
                row.materials = [thread]
                sangle.addChildNode(SCNNode(geometry: row))
            }
            // Gold plate on the sangle's tip, with the slot that fits over the touret.
            let plateZ: Float = side > 0 ? 0.012 : 0.007
            // The tip (plate + slot) slides along the strap when the sangles part.
            let tip = SCNNode()
            sangle.addChildNode(tip)
            sangleTips.append((tip, side))
            let plate = box(0.188, 0.05, 0.0045, chamfer: 0.002, material: metal)
            plate.simdPosition = [side * -0.462 - (side > 0 ? 0 : 0.008), 0, plateZ]
            tip.addChildNode(plate)
            let hole = box(0.03, 0.009, 0.001, chamfer: 0.0004, material: slot)
            hole.simdPosition = [side * -0.462, 0, plateZ + 0.0025]
            tip.addChildNode(hole)
            slotHoles.append(hole)
            // Slim gold bar further out along the strap.
            let bar = box(0.015, 0.078, 0.01, chamfer: 0.004, material: metal)
            bar.simdPosition = [side * -0.162, 0.002, 0.008]
            sangle.addChildNode(bar)
            sangle.simdPosition = base
            sangleFrame.addChildNode(sangle)
            sangles.append((sangle, base, side))
        }
    }

    /// The sangle carries on round the side: a band lying on the side panel
    /// that runs back and disappears into the gusset's fold.
    private func buildSideBands() {
        // Exactly the height of the front strap where it wraps the corner.
        let y: Float = 0.744 - Self.sangleDrop * cos(0.27) - 0.015
        let w = Self.width(y) / 2, d = Self.depth(y) / 2, pinch = Self.pinch(y)
        func surface(_ z: Float, flat: Bool = false) -> Float {
            let zf = min(0.999, abs(z) / d)
            let round = pow(1 - pow(zf, 14), 1.0 / 14)
            let fold = pow(max(0, 1 - zf * zf), 1.5)
            return w * round * (1 - (flat ? 0 : pinch) * fold)
        }
        for side: Float in [-1, 1] {
            // One strap right across the side, from the front strap's corner
            // wrap to the back corner, bridging straight over the pleat.
            var outer: [SIMD3<Float>] = [], inner: [SIMD3<Float>] = []
            let n = 48
            for i in 0...n {
                let z = (d - 0.004) * (1 - 2 * Float(i) / Float(n))
                let x = surface(min(abs(z), d - 0.001), flat: true)
                outer.append([side * (x + 0.0085), y, z])
                inner.append([side * (x + 0.003), y, z])
            }
            let strap = Self.ribbon(outer: outer, inner: inner, height: 0.056, outward: [side, 0, 0])
            strap.materials = [trim]
            bag.addChildNode(SCNNode(geometry: strap))
            for dy: Float in [-0.021, 0.021] {
                let path = outer.map { $0 + SIMD3<Float>(side * 0.0008, dy, 0) }
                let stitch = Mesh.stitches(along: path, normals: Array(repeating: [side, 0, 0], count: path.count),
                                           spacing: 0.011, length: 0.0075)
                stitch.materials = [thread]
                bag.addChildNode(SCNNode(geometry: stitch))
            }
            addBackTip(side: side, y: y, halfWidth: w, halfDepth: d)
        }
    }

    /// The side strap rounds the back corner and ends on the back panel in a
    /// point, level with the handle tabs.
    private func addBackTip(side: Float, y: Float, halfWidth w: Float, halfDepth d: Float) {
        let L: Float = 0.145, h: Float = 0.028, tip: Float = 0.04, inset: Float = 0.008
        let s = -side  // runs in from the edge toward the centre
        let tab = NSBezierPath()
        tab.move(to: NSPoint(x: 0, y: CGFloat(-h)))
        tab.line(to: NSPoint(x: CGFloat(s * L), y: CGFloat(-h)))
        tab.line(to: NSPoint(x: CGFloat(s * (L + tip)), y: 0))
        tab.line(to: NSPoint(x: CGFloat(s * L), y: CGFloat(h)))
        tab.line(to: NSPoint(x: 0, y: CGFloat(h)))
        tab.close()
        let shape = SCNShape(path: tab, extrusionDepth: 0.006)
        shape.chamferRadius = 0.0015
        shape.materials = [trim]
        let node = SCNNode(geometry: shape)
        node.simdPosition = [side * (w - 0.004), y, -(d + 0.009)]
        node.simdEulerAngles = [Self.lean(y), 0, 0]
        bag.addChildNode(node)
        var outline: [SIMD3<Float>] = []
        outline.append([0, -h + inset, -0.0035])
        outline.append([s * L, -h + inset, -0.0035])
        outline.append([s * (L + tip - inset * 1.6), 0, -0.0035])
        outline.append([s * L, h - inset, -0.0035])
        outline.append([0, h - inset, -0.0035])
        let stitch = Mesh.stitches(along: outline, normals: Array(repeating: [0, 0, -1], count: outline.count),
                                   spacing: 0.01, length: 0.007)
        stitch.materials = [thread]
        node.addChildNode(SCNNode(geometry: stitch))
    }

    /// The pleat's two folded edges: thin rolls of leather running down from
    /// the top, sinking into the side as the pleat dies out.
    private func buildPleatFolds() {
        for side: Float in [-1, 1] {
            for sz: Float in [-1, 1] {
                var path: [SIMD3<Float>] = []
                let z = sz * 0.035
                for i in 0...30 {
                    let t = Float(i) / 30
                    let y = 0.715 - t * 0.42
                    let w = Self.width(y) / 2, d = Self.depth(y) / 2
                    let zf = min(0.999, abs(z) / d)
                    let round = pow(1 - pow(zf, 14), 1.0 / 14)
                    let fold = pow(max(0, 1 - zf * zf), 1.5)
                    let base = Self.relief([side * w * round * (1 - Self.pinch(y) * fold), y, z])
                    let sink = 0.004 * smoothstep(0.55, 1, t)
                    path.append(base + SIMD3<Float>(side * (0.0015 - sink), 0, 0))
                }
                let roll = Mesh.tube(path, radius: 0.0032, sides: 8)
                roll.materials = [leather]
                bag.addChildNode(SCNNode(geometry: roll))
            }
        }
    }

    /// SceneKit's boxes and extruded shapes squeeze the whole texture onto
    /// every face, so a long strap gets its grain stretched. Re-map every
    /// leather part flat in bag space (picking the plane each face is most
    /// facing), so the grain is the same real size everywhere.
    private func remapLeatherUVs() {
        let leatherish: Set<ObjectIdentifier> = [leather, trim, flapTrim, flapInterior].map(ObjectIdentifier.init)
            .reduce(into: []) { $0.insert($1) }
        bag.enumerateHierarchy { node, _ in
            guard let g = node.geometry,
                  g is SCNBox || g is SCNShape || g is SCNTube || g is SCNCylinder
                    || (design != nil && g.sources(for: .texcoord).isEmpty),
                  g.materials.contains(where: { leatherish.contains(ObjectIdentifier($0)) }),
                  let vs = g.sources(for: .vertex).first,
                  let ns = g.sources(for: .normal).first else { return }
            // Boxes, tubes and cylinders are stored as unit shapes and sized by
            // SceneKit; bake their real dimensions in.
            var size = SIMD3<Float>(1, 1, 1)
            if let b = g as? SCNBox { size = [Float(b.width), Float(b.height), Float(b.length)] }
            if let t = g as? SCNTube { size = [Float(t.outerRadius * 2), Float(t.height), Float(t.outerRadius * 2)] }
            if let c = g as? SCNCylinder { size = [Float(c.radius * 2), Float(c.height), Float(c.radius * 2)] }
            // Before their first draw primitives are unit-sized; afterwards
            // SceneKit may already hold them at real size. Only scale unit data.
            let raw = Self.floats3(vs)
            let extent = raw.reduce(SIMD3<Float>(repeating: 0)) { simd_max($0, simd_abs($1)) }
            if simd_reduce_max(simd_abs(extent - SIMD3<Float>(repeating: 0.5))) > 0.01 { size = [1, 1, 1] }
            let pos = raw.map { $0 * size }
            let nrm = Self.floats3(ns).map { simd_normalize($0 / size) }
            guard pos.count == nrm.count, !pos.isEmpty else { return }
            let toBag = simd_mul(simd_inverse(bag.simdWorldTransform), node.simdWorldTransform)
            var uv: [SIMD2<Float>] = []
            uv.reserveCapacity(pos.count)
            for i in pos.indices {
                let p4 = toBag * SIMD4<Float>(pos[i], 1)
                let n4 = toBag * SIMD4<Float>(nrm[i], 0)
                let p = SIMD3<Float>(p4.x, p4.y, p4.z), n = simd_abs(SIMD3<Float>(n4.x, n4.y, n4.z))
                if n.x >= n.y && n.x >= n.z { uv.append([p.z, -p.y]) }
                else if n.y >= n.z { uv.append([p.x, p.z]) }
                else { uv.append([p.x, -p.y]) }
            }
            let uvSource = SCNGeometrySource(textureCoordinates: uv.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
            let copy = SCNGeometry(sources: [SCNGeometrySource(vertices: pos.map { SCNVector3($0) }),
                                             SCNGeometrySource(normals: nrm.map { SCNVector3($0) }), uvSource],
                                   elements: g.elements)
            copy.materials = g.materials
            node.geometry = copy
        }
    }

    private static func floats3(_ s: SCNGeometrySource) -> [SIMD3<Float>] {
        guard s.usesFloatComponents, s.bytesPerComponent == 4, s.componentsPerVector >= 3 else { return [] }
        var out: [SIMD3<Float>] = []
        out.reserveCapacity(s.vectorCount)
        s.data.withUnsafeBytes { raw in
            for i in 0..<s.vectorCount {
                let o = s.dataOffset + i * s.dataStride
                out.append([raw.load(fromByteOffset: o, as: Float.self),
                            raw.load(fromByteOffset: o + 4, as: Float.self),
                            raw.load(fromByteOffset: o + 8, as: Float.self)])
            }
        }
        return out
    }

    /// A flat strap following a curve: an outer face, edges and an inner face.
    private static func ribbon(outer: [SIMD3<Float>], inner: [SIMD3<Float>], height: Float,
                               outward: SIMD3<Float>) -> SCNGeometry {
        var verts: [SIMD3<Float>] = [], norms: [SIMD3<Float>] = [], idx: [UInt32] = []
        let h = height / 2, up = SIMD3<Float>(0, 1, 0)
        func strip(_ a: [SIMD3<Float>], _ b: [SIMD3<Float>], _ normal: (Int) -> SIMD3<Float>) {
            let base = UInt32(verts.count)
            for i in a.indices {
                verts.append(a[i]); verts.append(b[i])
                norms.append(normal(i)); norms.append(normal(i))
            }
            for i in 0..<(a.count - 1) {
                let k = base + UInt32(i * 2)
                idx += [k, k + 1, k + 2, k + 1, k + 3, k + 2, k, k + 2, k + 1, k + 1, k + 2, k + 3]
            }
        }
        func faceNormal(_ i: Int) -> SIMD3<Float> {
            let j = min(i + 1, outer.count - 1), k = max(i - 1, 0)
            var nrm = simd_normalize(simd_cross(outer[j] - outer[k], up))
            if simd_dot(nrm, outward) < 0 { nrm = -nrm }
            return nrm
        }
        let top = outer.map { $0 + up * h }, bottom = outer.map { $0 - up * h }
        let itop = inner.map { $0 + up * h }, ibottom = inner.map { $0 - up * h }
        strip(top, bottom, faceNormal)
        strip(itop, top) { _ in up }
        strip(bottom, ibottom) { _ in -up }
        strip(ibottom, itop) { -faceNormal($0) }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts.map { SCNVector3($0) }),
                                      SCNGeometrySource(normals: norms.map { SCNVector3($0) })],
                            elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        return g
    }

    // MARK: - Touret & padlock

    private func buildHardware() {
        touret.simdPosition = touretRest
        touret.simdEulerAngles = [Self.dropTilt, 0, 0]
        bag.addChildNode(touret)

        // Post anchoring it to the front panel (visible once the flap is up).
        let post = box(0.04, 0.03, 0.05, chamfer: 0.008, material: metal)
        post.simdPosition = [0, 0, -0.004]
        touret.addChildNode(post)
        // Square plate with a round turn knob.
        let plate = box(0.046, 0.05, 0.006, chamfer: 0.003, material: metal)
        plate.simdPosition = [0, 0, 0.014]
        touret.addChildNode(plate)
        twistBar.simdPosition = [0, 0, 0.026]
        touret.addChildNode(twistBar)
        let base = SCNCylinder(radius: 0.012, height: 0.006)
        base.radialSegmentCount = 32
        base.materials = [metal]
        let baseNode = SCNNode(geometry: base)
        baseNode.simdEulerAngles = [.pi / 2, 0, 0]
        twistBar.addChildNode(baseNode)
        // The toggle: a raised bar you turn sideways to open. Upright when locked.
        let toggle = box(0.036, 0.011, 0.011, chamfer: 0.0045, material: metal)
        toggle.simdPosition = [0, 0, 0.007]
        twistBar.addChildNode(toggle)

        // Cadenas: a small padlock with a tall shackle, hanging on a leather
        // loop from the front handle beside the clochette.
        frontArc.addChildNode(lockPivot)
        // A narrow leather loop: two layers, the back one a touch shorter,
        // folded round the shackle at the bottom.
        for (dz, len) in [(Float(0.0045), Float(0.33)), (Float(-0.0005), Float(0.33))] {
            let layer = box(0.01, CGFloat(len), 0.0032, chamfer: 0.0015, material: trim)
            layer.simdPosition = [0, -len / 2, 0.03 + dz]
            lockPivot.addChildNode(layer)
        }
        let fold = SCNCylinder(radius: 0.0045, height: 0.01)
        fold.radialSegmentCount = 16
        fold.materials = [trim]
        let foldNode = SCNNode(geometry: fold)
        foldNode.simdPosition = [0, -0.33, 0.032]
        foldNode.simdEulerAngles = [0, 0, .pi / 2]
        lockPivot.addChildNode(foldNode)
        // Tall U shackle, then a tall block body with a band of horizontal
        // ridges across the middle; the keyhole is underneath, out of sight.
        var shacklePath: [SIMD3<Float>] = []
        for i in 0...40 {
            let ang = Float.pi * Float(i) / 40
            shacklePath.append([0.018 * cos(ang), -0.336 + 0.018 * sin(ang), 0.03])
        }
        shacklePath.insert([0.018, -0.372, 0.03], at: 0)
        shacklePath.append([-0.018, -0.372, 0.03])
        let shackle = Mesh.tube(shacklePath, radius: 0.0066, sides: 24)
        shackle.materials = [metal]
        lockPivot.addChildNode(SCNNode(geometry: shackle))
        let lockBody = box(0.064, 0.07, 0.03, chamfer: 0.006, material: metal)
        lockBody.simdPosition = [0, -0.401, 0.03]
        lockPivot.addChildNode(lockBody)
        for i in 0..<6 {
            let ridge = box(0.056, 0.0028, 0.003, chamfer: 0.0012, material: metal)
            ridge.simdPosition = [0, -0.386 - Float(i) * 0.0062, 0.0455]
            lockPivot.addChildNode(ridge)
        }
    }

    /// A leather loop wrapped round the front handle where it leaves the flap.
    /// It stays put on the handle; only what hangs from it swings.
    private func addHandleLoop(at point: SIMD3<Float>) {
        let node = handleLoop()
        node.simdPosition = point - Self.frontArcOrigin
        frontArc.addChildNode(node)
    }

    /// A leather band wrapped snugly round the handle leg.
    private func handleLoop() -> SCNNode {
        let band = SCNTube(innerRadius: CGFloat(Self.handleRadius) + 0.0002, outerRadius: CGFloat(Self.handleRadius) + 0.0032, height: 0.02)
        band.radialSegmentCount = 32
        band.materials = [trim]
        let node = SCNNode(geometry: band)
        node.simdOrientation = simd_quatf(from: [0, 1, 0], to: loopAxis.y < 0 ? -loopAxis : loopAxis)
        return node
    }

    private let slot: SCNMaterial = {
        let m = SCNMaterial()
        m.diffuse.contents = NSColor(white: 0.08, alpha: 1)
        m.lightingModel = .constant
        return m
    }()

    // MARK: - Clochette

    /// Leather bell holding the padlock key, on a strap looped round the front handle.
    private func buildClochette() {
        frontArc.addChildNode(clochePivot)
        addHandleLoop(at: loopCentre)
        // Doubled strap, its two layers parting slightly where they enter the bell.
        for (dz, tilt) in [(Float(0.004), Float(-0.012)), (Float(-0.0015), Float(0.01))] {
            let layer = box(0.018, 0.275, 0.0032, chamfer: 0.0015, material: trim)
            layer.simdPosition = [0, -0.1375, 0.03 + dz]
            layer.simdEulerAngles = [tilt, 0, 0]
            clochePivot.addChildNode(layer)
        }

        let bell = Mesh.loft([
            .init(y: -0.078, w: 0.1, d: 0.034, n: 4.5),
            .init(y: -0.071, w: 0.106, d: 0.04, n: 4.5),
            .init(y: -0.055, w: 0.098, d: 0.038, n: 5),
            .init(y: -0.03, w: 0.082, d: 0.034, n: 6),
            .init(y: 0.03, w: 0.073, d: 0.031, n: 6),
            .init(y: 0.062, w: 0.071, d: 0.03, n: 6),
            .init(y: 0.075, w: 0.064, d: 0.027, n: 5),
            .init(y: 0.083, w: 0.048, d: 0.021, n: 4),
            .init(y: 0.087, w: 0.022, d: 0.01, n: 3),
        ], segments: 32, uvScale: 1)
        bell.materials = [leather, leather]
        let bellNode = SCNNode(geometry: bell)
        bellNode.simdPosition = [0, -0.35, 0.03]
        clochePivot.addChildNode(bellNode)
        let stitch = Mesh.stitches(
            along: [[-0.033, -0.07, 0.0155], [-0.031, 0.03, 0.0145], [0, 0.07, 0.013], [0.031, 0.03, 0.0145], [0.033, -0.07, 0.0155]]
                .map { SIMD3<Float>($0[0], $0[1], $0[2]) },
            normals: Array(repeating: [0, 0, 1], count: 5), spacing: 0.01, length: 0.007)
        stitch.materials = [thread]
        bellNode.addChildNode(SCNNode(geometry: stitch))

        // The padlock key, cut as one silhouette like real stamped metal: its
        // round shoulder tucked into the clochette, a collar, a blade with a
        // rounded tip and a two-tooth bit.
        let key = SCNNode()
        // Solid primitives: tiny chamfered SCNShapes tessellate badly.
        let bow = SCNCylinder(radius: 0.017, height: 0.005)
        bow.radialSegmentCount = 40
        bow.materials = [metal]
        let bowNode = SCNNode(geometry: bow)
        bowNode.simdPosition = [0, -0.003, 0]
        bowNode.simdEulerAngles = [.pi / 2, 0, 0]
        key.addChildNode(bowNode)
        func bar(_ w: CGFloat, _ h: CGFloat, _ x: Float, _ y: Float, _ r: CGFloat) {
            let g = SCNBox(width: w, height: h, length: 0.005, chamferRadius: r)
            g.chamferSegmentCount = 6
            g.materials = [metal]
            let n = SCNNode(geometry: g)
            n.simdPosition = [x, y, 0]
            key.addChildNode(n)
        }
        bar(0.0116, 0.014, 0, -0.024, 0.0015)       // neck
        bar(0.02, 0.0065, 0, -0.033, 0.0024)        // collar
        bar(0.0104, 0.058, 0, -0.064, 0.0024)       // blade
        bar(0.016, 0.009, 0.0105, -0.0815, 0.0016)  // bit, lower tooth
        bar(0.012, 0.008, 0.0085, -0.069, 0.0016)   // bit, upper tooth
        // Tucked right up inside the clochette, as on a real bag.
        key.simdPosition = [0, -0.307, 0.03]
        key.simdEulerAngles = [0, 0, 0.05]
        key.simdScale = [1.25, 1.25, 1.25]
        clochePivot.addChildNode(key)
    }

    // MARK: - Contact shadow

    /// A faint, soft shadow just under the base, so the bag feels like an
    /// object floating above the desktop rather than a cut-out.
    private func makeContactShadow() -> SCNNode {
        let size = 128
        var px = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let dx = (Double(x) + 0.5) / Double(size) * 2 - 1
                let dy = (Double(y) + 0.5) / Double(size) * 2 - 1
                let r = min(1, (dx * dx + dy * dy).squareRoot())
                let a = pow(1 - r, 2.2) * 0.55
                px[(y * size + x) * 4 + 3] = UInt8(a * 255)
            }
        }
        let provider = CGDataProvider(data: Data(px) as CFData)!
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        let plane = SCNPlane(width: 1.35, height: 0.8)
        let material = SCNMaterial()
        material.diffuse.contents = image
        material.lightingModel = .constant
        material.writesToDepthBuffer = false
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.simdEulerAngles = [-.pi / 2, 0, 0]
        node.simdPosition = [0, -0.035, 0]
        node.renderingOrder = -10
        node.castsShadow = false
        node.categoryBitMask = 1
        return node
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
            (-0.05, 1.02, 0.56, 0.008), (-0.012, 1.19, 0.68, 0.014), (0.2, 1.23, 0.7, 0.018),
            (0.45, 1.22, 0.69, 0.022), (0.62, 1.2, 0.66, 0.026), (0.72, 1.16, 0.6, 0.03),
            (0.775, 1.07, 0.52, 0.03), (0.805, 0.84, 0.44, 0.026), (0.828, 0.6, 0.38, 0.016),
            (0.846, 0.54, 0.36, 0.01), (0.872, 0.6, 0.4, 0.016), (0.9, 0.67, 0.44, 0.02),
            (0.922, 0.71, 0.46, 0.014),
        ]
        // Loosened: the drawstring lets go and the top opens wide.
        let loose: [(Float, Float, Float, Float)] = wrapped.map { y, w, d, g in
            let t = smoothstep(0.75, 0.92, y)
            return (y, w + (0.98 - w) * t, d + (0.5 - d) * t, g * (1 - 0.25 * t))
        }
        func mesh(_ rows: [(Float, Float, Float, Float)]) -> RawMesh {
            Mesh.clothMesh(rows.map { Mesh.Section(y: $0.0, w: $0.1, d: $0.2, n: 4) },
                           gathers: rows.map(\.3), folds: 13, segments: 200)
        }
        let cloth = BlendedMesh(mesh(wrapped), mesh(loose), materials: [cotton])
        dustCloth = cloth
        dustBag.addChildNode(cloth.node)

        // Drawstring cords with knotted ends.
        for x: Float in [-0.035, 0.035] {
            let pivot = SCNNode()
            pivot.simdPosition = [x, 0.838, 0.19]
            let cord = SCNCylinder(radius: 0.0075, height: 0.26)
            cord.materials = [cotton]
            let cordNode = SCNNode(geometry: cord)
            cordNode.simdPosition = [0, -0.13, 0]
            pivot.addChildNode(cordNode)
            let knot = SCNSphere(radius: 0.017)
            knot.materials = [cotton]
            let knotNode = SCNNode(geometry: knot)
            knotNode.simdPosition = [0, -0.265, 0]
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
        clochePivot.isHidden = u < 0.7
        lockPivot.isHidden = u < 0.7
        // Loosen the drawstring, then the cotton slumps down around the bag's
        // base as it comes out, spreading a little as it crumples, and settles.
        let loosen = smoothstep(0, 0.3, u)
        let slump = smoothstep(0.2, 0.8, u)
        let settle = smoothstep(0.6, 1, u)
        dustCloth?.set(loosen)
        let spread = 1 + 0.14 * slump
        dustBag.simdScale = [spread, max(0.12, 1 - 0.86 * slump), spread]
        dustBag.simdPosition = [0, -0.12 * settle, 0]
        dustBag.opacity = CGFloat(1 - smoothstep(0.7, 1, u))
        dustBag.isHidden = u > 0.995
        for (i, cord) in cords.enumerated() {
            let spread: Float = i == 0 ? -1 : 1
            cord.simdPosition = [spread * (0.035 + 0.25 * loosen), 0.838, 0.19 + 0.06 * loosen]
            cord.simdEulerAngles = [-0.25 * (1 - loosen), 0, cordAngle * (i == 0 ? 1 : 0.8) - roll + spread * 0.1]
        }
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, chamfer: CGFloat, material: SCNMaterial) -> SCNNode {
        let geometry = SCNBox(width: w, height: h, length: l, chamferRadius: chamfer)
        geometry.chamferSegmentCount = material === metal ? 8 : 4
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    // MARK: - Falling files

    func makeIcon(_ image: NSImage) -> SCNNode {
        let plane = SCNPlane(width: 0.2, height: 0.2)
        let material = SCNMaterial()
        // Ask for the icon's high-resolution version so it stays sharp in 3D.
        var rect = NSRect(x: 0, y: 0, width: 512, height: 512)
        let hiRes = NSImage(size: rect.size)
        hiRes.addRepresentation(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!)
        hiRes.lockFocus()
        image.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
        hiRes.unlockFocus()
        material.diffuse.contents = hiRes.cgImage(forProposedRect: &rect, context: nil, hints: nil) ?? image
        material.diffuse.minificationFilter = .linear
        material.diffuse.magnificationFilter = .linear
        material.diffuse.mipFilter = .linear
        // Lit softly by the scene so the files sit in it rather than glow.
        material.lightingModel = .lambert
        material.emission.contents = NSColor(white: 0.35, alpha: 1)
        material.transparency = 0.9
        material.isDoubleSided = true
        plane.materials = [material]
        let node = SCNNode(geometry: plane)
        node.castsShadow = false
        node.categoryBitMask = Self.iconMask
        icons.addChildNode(node)
        return node
    }
}

import SceneKit
import simd

/// Medium Le City, carried by its whipstitched handles. Each section of the
/// lambskin and its applied leatherwork use the same folds and mouth profile.
final class LeCity: BagDesign {
    typealias P = SIMD3<Float>
    let hangTop: Float = 1.16
    let displayScale: Float = 0.91
    let mouthY: Float = 0.56
    let dropStartY: Float = 1.37
    let charmMount = CharmMount(position: [-0.29, 0.66, 0.215], side: 0, lean: 0.3)
    private var panels: [BlendedMesh] = []
    private let handles = [SCNNode(), SCNNode()]
    private let pulls = [SCNNode(), SCNNode(), SCNNode()]

    private struct Cut {
        var open: Float = 0
        var full: Float = 0

        func section(_ y: Float) -> Mesh.Section {
            let t = y / 0.8
            let foot = 1 - smoothstep(0, 0.033, y)
            let waist = exp(-pow((t - 0.36) / 0.136, 2))
            let w = 1.28 - 0.065 * t - 0.029 * waist - 0.05 * foot
            let spread = smoothstep(0.49, 1, t)
            let d = 0.5 - 0.066 * foot - 0.095 * t - (0.256 - open * 0.21) * spread
            return Mesh.Section(y: y, w: w, d: d + 0.058 * full * sin(.pi * t),
                                n: 5.8 - 2.7 * spread, pinch: 0.04 * waist)
        }

        func warp(_ p: P) -> P {
            let x = p.x, a = abs(x), y = p.y, t = y / 0.8
            let centre = exp(-pow(x / 0.268, 2))
            let drape = 0.08 * centre * t * t + 0.006 * sin(10 * x + t) * t
            let crease = y - 0.58 * a + 0.053 + 0.017 * sin(9 * x)
            let folds = -0.022 * exp(-pow(crease / 0.044, 2)) + 0.007 * sin(34 * crease + 0.65 * sin(15 * x))
            let gathered = folds * smoothstep(0.19, 0.56, a) * (1 - smoothstep(0.3, 0.62, y))
            let ripple = 0.005 * sin(23 * x + 7 * y) * cos(17 * y - x * 4)
                + 0.0017 * cos(41 * x + 21 * y + 3 * sin(12 * y)) * smoothstep(0.12, 0.52, a)
            // Compression fans out from the rivets under the dipped zip.
            let neck = y - 0.619 - 0.44 * x * x
            let tension = 0.009 * sin(neck * 63) * exp(-pow(neck / 0.074, 2)) * centre
            let crinkle = 0.0024 * sin(48 * x + 21 * y + sin(y * 28)) * sin(32 * y - 11 * x)
            let relief = (gathered + ripple + tension + crinkle) * smoothstep(0, 0.08, y) * (1 - 0.6 * full)
            return [x, y - drape, p.z + relief * max(-1, min(1, p.z * 10))]
        }

        func face(_ x: Float, _ y: Float, _ side: Float, _ lift: Float = 0) -> P {
            // Attach trim by its coordinate on the uncut panel. Looking up
            // the same world x after pinching can jump across a gusset fold.
            let sec = section(y)
            let u = min(1, abs(x) * 2 / sec.w)
            let z = sec.d / 2 * pow(max(0, 1 - pow(u, sec.n)), 1 / sec.n)
            let panel = sec.pinched([x, z])
            return warp([panel.x, y, side * panel.y]) + P(0, 0, side * lift)
        }

        func body() -> RawMesh {
            let rows = (0...64).map { section(Float($0) / 80) }
            return Mesh.bagBodyMesh(rows, segments: 156, inset: 0.011, liningFrom: 0.14, warp: warp)
        }

        func track(_ x: Float, _ side: Float) -> P {
            let width = max(0, 1 - pow(x / 0.592, 2))
            return warp([x, 0.8, side * (0.004 + 0.15 * open * width)]) + P(0, -0.006, 0)
        }

        /// Four batches, with identical topology for the three states.
        func trim() -> [RawMesh] {
            var leather = [RawMesh](), piping = [RawMesh](), stitches = [RawMesh](), metal = [RawMesh]()
            let axes: [P] = [[1,0,0], [0,1,0], [0,0,1]]
            func pipe(_ path: [P], _ r: Float) { piping.append(Mesh.tubeMesh(path, radius: r, sides: 8)) }
            func sew(_ path: [P], _ side: Float, _ count: Int) {
                stitches.append(Mesh.stitchesMesh(along: path, normals: Array(repeating: [0,0,side], count: path.count),
                                                   length: 0.009, width: 0.0026, height: 0.0018, count: count))
            }
            // Parametric patches curve around the gussets and into the waist.
            func patch(_ nx: Int, _ ny: Int, _ side: Float, top: Bool = false, _ point: (Float, Float) -> P) {
                var pos = [P](), uv = [SIMD2<Float>](), idx = [UInt32]()
                for j in 0...ny {
                    for i in 0...nx {
                        let p = point(Float(i) / Float(nx), Float(j) / Float(ny))
                        pos.append(p)
                        uv.append([p.x, p.y])
                        if i == nx || j == ny { continue }
                        let a = UInt32(j * (nx + 1) + i), b = a + UInt32(nx + 1)
                        idx += [a, a + 1, b, b, a + 1, b + 1]
                    }
                }
                Mesh.orient(&idx, pos) { _ in top ? [0, 1, 0] : [0, 0, side] }
                leather.append(RawMesh(pos: pos, nrm: Mesh.smoothNormals(pos, idx), uv: uv, elements: [idx]))
            }
            func stud(_ p: P, _ r: Float, _ side: Float) {
                metal.append(Atelier.oval(p, r, r, wire: 0.0028))
                let path = [p, p + P(0,0,side * 0.011), p + P(0,0,side * 0.013)]
                metal.append(BonnieShape.tube(path, radii: [r, r * 0.76, 0.0001], sides: 12))
            }
            for side: Float in [-1, 1] {
                func f(_ x: Float, _ y: Float, _ lift: Float) -> P { face(x, y, side, lift) }
                // Top facing, folded zip tape and individual teeth.
                patch(68, 6, side) { f(($0 - 0.5) * 1.19, 0.714 + 0.086 * $1, 0.005) }
                patch(72, 4, side, top: true) { u, v in
                    let x = (u - 0.5) * 1.184
                    return track(x, side) * (1 - v) + f(x, 0.8, 0) * v
                }
                let seam = (0...72).map { f(Float($0) / 61 - 0.59, 0.718, 0.007) }
                pipe(seam, 0.003)
                sew(seam, side, 88)
                pipe((0...72).map { f(Float($0) / 61 - 0.59, 0.796, 0.005) }, 0.005)
                for i in -56...56 {
                    let p = track(Float(i) * 0.0104, side)
                    metal.append(BonnieShape.box(p, axes: axes, half: [0.004,0.004,0.004], round: true))
                }

                for sx: Float in [-1, 1] {
                    // Quarter-circle corner caps and the side piping.
                    func cap(_ u: Float, _ v: Float) -> P {
                        let x = 0.398 + 0.194 * u
                        let h = 0.016 + 0.15 * sqrt(max(0, 1 - pow(1 - u, 2)))
                        return f(sx * x, 0.799 - v * h, 0.01)
                    }
                    patch(24, 10, side, cap)
                    let hem = (0...24).map { cap(Float($0) / 24, 1) }
                    pipe(hem, 0.004)
                    sew((0...24).map { cap(Float($0) / 24, 0.94) }, side, 23)
                    let edge = (0...56).map { i -> P in
                        let y = 0.012 + 0.787 * Float(i) / 56
                        return f(sx * (section(y).w / 2 - 0.011), y, 0.004)
                    }
                    pipe(edge, 0.007)
                    // Riveted anchoring tabs at the ends of the grab handles.
                    func tab(_ u: Float, _ v: Float) -> P {
                        let x = u - 0.5
                        return f(0.27 * sx + 0.083 * x, 0.513 + 0.157 * v + 0.096 * x * x * (1 - v), 0.021)
                    }
                    patch(12, 16, side, tab)
                    var outline = (0...12).map { tab(0, 1 - Float($0) / 12) }
                    outline += (1...12).map { tab(Float($0) / 12, 0) }
                    outline += (1...12).map { tab(1, Float($0) / 12) }
                    pipe(outline, 0.005)
                    sew(outline, side, 27)
                    for y: Float in [0.553, 0.617] { stud(f(sx * 0.27, y, 0.028), 0.015, side) }
                    metal.append(Atelier.oval(f(0.27 * sx, 0.678, 0.029), 0.057, 0.026,
                                              wire: 0.007, exponent: 0.64))
                    if side < 0 { continue }
                    // Angled belted corners, with the roller and tongue on each buckle.
                    func belt(_ u: Float, _ v: Float) -> P {
                        let x = 0.574 - 0.15 * u + 0.054 * (v - 0.5)
                        let y = 0.044 + 0.126 * u + 0.076 * (v - 0.5)
                        return f(sx * x, y, 0.009)
                    }
                    patch(22, 9, side, belt)
                    for v: Float in [0,1] {
                        let edge = (0...22).map { belt(Float($0) / 22, v) }
                        pipe(edge, 0.004)
                        sew(edge, side, 17)
                    }
                    let tongue = (0...21).map { belt(Float($0) / 21, 0.5) + P(0,0,0.006) }
                    leather.append(BonnieShape.strap(tongue, outs: Array(repeating: [0,0,1], count: 22),
                                                     widths: Array(repeating: 0.045, count: 22), thickness: 0.008))
                    for i in [2,19] { stud(tongue[i] + P(0,0,0.007), 0.014, side) }
                    let centre = tongue[10] + P(0,0,0.015)
                    let axis = simd_normalize(tongue[13] - tongue[7])
                    let up = simd_normalize(simd_cross(axis, P(0,0,sx)))
                    let frame = (0...32).map { i -> P in
                        let a = Float(i) * .pi / 16
                        let delta = axis * (0.044 * spow(cos(a), 0.51))
                        return centre + delta + up * (0.031 * spow(sin(a), 0.51))
                    }
                    metal.append(Mesh.tubeMesh(frame, radius: 0.006, sides: 9))
                    metal.append(Mesh.tubeMesh([centre, centre + 0.047 * axis], radius: 0.004, sides: 8))
                }
            }
            // Folded leather zip guards cover the ends of the main zip.
            // A D-ring lies against each gusset for the removable strap.
            for sx: Float in [-1, 1] {
                let path = (0...20).map { i -> P in
                    let t = Float(i) / 20
                    let y = 0.809 - 0.205 * t * t
                    let x = section(y).w / 2 + 0.018 - 0.061 * exp(-16 * t)
                    return warp([sx * x, y, 0])
                }
                let normals = (0...20).map { i -> P in
                    let a = Float.pi / 2 * smoothstep(0, 0.28, Float(i) / 20)
                    return [sx * sin(a), cos(a), 0]
                }
                let widths = (0...20).map { 0.061 + 0.022 * sin(.pi * Float($0) / 20) }
                leather.append(BonnieShape.strap(path, outs: normals, widths: widths, thickness: 0.013))
                let loop = (0...32).map { i -> P in
                    let a = Float(i) * .pi / 16
                    return path[14] + P(0.016 * sx, 0.044 * spow(sin(a), 0.63), 0.044 * spow(cos(a), 0.63))
                }
                metal.append(Mesh.tubeMesh(loop, radius: 0.006, sides: 10))
                for sz: Float in [-1,1] {
                    let border = path.indices.map { path[$0] + P(0,0,sz * widths[$0] / 2) }
                    pipe(border, 0.003)
                }
            }
            // The front pocket is cut into a scalloped yoke.
            func pocket(_ u: Float, _ v: Float) -> P {
                let x = 0.638 * (u - 0.5)
                let low = 0.314 + 0.056 * pow(x / 0.32, 2) + 0.083 * smoothstep(0.163, 0.232, abs(x))
                let high = 0.54 + 0.071 * smoothstep(0.17, 0.27, abs(x))
                return face(x, low + (high - low) * v, 1, 0.009)
            }
            patch(48, 16, 1, pocket)
            for v: Float in [0, 1] {
                let edge = (0...48).map { pocket(Float($0) / 48, v) }
                pipe(edge, 0.004)
                sew(edge, 1, 52)
            }
            for u: Float in [0, 1] {
                pipe((0...16).map { pocket(u, Float($0) / 16) }, 0.004)
            }
            for s: Float in [-1, 1] {
                stud(face(0.104 * s, 0.412, 1, 0.017), 0.016, 1)
                pipe((0...44).map { face(Float($0) / 80 - 0.275, 0.493 + 0.014 * s, 1, 0.014) }, 0.007)
            }
            for i in -31...31 {
                let p = face(Float(i) * 0.0087, 0.493, 1, 0.018)
                metal.append(BonnieShape.box(p, axes: axes, half: [0.0035,0.006,0.003], round: true))
            }
            return [leather, piping, stitches, metal].map(Quilting.merge)
        }
    }

    func build(_ kit: BagKit) {
        let cuts = [Cut(), Cut(open: 1), Cut(full: 1)]
        func add(_ poses: [RawMesh], _ materials: [SCNMaterial]) {
            let mesh = BlendedMesh(poses[0], poses[1], full: poses[2], materials: materials)
            kit.root.addChildNode(mesh.node)
            panels.append(mesh)
        }
        add(cuts.map { $0.body() }, [kit.leather, kit.interior])
        let trim = cuts.map { $0.trim() }
        for (index, material) in [kit.trim, kit.edge, kit.thread, kit.metal].enumerated() {
            add(trim.map { $0[index] }, [material])
        }
        for (i, node) in handles.enumerated() {
            kit.root.addChildNode(node)
            buildHandle(node, kit, side: i == 0 ? 1 : -1)
        }
        for (i, node) in pulls.enumerated() {
            kit.root.addChildNode(node)
            buildPull(node, kit, pocket: i == 2, side: i == 0 ? -1 : 1)
        }
        pose(BagPose())
    }

    private func buildHandle(_ node: SCNNode, _ kit: BagKit, side: Float) {
        func arc(_ t: Float) -> P {
            let a = t * .pi
            return [-0.27 * cos(a), 0.446 * sin(a), -side * 0.078 * sin(a)]
        }
        let path = (0...96).map { arc(Float($0) / 96) }
        let radii = (0...96).map { i -> Float in
            let t = Float(min(i, 96 - i)) / 96
            return 0.0185 + 0.0215 * (1 - smoothstep(0.015, 0.071, t))
        }
        Atelier.add(BonnieShape.tube(path, radii: radii, sides: 18).geometry(), kit.handleLeather, to: node)

        // Diagonal waxed cord loops sunk into the inner edge of the grip.
        var braid = [RawMesh]()
        for i in 0..<43 {
            let t = 0.1 + 0.8 * Float(i) / 43
            let stitch = (0...10).map { j -> P in
                let u = Float(j) / 10
                let v = t + 0.014 * u
                let a = v * .pi
                let inner = simd_normalize(P(0.446 * cos(a), -0.27 * sin(a), 0))
                let b = (u - 0.5) * 3.55
                return arc(v) + inner * (0.019 * cos(b)) + P(0,0,0.019 * sin(b))
            }
            braid.append(Mesh.tubeMesh(stitch, radius: 0.0043, sides: 6))
        }
        Atelier.add(Quilting.merge(braid).geometry(), kit.edge, to: node)
        for sx: Float in [-1,1] {
            let base = P(0.27 * sx, 0, 0)
            let foot = SCNBox(width: 0.083, height: 0.069, length: 0.052, chamferRadius: 0.019)
            Atelier.add(foot, kit.trim, to: node, at: base + P(0, 0.009, 0))
            let rivet = SCNSphere(radius: 0.017)
            rivet.segmentCount = 16
            Atelier.add(rivet, kit.metal, to: node, at: base + P(0,0.022,side * 0.035))
        }
    }

    private func buildPull(_ node: SCNNode, _ kit: BagKit, pocket: Bool, side: Float) {
        let slider = SCNBox(width: 0.044, height: 0.025, length: 0.026, chamferRadius: 0.007)
        Atelier.add(slider, kit.metal, to: node)
        let ring = Atelier.oval([0,-0.015,0.012], 0.01, 0.021, wire: 0.004)
        Atelier.add(ring.geometry(), kit.metal, to: node)
        let knot = Atelier.oval([0,-0.038,0.018], 0.012, 0.009, wire: 0.007)
        Atelier.add(knot.geometry(), kit.edge, to: node)
        for tail: Float in [-1,1] {
            let points = (0...24).map { i -> P in
                let t = Float(i) / 24
                let x = pocket ? 0.043 * t + 0.024 * sin(4 * t) + tail * 0.017 * t
                    : side * 0.078 * t + 0.034 * sin(5 * t) + 0.034 * tail * t
                let y = -0.038 - ((pocket ? 0.445 : 0.64) + 0.036 * tail) * t
                let z = 0.019 + (pocket ? 0.047 : 0.235) * (1 - exp(-17 * t)) + 0.009 * t * tail
                return [x,y,z]
            }
            let lace = BonnieShape.strap(points, outs: Array(repeating: [0,0,1], count: points.count),
                                          widths: Array(repeating: 0.016, count: points.count), thickness: 0.004)
            let g = lace.geometry()
            g.materials = [kit.edge, kit.trim]
            node.addChildNode(SCNNode(geometry: g))
        }
    }

    func pose(_ pose: BagPose) {
        let open = smoothstep(0.28, 0.94, pose.open)
        let travel = smoothstep(0, 0.4, pose.open)
        for mesh in panels { mesh.set(open, full: pose.full) }
        let cut = Cut(open: open, full: pose.full)
        for (i, side) in [Float(1), -1].enumerated() {
            let ring = cut.face(0.27, 0.678, side, 0.029)
            handles[i].simdPosition = [0, ring.y + 0.032, ring.z]
            let tilt = i == 0 ? pose.frontHandleTilt : pose.backHandleTilt
            handles[i].simdEulerAngles = [tilt + side * 0.36 * open, 0, 0]
            // Pulls meet at the right end. The working slider traverses the
            // top before the two tapes spread apart.
            let x: Float = i == 0 ? 0.588 : 0.536 - 1.118 * travel
            pulls[i].simdPosition = cut.track(x, 1) + P(0,0.018,0)
            let angle = i == 0 ? pose.clocheAngle : pose.lockAngle
            let lift = i == 0 ? pose.clocheLift : pose.lockLift + 0.64 * sin(.pi * travel)
            pulls[i].simdEulerAngles = [-0.06 - 0.09 * open - lift, 0, angle - pose.roll + (i == 0 ? 0.18 : 0.07 - 0.27 * travel)]
        }
        pulls[2].simdPosition = cut.face(-0.252, 0.493, 1, 0.035)
        pulls[2].simdEulerAngles = [-pose.lockLift, 0, 0.6 * (pose.lockAngle - pose.roll)]
    }
}

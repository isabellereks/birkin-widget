import SceneKit
import simd

/// Lady Dior, medium (24 × 21 × 12 cm).
///
/// A structured box with rounded, piped edges, covered in cannage: lambskin
/// topstitched in a square-diamond lattice so every cell puffs into a cushion.
/// Rolled handles hang from oval eyelets. Layered D.I.O.R.
/// pendants swing from the front right ring. The top closes with a zip that
/// parts when the bag opens.
final class LadyDior: BagDesign {
    let hangTop: Float = LDShape.handleTop + 0.018
    /// The front-left handle ring (the bag's own charms hang on the right).
    var charmMount: CharmMount { CharmMount(position: [-LDShape.ringX, LDShape.ringY - 0.012, LDShape.ringZ(open: 0) + 0.006], side: 0, lean: 0.3) }
    let displayScale: Float = 1.22
    let mouthY: Float = 0.56
    let dropStartY: Float = 1.25

    private var blended: [BlendedMesh] = []
    private var zipTop: LDZip?
    private let frontHandle = SCNNode()
    private let backHandle = SCNNode()
    private let frontArc = SCNNode()
    private let backArc = SCNNode()
    private let charmPivot = SCNNode()
    private var charms: [(node: SCNNode, spread: Float, follow: Float)] = []
    /// How far the handle rings move out as the mouth opens.
    private var ringTravel: Float = 0

    func build(_ kit: BagKit) {
        buildBody(kit)
        buildCannage(kit)
        buildPiping(kit)
        buildHandles(kit)
        buildCharms(kit)
        buildFeet(kit)
        let zip = LDZip(materials: [kit.trim, kit.interior, kit.metal])
        kit.root.addChildNode(zip.node)
        self.zipTop = zip
        pose(BagPose())
    }

    func pose(_ pose: BagPose) {
        let mouth = smoothstep(0.05, 0.9, pose.open)
        for mesh in blended { mesh.set(mouth) }
        zipTop?.set(open: pose.open, mouth: mouth)
        frontHandle.simdPosition = [0, 0, ringTravel * mouth]
        backHandle.simdPosition = [0, 0, -ringTravel * mouth]
        // Rigid handles: they only rock a little on their rings.
        frontArc.simdEulerAngles = [0.35 * pose.frontHandleTilt + 0.1 * mouth, 0, 0]
        backArc.simdEulerAngles = [0.5 * pose.backHandleTilt - 0.1 * mouth, 0, 0]
        // The charms rest against the sloping front panel and swing free from the ring.
        charmPivot.simdOrientation = simd_quatf(angle: LDShape.charmTilt - 0.7 * pose.lockLift, axis: [1, 0, 0])
            * simd_quatf(angle: pose.lockAngle - pose.roll, axis: [0, 0, 1])
        let lag = pose.clocheAngle - pose.lockAngle
        for c in charms {
            c.node.simdOrientation = simd_quatf(angle: c.spread + lag * c.follow, axis: [0, 0, 1])
                * simd_quatf(angle: -0.25 * pose.clocheLift * c.follow, axis: [1, 0, 0])
        }
    }

    // MARK: - Body

    private func buildBody(_ kit: BagKit) {
        let body = LDShape.body()
        let lower = SCNNode(geometry: body.lower.geometry())
        lower.geometry?.materials = [kit.leather]
        kit.root.addChildNode(lower)
        let upper = BlendedMesh(body.closed, body.open, materials: [kit.leather, kit.interior])
        kit.root.addChildNode(upper.node)
        blended.append(upper)
        ringTravel = LDShape.ringZ(open: 1) - LDShape.ringZ(open: 0)
    }

    /// Crossed diagonal and paired square rows of topstitching.
    private func buildCannage(_ kit: BagKit) {
        let (closed, open) = LDShape.cannageStitches()
        let stitches = BlendedMesh(closed, open, materials: [kit.thread])
        kit.root.addChildNode(stitches.node)
        blended.append(stitches)
    }

    /// Leather-covered piping round the top, down each corner and round the base.
    private func buildPiping(_ kit: BagKit) {
        let r: Float = 0.0052
        // Top edge.
        func top(_ o: Float) -> RawMesh {
            let y = LDShape.H
            let ring = LDShape.baseRing(y, open: o)
            let n = LDShape.ringNormals(ring)
            var path = zip(ring, n).map { p, nn in SIMD3<Float>(p.x + nn.x * 0.0012, y + 0.0004, p.y + nn.y * 0.0012) }
            path.append(path[1])
            return Mesh.tubeMesh(path, radius: r, sides: 10)
        }
        let topPipe = BlendedMesh(top(0), top(1), materials: [kit.trim])
        kit.root.addChildNode(topPipe.node)
        blended.append(topPipe)

        // Corners: down the middle of each rounded corner.
        for (panel, sign) in [(0, Float(1)), (0, -1), (1, 1), (1, -1)] {
            func corner(_ o: Float) -> RawMesh {
                var path: [SIMD3<Float>] = []
                var y: Float = LDShape.pipeBaseY
                while true {
                    let oc = LDShape.outline(y, open: 0)
                    let a = sign * (oc.hw - oc.r + oc.r * .pi / 8)
                    let (p, n) = LDShape.base(panel: panel, a: a, y: y, open: o)
                    path.append(p + n * 0.0012)
                    if y >= LDShape.H { break }
                    y = min(LDShape.H, y + 0.012)
                }
                return Mesh.tubeMesh(path, radius: r, sides: 10)
            }
            let pipe = BlendedMesh(corner(0), corner(1), materials: [kit.trim])
            kit.root.addChildNode(pipe.node)
            blended.append(pipe)
        }

        // Base.
        let y = LDShape.pipeBaseY
        let ring = LDShape.baseRing(y, open: 0)
        let n = LDShape.ringNormals(ring)
        var path = zip(ring, n).map { p, nn in SIMD3<Float>(p.x + nn.x * 0.0018, y - 0.0012, p.y + nn.y * 0.0018) }
        path.append(path[1])
        let base = Mesh.tube(path, radius: r, sides: 10)
        base.materials = [kit.trim]
        kit.root.addChildNode(SCNNode(geometry: base))
    }

    // MARK: - Handles

    private func buildHandles(_ kit: BagKit) {
        for (group, arc, side) in [(frontHandle, frontArc, Float(1)), (backHandle, backArc, Float(-1))] {
            let z = side * LDShape.ringZ(open: 0)
            let pivot = LDShape.ringY + LDShape.ringR
            arc.simdPosition = [0, pivot, z]
            group.addChildNode(arc)
            let arch = LDShape.handle()
            Atelier.add(arch.geometry(), kit.handleLeather, to: arc)

            for x in [-LDShape.ringX, LDShape.ringX] {
                // Broad polished escutcheon on the panel, with a dark recessed bore.
                let at = SIMD3<Float>(x, LDShape.ringY - LDShape.ringR, z)
                let surround = SCNTube(innerRadius: 0.024, outerRadius: 0.056, height: 0.012)
                surround.radialSegmentCount = 44
                let eye = Atelier.add(surround, kit.metal, to: group, at: at)
                eye.simdScale.z = 0.735
                eye.simdEulerAngles.x = .pi / 2
                let lip = Atelier.oval(at + SIMD3(0,0,side * 0.006), 0.054, 0.039, wire: 0.003)
                Atelier.add(lip.geometry(), kit.metal, to: group)
                let bore = SCNCylinder(radius: 0.024, height: 0.004)
                let insert = Atelier.add(bore, kit.interior, to: group, at: at)
                insert.simdScale.z = 0.72
                insert.simdEulerAngles.x = .pi / 2

                // The upper eye is inset into the flattened end of the handle.
                let foot = Atelier.tongue(width: 0.077, above: 0.071, below: 0.04, thickness: 0.037, flare: -0.014)
                Atelier.add(foot, kit.handleLeather, to: arc, at: [x,0,0])
                let ferrule = Atelier.oval([x,0,side * 0.021], 0.018, 0.018, wire: 0.006)
                Atelier.add(ferrule.geometry(), kit.metal, to: arc)
                let link = Atelier.oval(.zero, 0.039, LDShape.ringR, wire: 0.008)
                let connector = Atelier.add(link.geometry(), kit.metal, to: group, at: [x,LDShape.ringY,z])
                connector.simdEulerAngles.y = .pi / 2 - 0.13
            }
            kit.root.addChildNode(group)
        }
    }

    // MARK: - Charms

    /// The large O lies against a round leather pad. The other three letters
    /// overlap it, hung on their own links so they can swing independently.
    private func buildCharms(_ kit: BagKit) {
        charmPivot.simdPosition = [LDShape.ringX, LDShape.ringY - LDShape.ringR, LDShape.ringZ(open: 0) + 0.034]
        frontHandle.addChildNode(charmPivot)
        Atelier.add(Atelier.oval([0,-0.036,0], 0.043, 0.043, wire: 0.005).geometry(),
                    kit.metal, to: charmPivot)
        let backing = SCNCylinder(radius: 0.092, height: 0.009)
        backing.radialSegmentCount = 48
        Atelier.add(backing, kit.trim, to: charmPivot, at: [0,-0.165,-0.008]).simdEulerAngles.x = .pi / 2
        let letters: [(Character, Float, Float, Float, Float)] = [
            ("O", 0.035, 0.024, 0.2, 0.144), ("R", 0.51, 0.025, 0.65, 0.096),
            ("D", -0.49, 0.024, 0.43, 0.089), ("I", -0.08, 0.032, 0.95, 0.112)
        ]
        for (i, spec) in letters.enumerated() {
            let (letter, spread, drop, follow, height) = spec
            let pivot = SCNNode()
            pivot.simdPosition = [0.033 * sin(spread), -0.072, Float(i) * 0.009 + 0.002]
            charmPivot.addChildNode(pivot)
            let link = Atelier.oval([0,-drop / 2,0], 0.008, drop / 2 + 0.005, wire: 0.003)
            Atelier.add(link.geometry(), kit.metal, to: pivot)
            let initial = Atelier.initial(letter, height: CGFloat(height), depth: 0.008)
            let charm = Atelier.add(initial, kit.metal, to: pivot, at: [0,-drop - height / 2,0])
            charm.simdEulerAngles = [0, 0.13 * spread, -0.43 * spread]
            charms.append((pivot, spread, follow))
        }
    }

    private func buildFeet(_ kit: BagKit) {
        let foot = SCNSphere(radius: 0.017)
        foot.segmentCount = 20
        foot.materials = [kit.metal]
        for x: Float in [-0.3, 0.3] {
            for z: Float in [-0.11, 0.11] {
                let node = SCNNode(geometry: foot)
                node.simdPosition = [x, -0.001, z]
                node.simdScale = [1, 0.42, 1]
                kit.root.addChildNode(node)
            }
        }
    }
}

// MARK: - Shape

/// The bag's geometry, as pure functions of height and (closed 0 … open 1).
enum LDShape {
    static let H: Float = 0.7
    /// Height of the base roundover.
    static let rb: Float = 0.022
    /// Below this the shape doesn't change as the bag opens.
    static let split: Float = 0.3
    static let pipeBaseY: Float = 0.0065
    static let rimW: Float = 0.013

    // Cannage: stitch lines at ±45°, 2.85 cm apart, cushions ~4 mm proud.
    static let pitch: Float = 0.095
    static let puff: Float = 0.014
    static let latticeY: Float = 0.35
    static let topBand: Float = 0.036

    // Handles.
    static let ringX: Float = 0.2
    static let ringR: Float = 0.051
    static let ringY: Float = H - 0.005
    static let handleTop: Float = 1.014
    static let charmTilt: Float = -0.135

    static func ringZ(open o: Float) -> Float { outline(ringY - ringR, open: o).hd + 0.015 }

    struct Outline {
        var hw: Float, hd: Float, r: Float, bulge: Float, pinch: Float
    }

    /// Cross-section at height y: a rounded rectangle whose front and back bow
    /// out a touch, and whose gussets fold in towards the top.
    static func outline(_ y: Float, open o: Float) -> Outline {
        let yy = max(0, y)
        let e: Float = yy < rb ? rb - sqrt(max(0, rb * rb - (rb - yy) * (rb - yy))) : 0
        let t = min(1, max(0, (yy - 0.03) / (H - 0.03)))
        let taper = pow(t, 1.2)
        let mouth = pow(smoothstep(split, H, yy), 1.7)
        let hw = 0.392 - 0.012 * t - 0.012 * o * mouth - e
        let hd = 0.19 - 0.058 * taper + 0.062 * o * mouth - e
        let r = max(0.009, 0.034 - e * 0.95)
        let pinch = 0.03 * pow(smoothstep(0.28, H, yy), 1.5) * (1 - 0.85 * o)
        let bulge = 0.0065 * smoothstep(0.0, 0.07, yy) * (1 - 0.5 * smoothstep(0.4, H, yy))
        return Outline(hw: hw, hd: hd, r: r, bulge: bulge, pinch: pinch)
    }

    // Ring layout (counts per piece), starting mid right gusset heading to the front.
    static let nS = 32, nC = 12, nF = 84
    static var segments: Int { 4 * (nS + nC + nF) }

    struct Material { var panel: Int; var a: Float; var u: Float }

    /// Panel (0 front, 1 back, 2 right gusset, 3 left gusset) and unrolled
    /// coordinate across it for every vertex of a ring, plus arc length for UVs.
    static func ringMaterial(_ o: Outline) -> [Material] {
        let sx = o.hw - o.r, sz = o.hd - o.r, arc = o.r * .pi / 2
        var out: [Material] = []
        var u: Float = 0
        func piece(_ count: Int, _ length: Float, _ f: (Float) -> (Int, Float)) {
            for i in 0..<count {
                let s = Float(i) / Float(count)
                let (p, a) = f(s)
                out.append(Material(panel: p, a: a, u: u + s * length))
            }
            u += length
        }
        piece(nS, sz) { s in (2, s * sz) }
        piece(nC, arc) { s in s <= 0.5 ? (2, sz + s * arc) : (0, sx + (1 - s) * arc) }
        piece(2 * nF, 2 * sx) { s in (0, sx - 2 * s * sx) }
        piece(nC, arc) { s in s <= 0.5 ? (0, -(sx + s * arc)) : (3, sz + (1 - s) * arc) }
        piece(2 * nS, 2 * sz) { s in (3, sz - 2 * s * sz) }
        piece(nC, arc) { s in s <= 0.5 ? (3, -(sz + s * arc)) : (1, -(sx + (1 - s) * arc)) }
        piece(2 * nF, 2 * sx) { s in (1, -sx + 2 * s * sx) }
        piece(nC, arc) { s in s <= 0.5 ? (1, sx + s * arc) : (2, -(sz + (1 - s) * arc)) }
        piece(nS, sz) { s in (2, -sz + s * sz) }
        out.append(Material(panel: 2, a: 0, u: u))
        return out
    }

    /// Point (x, z) on the outline `o` for material coordinate `a` measured on `ref`.
    static func place(panel: Int, a: Float, _ o: Outline, ref: Outline) -> SIMD2<Float> {
        let sxo = o.hw - o.r, szo = o.hd - o.r
        let sgn: Float = a < 0 ? -1 : 1
        if panel < 2 {
            let sz: Float = panel == 0 ? 1 : -1
            let sxr = ref.hw - ref.r
            if abs(a) <= sxr {
                let x = a * sxo / sxr
                let q = x / sxo
                return [x, sz * (o.hd + o.bulge * (1 - q * q) * (1 - q * q))]
            }
            let phi = min(Float.pi / 2, (abs(a) - sxr) / ref.r)
            return [sgn * (sxo + o.r * sin(phi)), sz * (szo + o.r * cos(phi))]
        }
        let sx: Float = panel == 2 ? 1 : -1
        let szr = ref.hd - ref.r
        if abs(a) <= szr {
            let z = a * szo / szr
            let q = z / szo
            let fold = 0.6 * exp(-pow(z / 0.026, 2)) + 0.4 * (1 - q * q) * (1 - q * q)
            return [sx * (o.hw - o.pinch * fold), z]
        }
        let phi = min(Float.pi / 2, (abs(a) - szr) / ref.r)
        return [sx * (sxo + o.r * cos(phi)), sgn * (szo + o.r * sin(phi))]
    }

    /// Undisplaced surface point and outward normal.
    static func base(panel: Int, a: Float, y: Float, open o: Float) -> (SIMD3<Float>, SIMD3<Float>) {
        func p(_ a: Float, _ y: Float) -> SIMD3<Float> {
            let q = place(panel: panel, a: a, outline(y, open: o), ref: outline(y, open: 0))
            return [q.x, y, q.y]
        }
        let c = p(a, y)
        let e: Float = 0.0015
        var n = simd_normalize(simd_cross(p(a + e, y) - p(a - e, y), p(a, y + e) - p(a, y - e)))
        if simd_dot(n, SIMD3(c.x, 0, c.z)) < 0 { n = -n }
        return (c, n)
    }

    /// Distance across the panel from coordinate `a` to its piped seam.
    static func seamDistance(panel: Int, a: Float, y: Float) -> Float {
        let o = outline(y, open: 0)
        let half = (panel < 2 ? o.hw : o.hd) - o.r + o.r * .pi / 4
        return half - abs(a)
    }

    /// Lattice coordinates: two families of lines at ±45°.
    static func lattice(_ a: Float, _ y: Float) -> (Float, Float) {
        let b = y - latticeY
        return ((a + b) * 0.70710677, (b - a) * 0.70710677)
    }

    /// Cushion height (0 on the stitch lines, 1 in the middle of a cell).
    static func cushion(panel: Int, a: Float, y: Float) -> Float {
        let (p, q) = lattice(a, y)
        func pillow(_ v: Float) -> Float {
            let d = abs(v - pitch * (v / pitch).rounded())
            let rc: Float = 0.0024
            let soft = sqrt(d * d + rc * rc) - rc
            let top = sqrt(pitch * pitch / 4 + rc * rc) - rc
            let k = min(1, soft / top)
            return 1 - pow(1 - k, 2.65)
        }
        let seam = seamDistance(panel: panel, a: a, y: y)
        let fade = smoothstep(0.003, 0.03, seam)
            * smoothstep(0.022, 0.05, y)
            * (1 - smoothstep(H - topBand - 0.022, H - topBand + 0.004, y))
        let step = pitch * 1.4142135
        func channel(_ x: Float) -> Float {
            let d = abs(x - step * (x / step).rounded())
            // The narrow padded welt between the parallel stitch lines.
            let welt = 0.28 * (1 - smoothstep(0, 0.011, d))
            return welt + 0.97 * smoothstep(0.007, 0.018, d)
        }
        let d = hypot((abs(a) - ringX) / 0.058, (y - ringY + ringR) / 0.042)
        let seat: Float = panel < 2 ? smoothstep(0.85, 1.3, d) : 1
        return min(pillow(p), pillow(q)) * channel(a + step / 2) * channel(y - latticeY) * fade * seat
    }

    /// Point on the quilted surface (lifted by `lift`) and its normal.
    static func surface(panel: Int, a: Float, y: Float, open o: Float, lift: Float) -> (SIMD3<Float>, SIMD3<Float>) {
        let (p, n) = base(panel: panel, a: a, y: y, open: o)
        return (p + n * (puff * cushion(panel: panel, a: a, y: y) + lift), n)
    }

    static func rows() -> [Float] {
        var ys: [Float] = [0, 0.0012, 0.0035, 0.0065, 0.0105, 0.015, 0.0195]
        var y: Float = 0.0245
        while y < H - 0.002 {
            ys.append(y)
            y += 0.0042
        }
        ys.append(H)
        return ys
    }

    /// Undisplaced outline ring at height y (N+1 points, closed).
    static func baseRing(_ y: Float, open o: Float) -> [SIMD2<Float>] {
        let oc = outline(y, open: 0), oo = outline(y, open: o)
        return ringMaterial(oc).map { place(panel: $0.panel, a: $0.a, oo, ref: oc) }
    }

    /// Outward 2D normals of a closed ring.
    static func ringNormals(_ ring: [SIMD2<Float>]) -> [SIMD2<Float>] {
        let n = ring.count - 1
        return (0...n).map { i in
            let prev = ring[(i - 1 + n) % n], next = ring[(i + 1) % n]
            let t = next - prev
            return simd_normalize(SIMD2(t.y, -t.x))
        }
    }

    /// Lower body (fixed) and upper body closed/open with rim, lining and floor.
    static func body() -> (lower: RawMesh, closed: RawMesh, open: RawMesh) {
        let ys = rows()
        let cols = segments + 1
        var posC: [SIMD3<Float>] = [], posO: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = [], heights: [Float] = []
        for y in ys {
            let oc = outline(y, open: 0), oo = outline(y, open: 1)
            for m in ringMaterial(oc) {
                let c = place(panel: m.panel, a: m.a, oc, ref: oc)
                let o = place(panel: m.panel, a: m.a, oo, ref: oc)
                posC.append([c.x, y, c.y])
                posO.append([o.x, y, o.y])
                uv.append([m.u, y])
                heights.append(puff * cushion(panel: m.panel, a: m.a, y: y))
            }
        }
        var grid: [UInt32] = []
        for r in 0..<(ys.count - 1) {
            for c in 0..<segments {
                let a = UInt32(r * cols + c), b = a + 1
                let c2 = a + UInt32(cols), d = c2 + 1
                grid += [a, b, c2, b, d, c2]
            }
        }
        Mesh.orient(&grid, posC) { p in [p.x, 0, p.z] }
        func displaced(_ pos: [SIMD3<Float>]) -> ([SIMD3<Float>], [SIMD3<Float>]) {
            let n0 = Mesh.smoothNormals(pos, grid)
            let moved = pos.indices.map { pos[$0] + n0[$0] * heights[$0] }
            return (moved, Mesh.smoothNormals(moved, grid))
        }
        let (pc, nc) = displaced(posC)
        let (po, no) = displaced(posO)

        let k = ys.firstIndex { $0 >= split } ?? ys.count / 2

        // Lower body: rows 0...k and the base.
        var lower = RawMesh(pos: Array(pc[0..<((k + 1) * cols)]), nrm: Array(nc[0..<((k + 1) * cols)]),
                            uv: Array(uv[0..<((k + 1) * cols)]), elements: [])
        // Wound once on the undisplaced shell: the quilting never flips a face,
        // but it can fool an outward-from-the-axis test near the corners.
        let perRow = segments * 6
        let idx = Array(grid[0..<(k * perRow)])
        let centre = UInt32(lower.pos.count)
        lower.pos.append([0, 0, 0]); lower.nrm.append([0, -1, 0]); lower.uv.append([0, 0])
        let ringStart = lower.pos.count
        for c in 0...segments {
            let p = pc[c]
            lower.pos.append(p); lower.nrm.append([0, -1, 0]); lower.uv.append([p.x, p.z])
        }
        var bottom: [UInt32] = []
        for c in 0..<segments { bottom += [centre, UInt32(ringStart + c), UInt32(ringStart + c + 1)] }
        Mesh.orient(&bottom, lower.pos) { _ in [0, -1, 0] }
        lower.elements = [idx + bottom]

        // Upper body.
        func upper(_ p: [SIMD3<Float>], _ n: [SIMD3<Float>], open o: Float) -> RawMesh {
            let range = (k * cols)..<(ys.count * cols)
            var m = RawMesh(pos: Array(p[range]), nrm: Array(n[range]), uv: Array(uv[range]), elements: [])
            let shift = UInt32(k * cols)
            let outer = grid[(k * perRow)...].map { $0 - shift }

            // Rim: the turned top edge, from the outside to the lining.
            let topRing = baseRing(H, open: o)
            let rimW: Float = LDShape.rimW
            func inset(_ ring: [SIMD2<Float>]) -> [SIMD2<Float>] {
                let nn = ringNormals(ring)
                return ring.indices.map { ring[$0] - nn[$0] * rimW }
            }
            let rimOuter = m.pos.count
            for c in 0...segments {
                let q = topRing[c]
                m.pos.append([q.x, H, q.y]); m.nrm.append([0, 1, 0]); m.uv.append([q.x, q.y])
            }
            let inner = inset(topRing)
            let rimInner = m.pos.count
            for c in 0...segments {
                let q = inner[c]
                m.pos.append([q.x, H, q.y]); m.nrm.append([0, 1, 0]); m.uv.append([q.x, q.y])
            }
            var rim: [UInt32] = []
            for c in 0..<segments {
                let a = UInt32(rimOuter + c), b = a + 1, i = UInt32(rimInner + c), j = i + 1
                rim += [a, b, i, b, j, i]
            }
            Mesh.orient(&rim, m.pos) { _ in [0, 1, 0] }

            // Lining.
            let liningYs: [Float] = [H, H - 0.03, H - 0.07, H - 0.12, H - 0.18, 0.4]
            let liningStart = m.pos.count
            for y in liningYs {
                let ring = inset(baseRing(y, open: o))
                for c in 0...segments {
                    let q = ring[c]
                    m.pos.append([q.x, y, q.y]); m.uv.append([Float(c) / Float(segments) * 2.2, y])
                    m.nrm.append([0, 1, 0])
                }
            }
            var lining: [UInt32] = []
            for r in 0..<(liningYs.count - 1) {
                for c in 0..<segments {
                    let a = UInt32(liningStart + r * cols + c), b = a + 1
                    let c2 = a + UInt32(cols), d = c2 + 1
                    lining += [a, b, c2, b, d, c2]
                }
            }
            Mesh.orient(&lining, m.pos) { q in [-q.x, 0, -q.z] }
            let ln = Mesh.smoothNormals(m.pos, lining)
            for i in liningStart..<m.pos.count { m.nrm[i] = ln[i] }
            let floorCentre = UInt32(m.pos.count)
            let fy = liningYs.last!
            m.pos.append([0, fy, 0]); m.nrm.append([0, 1, 0]); m.uv.append([0, 0])
            let lastRow = liningStart + (liningYs.count - 1) * cols
            var floor: [UInt32] = []
            for c in 0..<segments { floor += [floorCentre, UInt32(lastRow + c), UInt32(lastRow + c + 1)] }
            Mesh.orient(&floor, m.pos) { _ in [0, 1, 0] }
            m.elements = [outer + rim, lining + floor]
            return m
        }
        return (lower, upper(pc, nc, open: 0), upper(po, no, open: 1))
    }

    // MARK: Cannage

    struct Run { var panel: Int; var pts: [(Float, Float)] }

    /// Every stretch of stitch line inside a panel, as (a, y) samples.
    static func stitchRuns() -> [Run] {
        var runs: [Run] = []
        let yLo: Float = 0.045, yHi = H - topBand - 0.012
        let c0 = pitch * 1.4142135
        for panel in 0..<4 {
            // The diamond points land halfway along each side of a square.
            for k in -3...3 {
                for offset: Float in [-0.011, 0.011] {
                    let c = Float(k) * c0 + offset
                    let column = c - c0 / 2
                    var vertical = [(Float, Float)](), horizontal = [(Float, Float)]()
                    for i in 0...160 {
                        let y = yLo + Float(i) / 160 * (yHi - yLo)
                        let x = Float(i - 80) * 0.005
                        if seamDistance(panel: panel, a: column, y: y) > 0.016 {
                            vertical.append((column, y))
                        }
                        let row = latticeY + c
                        if row >= yLo && row <= yHi && seamDistance(panel: panel, a: x, y: row) > 0.016 {
                            horizontal.append((x, row))
                        }
                    }
                    for run in [horizontal, vertical] where run.count > 1 {
                        runs.append(Run(panel: panel, pts: run))
                    }
                }
            }
            for family in 0..<2 {
                for k in -14...14 {
                    let c = Float(k) * c0
                    var current: [(Float, Float)] = []
                    var y = yLo
                    while y <= yHi + 1e-5 {
                        let b = y - latticeY
                        let a = family == 0 ? c - b : b - c
                        if seamDistance(panel: panel, a: a, y: y) > 0.016 {
                            current.append((a, y))
                        } else if current.count > 1 {
                            runs.append(Run(panel: panel, pts: current)); current = []
                        } else {
                            current = []
                        }
                        y += 0.0025
                    }
                    if current.count > 1 { runs.append(Run(panel: panel, pts: current)) }
                }
            }
        }
        return runs
    }

    static func cannageStitches() -> (RawMesh, RawMesh) {
        var closed = RawMesh(pos: [], nrm: [], uv: [], elements: [[]])
        var open = closed
        for run in stitchRuns() {
            var length: Float = 0
            for i in 1..<run.pts.count {
                length += hypot(run.pts[i].0 - run.pts[i - 1].0, run.pts[i].1 - run.pts[i - 1].1)
            }
            let count = max(1, Int(length / 0.0118))
            for (o, target) in [(Float(0), 0), (1, 1)] {
                var path: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
                for (a, y) in run.pts {
                    let (p, n) = surface(panel: run.panel, a: a, y: y, open: o, lift: 0.0009)
                    path.append(p); normals.append(n)
                }
                let m = Mesh.stitchesMesh(along: path, normals: normals, spacing: 0.0118, length: 0.0082,
                                          width: 0.0021, height: 0.0014, slant: 0, count: count)
                if target == 0 { append(&closed, m) } else { append(&open, m) }
            }
        }
        return (closed, open)
    }

    static func append(_ m: inout RawMesh, _ other: RawMesh, element: Int = 0) {
        let base = UInt32(m.pos.count)
        m.pos += other.pos
        m.nrm += other.nrm
        m.uv += other.uv
        while m.elements.count <= element { m.elements.append([]) }
        for e in other.elements { m.elements[element] += e.map { $0 + base } }
    }

    // MARK: Handles

    /// Sweeps an ellipse along a path (parallel-transported frame), wide along
    /// the frame normal and thin across it, with capped ends. True-scale UVs.
    static func sweep(_ path: [SIMD3<Float>], wide: [Float], thin: [Float], sides: Int,
                      normal start: SIMD3<Float>) -> RawMesh {
        var m = RawMesh(pos: [], nrm: [], uv: [], elements: [])
        let n = path.count
        var tangents: [SIMD3<Float>] = []
        for i in 0..<n { tangents.append(simd_normalize(path[min(n - 1, i + 1)] - path[max(0, i - 1)])) }
        var normal = simd_normalize(start - simd_dot(start, tangents[0]) * tangents[0])
        var length: Float = 0
        for i in 0..<n {
            let t = tangents[i]
            normal = simd_normalize(normal - simd_dot(normal, t) * t)
            let bin = simd_cross(t, normal)
            if i > 0 { length += simd_distance(path[i], path[i - 1]) }
            let circ = Float.pi * (wide[i] + thin[i])
            for k in 0...sides {
                let ang = Float(k) / Float(sides) * 2 * .pi
                m.pos.append(path[i] + wide[i] * cos(ang) * normal + thin[i] * sin(ang) * bin)
                m.nrm.append(simd_normalize(cos(ang) / wide[i] * normal + sin(ang) / thin[i] * bin))
                m.uv.append([length, Float(k) / Float(sides) * circ])
            }
        }
        var idx: [UInt32] = []
        let cols = sides + 1
        for i in 0..<(n - 1) {
            for k in 0..<sides {
                let a = UInt32(i * cols + k), b = a + 1, c = a + UInt32(cols), d = c + 1
                idx += [a, b, c, b, d, c]
            }
        }
        Mesh.orient(&idx, m.pos, normals: m.nrm)
        // Caps.
        for (row, dir) in [(0, -tangents[0]), (n - 1, tangents[n - 1])] {
            let centre = UInt32(m.pos.count)
            m.pos.append(path[row]); m.nrm.append(dir); m.uv.append([0, 0])
            let s = m.pos.count
            for k in 0...sides {
                let p = m.pos[row * cols + k]
                m.pos.append(p); m.nrm.append(dir); m.uv.append([p.x, p.y])
            }
            var cap: [UInt32] = []
            for k in 0..<sides { cap += [centre, UInt32(s + k), UInt32(s + k + 1)] }
            Mesh.orient(&cap, m.pos) { _ in dir }
            idx += cap
        }
        m.elements = [idx]
        return m
    }

    /// Rolled arch in local hinge coordinates with a short vertical leg.
    static func handle() -> RawMesh {
        let height = handleTop - ringY - ringR
        var path: [SIMD3<Float>] = [[-ringX,0.024,0]]
        for i in 0...64 {
            let angle = Float(i) * .pi / 64
            let y = 0.07 + (height - 0.07) * sin(angle)
            path.append([-ringX * cos(angle), y, 0])
        }
        path.append([ringX,0.024,0])
        let radii = path.map { 0.028 + 0.005 * smoothstep(0.03, 0.11, $0.y) }
        return sweep(path, wide: radii, thin: radii.map { $0 * 0.8 }, sides: 24, normal: [1,0,0])
    }
}

// MARK: - Zip top

/// The zip across the top: two tapes meeting over the mouth, with gold teeth.
/// When the bag opens the back tape stands up and leans out, the front one
/// drops inside, and the lining shows between them. Five poses describe the rotation.
final class LDZip {
    let node = SCNNode()
    private let tapes: KeyedMesh
    private let slider = SCNNode()

    init(materials: [SCNMaterial]) {
        let rimW: Float = LDShape.rimW
        func inner(_ o: Float) -> [SIMD2<Float>] {
            let ring = LDShape.baseRing(LDShape.H, open: o)
            let n = LDShape.ringNormals(ring)
            return ring.indices.map { ring[$0] - n[$0] * rimW }
        }
        let closed = inner(0), opened = inner(1)
        let keys = (0...4).map { Self.key(Float($0) / 4, closed, opened) }
        tapes = KeyedMesh(keys.map { $0.0 }, frames: keys.map { $0.1 }, materials: materials)
        node.addChildNode(tapes.node)
        let metal = materials[2]
        let body = SCNBox(width: 0.028, height: 0.007, length: 0.015, chamferRadius: 0.003)
        body.chamferSegmentCount = 4
        body.materials = [metal]
        slider.addChildNode(SCNNode(geometry: body))
        let pull = SCNBox(width: 0.034, height: 0.0035, length: 0.011, chamferRadius: 0.0017)
        pull.chamferSegmentCount = 4
        pull.materials = [metal]
        let pullNode = SCNNode(geometry: pull)
        pullNode.simdPosition = [-0.026, 0.0045, 0]
        slider.addChildNode(pullNode)
        node.addChildNode(slider)
        set(open: 0, mouth: 0)
    }

    func set(open: Float, mouth: Float) {
        tapes.set(mouth)
        slider.simdTransform = tapes.frame
        slider.simdPosition.x -= 0.58 * (1 - smoothstep(0, 0.3, open))
    }

    private static func key(_ mouth: Float, _ closedRing: [SIMD2<Float>], _ openRing: [SIMD2<Float>])
        -> (RawMesh, simd_float4x4) {
        let s = mouth
        let ring = zip(closedRing, openRing).map { $0 + ($1 - $0) * mouth }
        let n = LDShape.segments
        var mesh = RawMesh(pos: [], nrm: [], uv: [], elements: [[], [], []])
        var sliderAt: (SIMD3<Float>, SIMD3<Float>)?
        for (range, side, theta) in [(0...(n / 2), Float(1), -1.35 * s), ((n / 2)...n, -1, 1.95 * s)] {
            let widths = closedRing[range].map { max(0, abs($0.y) - 0.0026) }
            let lip = Self.lip(ring: Array(ring[range]), widths: widths, side: side, theta: theta)
            let base = UInt32(mesh.pos.count)
            mesh.pos += lip.mesh.pos; mesh.nrm += lip.mesh.nrm; mesh.uv += lip.mesh.uv
            for e in 0..<3 { mesh.elements[e] += lip.mesh.elements[e].map { $0 + base } }
            if side < 0 {
                var best = Float.greatestFiniteMagnitude
                for (p, nn) in zip(lip.edge, lip.edgeNormals) where abs(p.x - 0.29) < best {
                    best = abs(p.x - 0.29); sliderAt = (p, nn)
                }
            }
        }
        let (p, nn) = sliderAt!
        var frame = simd_float4x4(simd_quatf(from: [0,1,0], to: nn))
        frame.columns.3 = SIMD4(p + nn * 0.004, 1)
        return (mesh, frame)
    }

    /// One zip tape from the rim to the middle, folded by `theta` about its hinge.
    private static func lip(ring: [SIMD2<Float>], widths lengths: [Float], side: Float, theta: Float)
        -> (mesh: RawMesh, edge: [SIMD3<Float>], edgeNormals: [SIMD3<Float>]) {
        let y = LDShape.H + 0.0015
        let rows = 6
        let thick: Float = 0.0028
        var m = RawMesh(pos: [], nrm: [], uv: [], elements: [[]])
        var edge: [SIMD3<Float>] = [], edgeN: [SIMD3<Float>] = [], edgeDir: [SIMD3<Float>] = []
        var widths: [Float] = []
        var top: [UInt32] = [], under: [UInt32] = [], rim: [UInt32] = []
        let cols = ring.count
        var topRows: [[UInt32]] = [], underRows: [[UInt32]] = []
        for _ in 0...rows { topRows.append([]); underRows.append([]) }
        for (q, len) in zip(ring, lengths) {
            let hinge = SIMD3<Float>(q.x, y, q.y)
            let v = SIMD3<Float>(0, 0, -side)
            let up = SIMD3<Float>(0, 1, 0)
            let dir = cos(theta) * v + sin(theta) * up
            let nrm = cos(theta) * up - sin(theta) * v
            widths.append(len)
            for r in 0...rows {
                let t = Float(r) / Float(rows)
                let dome = 0.004 * sin(.pi * t) * cos(theta) - 0.006 * sin(.pi * t * 0.5) * sin(abs(theta)) * t
                let p = hinge + dir * (len * t) + nrm * dome
                topRows[r].append(UInt32(m.pos.count))
                m.pos.append(p); m.nrm.append(nrm); m.uv.append([q.x, t * len])
                underRows[r].append(UInt32(m.pos.count))
                m.pos.append(p - nrm * thick); m.nrm.append(-nrm); m.uv.append([q.x, t * len])
            }
            let e = hinge + dir * len
            edge.append(e + nrm * 0.0002); edgeN.append(nrm); edgeDir.append(dir)
        }
        for r in 0..<rows {
            for c in 0..<(cols - 1) {
                let a = topRows[r][c], b = topRows[r][c + 1], c2 = topRows[r + 1][c], d = topRows[r + 1][c + 1]
                top += [a, b, c2, b, d, c2]
                let ua = underRows[r][c], ub = underRows[r][c + 1], uc = underRows[r + 1][c], ud = underRows[r + 1][c + 1]
                under += [ua, ub, uc, ub, ud, uc]
            }
        }
        Mesh.orient(&top, m.pos, normals: m.nrm)
        Mesh.orient(&under, m.pos, normals: m.nrm)
        // Free edge of the tape.
        for c in 0..<(cols - 1) {
            let a = topRows[rows][c], b = topRows[rows][c + 1]
            let ua = underRows[rows][c], ub = underRows[rows][c + 1]
            rim += [a, ua, b, b, ua, ub]
        }
        // Teeth along the free edge where the tape is wide enough to carry them.
        let keep = widths.indices.filter { widths[$0] > 0.012 }
        var teeth = RawMesh(pos: [], nrm: [], uv: [], elements: [[]])
        if keep.count > 2 {
            let path = keep.map { edge[$0] - edgeDir[$0] * 0.0008 + edgeN[$0] * 0.0004 }
            let normals = keep.map { edgeN[$0] }
            teeth = Mesh.stitchesMesh(along: path, normals: normals, spacing: 0.0055, length: 0.0068,
                                      width: 0.0036, height: 0.0024, slant: .pi / 2,
                                      count: 132)
        }
        let base = UInt32(m.pos.count)
        m.pos += teeth.pos; m.nrm += teeth.nrm; m.uv += teeth.uv
        let teethIdx = teeth.elements[0].map { $0 + base }
        m.elements = [top + rim, under, teethIdx]
        return (m, edge, edgeN)
    }
}

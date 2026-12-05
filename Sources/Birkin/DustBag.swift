import AppKit
import SceneKit
import simd

/// The brushed cotton drawstring bag the bag arrives in, cut to fit whatever
/// bag it's wrapped around: soft drape over the body, gathers fanning out from
/// a cinched neck with a little ruffle above it, and two cord ends dangling.
///
/// The cloth is one lofted grid, re-posed on the CPU only while something
/// moves: the cinch loosening, the cotton slipping down off the bag, and the
/// loose parts lagging the bag's swing and bouncing when it hops.
@MainActor
final class DustBag {
    let node = SCNNode()
    private let cloth = SCNNode()
    private let fabric = SCNMaterial()
    private let cordMaterial = SCNMaterial()
    private let tipMaterial = SCNMaterial()

    /// One ring of the loft: half width, half depth, centre depth, roundness
    /// (0 boxy … 1 round).
    private struct Row {
        var y: Float, a: Float, b: Float, z: Float, round: Float
        func mix(_ o: Row, _ t: Float) -> Row {
            Row(y: y + (o.y - y) * t, a: a + (o.a - a) * t, b: b + (o.b - b) * t,
                z: z + (o.z - z) * t, round: round + (o.round - round) * t)
        }
    }
    private var wrapped: [Row] = []
    private var loose: [Row] = []
    /// Cotton available round each ring; the rest gathers into folds.
    private var fabricLength: [Float] = []
    /// Distance up the cloth from the bottom centre.
    private var arc: [Float] = []
    /// How free each ring hangs (ruffle 1, cloth over the body ~0).
    private var freedom: [Float] = []

    private static let segments = 144
    private var cols: Int { Self.segments + 1 }
    /// Unit outlines per column: boxy and round, blended per ring.
    private var boxy: [SIMD2<Float>] = []
    private var circle: [SIMD2<Float>] = []
    /// Gather and drape patterns per vertex, fixed so folds keep their place.
    private var gather: [Float] = []
    private var drapeWave: [Float] = []
    private var cinchRow = 0
    /// Rings under the bag (the base).
    private static let baseRows = 8
    private var bodyPerimeter: Float = 3
    private var cinchY: Float = 0
    private var bottom: Float = 0

    /// The bag's silhouette by height (half width, front, back), padded.
    private var profileY0: Float = 0
    private var profileStep: Float = 1
    private var hugA: [Float] = []
    private var hugFront: [Float] = []
    private var hugBack: [Float] = []
    private var hugBoxy: [Float] = []
    private var hugRound: [Float] = []
    private var bodyTopBin = 0
    private var ease: Float = 0

    private var elements: [SCNGeometryElement] = []
    private var texcoords: SCNGeometrySource?
    private var pos: [SIMD3<Float>] = []
    private var nrm: [SIMD3<Float>] = []
    private var last = SIMD3<Float>(-1, 0, 0)

    private var cords: [(pivot: SCNNode, knee: SCNNode, side: Float)] = []
    private var cordLength: Float = 0.2

    init(around bag: SCNNode) {
        setUpMaterials()
        let ease: Float = 0.032
        measure(bag, ease: ease)
        buildRows()
        buildMesh()
        buildCords()
        node.addChildNode(cloth)
        pose(0, drape: 0, billow: 0)
    }

    // MARK: - Materials

    private func setUpMaterials() {
        // Warm ivory flannel: matte, with a soft sheen at grazing angles.
        fabric.lightingModel = .physicallyBased
        fabric.diffuse.contents = NSColor(srgbRed: 0.86, green: 0.82, blue: 0.75, alpha: 1)
        fabric.roughness.contents = NSNumber(value: 0.88)
        fabric.metalness.contents = NSNumber(value: 0)
        fabric.clearCoat.contents = NSNumber(value: 0.12)
        fabric.clearCoatRoughness.contents = NSNumber(value: 0.55)
        if let scan = Textures.fabric("cotton") {
            // Scanned cotton (a 26.4 cm sample; 1 unit = 30 cm), at true scale.
            let tile = SCNMatrix4MakeScale(30 / 26.4, 30 / 26.4, 1)
            fabric.normal.contents = scan.normal
            fabric.normal.intensity = 0.8
            fabric.roughness.contents = scan.roughness
            fabric.ambientOcclusion.contents = scan.occlusion
            fabric.multiply.contents = scan.detail
            for p in [fabric.normal, fabric.roughness, fabric.ambientOcclusion, fabric.multiply] { p.contentsTransform = tile }
        } else {
            fabric.normal.contents = Textures.cotton()
            fabric.normal.intensity = 0.35
            fabric.normal.contentsTransform = SCNMatrix4MakeScale(9, 9, 1)
            fabric.multiply.contents = Textures.mottle()
            fabric.multiply.contentsTransform = SCNMatrix4MakeScale(1.2, 1.2, 1)
        }
        for p in [fabric.normal, fabric.roughness, fabric.ambientOcclusion, fabric.multiply] {
            p.wrapS = .repeat
            p.wrapT = .repeat
            p.mipFilter = .linear
        }
        fabric.isDoubleSided = true

        // Cord a shade deeper, tipped in matte tan leather.
        cordMaterial.lightingModel = .physicallyBased
        cordMaterial.diffuse.contents = NSColor(srgbRed: 0.8, green: 0.75, blue: 0.67, alpha: 1)
        cordMaterial.roughness.contents = NSNumber(value: 0.9)
        cordMaterial.metalness.contents = NSNumber(value: 0)
        cordMaterial.normal.contents = Textures.fabric("cotton")?.normal ?? Textures.cotton()
        cordMaterial.normal.intensity = 0.6
        cordMaterial.normal.contentsTransform = SCNMatrix4Rotate(SCNMatrix4MakeScale(3, 3, 1), 0.6, 0, 0, 1)
        cordMaterial.normal.wrapS = .repeat
        cordMaterial.normal.wrapT = .repeat
        tipMaterial.lightingModel = .physicallyBased
        tipMaterial.diffuse.contents = NSColor(srgbRed: 0.72, green: 0.6, blue: 0.47, alpha: 1)
        tipMaterial.roughness.contents = NSNumber(value: 0.6)
        tipMaterial.metalness.contents = NSNumber(value: 0)
    }

    // MARK: - Fitting

    /// Samples the bag's outline by height, from its vertices (or bounding
    /// boxes for shapes not yet tessellated). Thin parts (straps, tassels)
    /// only count close to the body, so ones that dangle off to the sides or
    /// below just hang out of the cloth.
    private func measure(_ bag: SCNNode, ease: Float) {
        var solid: [SIMD3<Float>] = []
        var thinParts: [SIMD3<Float>] = []
        bag.enumerateHierarchy { node, _ in
            guard let geometry = node.geometry, !node.isHidden else { return }
            let m = node.simdConvertTransform(matrix_identity_float4x4, to: bag)
            var points: [SIMD3<Float>] = []
            func add(_ p: SIMD3<Float>) {
                let q = m * SIMD4(p, 1)
                points.append([q.x, q.y, q.z])
            }
            let (lo, hi) = geometry.boundingBox
            // Built-in shapes make their vertices lazily on the render thread
            // (asking early races it), so those go by bounding box.
            let sources = type(of: geometry) == SCNGeometry.self ? geometry.sources(for: .vertex) : []
            if let s = sources.first, s.vectorCount > 0, s.usesFloatComponents, s.bytesPerComponent == 4 {
                let step = max(1, s.vectorCount / 4000)
                s.data.withUnsafeBytes { raw in
                    for i in stride(from: 0, to: s.vectorCount, by: step) {
                        let o = s.dataOffset + i * s.dataStride
                        add([raw.loadUnaligned(fromByteOffset: o, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                             raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self)])
                    }
                }
            } else {
                let steps = max(1, Int(Float(hi.y - lo.y) / 0.02))
                for k in 0...steps {
                    let y = Float(lo.y) + Float(hi.y - lo.y) * Float(k) / Float(steps)
                    for i in 0..<4 {
                        add([Float(i & 1 == 0 ? lo.x : hi.x), y, Float(i & 2 == 0 ? lo.z : hi.z)])
                    }
                }
            }
            let extent = points.reduce((SIMD3<Float>(repeating: .infinity), SIMD3<Float>(repeating: -.infinity))) {
                (simd_min($0.0, $1), simd_max($0.1, $1))
            }
            let size = extent.1 - extent.0
            points.removeAll { !($0.x.isFinite && $0.y.isFinite && $0.z.isFinite) }
            if points.isEmpty { return }
            if size.min() < 0.05 { thinParts += points } else { solid += points }
        }
        if solid.isEmpty { solid = thinParts }
        let minY = solid.map(\.y).min() ?? 0, maxY = (solid + thinParts).map(\.y).max() ?? 1
        let bins = 48
        profileY0 = minY
        profileStep = max(1e-4, (maxY - minY) / Float(bins - 1))
        func bin(_ y: Float) -> Int {
            let f = ((y - minY) / profileStep).rounded()
            return f.isFinite ? min(bins - 1, max(0, Int(f))) : 0
        }
        var a = [Float](repeating: 0, count: bins)
        var front = [Float](repeating: -.infinity, count: bins)
        var back = [Float](repeating: .infinity, count: bins)
        for p in solid {
            let i = bin(p.y)
            a[i] = max(a[i], abs(p.x))
            front[i] = max(front[i], p.z)
            back[i] = min(back[i], p.z)
        }
        let highest = (0..<bins).last { front[$0] != -.infinity } ?? 0
        var points = solid
        for p in thinParts where p.y >= minY {
            let i = min(bin(p.y), highest)
            let near = (max(0, i - 2)...min(highest, i + 2)).map { a[$0] }.max() ?? 0
            if abs(p.x) <= near + 0.08 && p.z <= front[i] + 0.1 && p.z >= back[i] - 0.1 || bin(p.y) > highest {
                points.append(p)
            }
        }
        for p in points {
            let i = bin(p.y)
            a[i] = max(a[i], abs(p.x))
            front[i] = max(front[i], p.z)
            back[i] = min(back[i], p.z)
        }
        // Fill gaps.
        for i in 0..<bins where front[i] == -.infinity {
            let j = (0..<bins).filter { front[$0] != -.infinity }.min { abs($0 - i) < abs($1 - i) } ?? i
            a[i] = a[j]; front[i] = front[j]; back[i] = back[j]
        }
        // Top of the body: the highest height still near its full width and
        // with some depth. Handles above it get room; thin straps and chains
        // just come out through the cloth.
        let depth = zip(front, back).map { $0 - $1 }
        let deepest = depth.max() ?? 0
        let widest = (0..<bins).filter { depth[$0] > deepest * 0.5 }.map { a[$0] }.max() ?? 0
        let top = (0..<bins).last { a[$0] > widest * 0.7 && depth[$0] > deepest * 0.2 } ?? bins - 1
        let middle = (front[top] + back[top]) / 2
        var thin = [Bool](repeating: false, count: bins)
        let above = depth[(top + 1)...].sorted()
        if !above.isEmpty && above[above.count / 2] < deepest * 0.2 {
            for i in (top + 1)..<bins { a[i] = 0; front[i] = middle; back[i] = middle; thin[i] = true }
        }
        bodyTopBin = top
        // How much a boxy (n = 4) or round ring of that width and depth must
        // grow to take in the corners too.
        var boxyFit = [Float](repeating: 1, count: bins), roundFit = boxyFit
        for p in points {
            let i = min(bins - 1, max(0, Int(((p.y - minY) / profileStep).rounded())))
            guard !thin[i] else { continue }
            let x = abs(p.x) / max(1e-4, a[i])
            let z = abs(p.z - (front[i] + back[i]) / 2) / max(1e-4, (front[i] - back[i]) / 2)
            boxyFit[i] = max(boxyFit[i], pow(pow(x, 4) + pow(z, 4), 0.25))
            roundFit[i] = max(roundFit[i], (x * x + z * z).squareRoot())
        }
        // Cloth spans hollows in the body (a waist, a recessed panel) rather
        // than tucking into them: take the hull of the outline up to the
        // top of the body.
        func hull(_ v: inout [Float], _ sign: Float) {
            let w = v.map { $0 * sign }
            for i in 0...top {
                var best = w[i]
                for j in 0..<i { for k in (i + 1)..<(top + 1) {
                    best = max(best, w[j] + (w[k] - w[j]) * Float(i - j) / Float(k - j))
                } }
                v[i] = best * sign
            }
        }
        if top > 1 { hull(&a, 1); hull(&front, 1); hull(&back, -1) }
        // Soften: cloth bridges small dips rather than tucking in.
        // (Within the body: the body's edge mustn't bleed up into the neck.)
        func spread(_ v: [Float], _ f: (Float, Float) -> Float) -> [Float] {
            v.indices.map { i in
                i > top ? v[i] : (max(0, i - 2)...min(top, i + 2)).reduce(v[i]) { f($0, v[$1]) }
            }
        }
        func blur(_ v: [Float]) -> [Float] {
            v.indices.map { i in (v[max(0, i - 1)] + 2 * v[i] + v[min(bins - 1, i + 1)]) / 4 }
        }
        hugA = blur(blur(spread(a, max)))
        hugFront = blur(blur(spread(front, max)))
        hugBack = blur(blur(spread(back, min)))
        hugBoxy = blur(spread(boxyFit, max))
        hugRound = blur(spread(roundFit, max))
        self.ease = ease
        bottom = minY - ease * 0.6
    }

    /// The smallest ring (boxy … round) around the bag at this height, plus ease.
    private func hug(_ y: Float, round: Float = 0) -> (a: Float, front: Float, back: Float) {
        let f = min(Float(hugA.count - 1), max(0, (y - profileY0) / profileStep))
        let i = min(hugA.count - 2, Int(f)), t = f - Float(i)
        func l(_ v: [Float]) -> Float { v[i] + (v[i + 1] - v[i]) * t }
        let fit = l(hugBoxy) + (l(hugRound) - l(hugBoxy)) * round
        let z = (l(hugFront) + l(hugBack)) / 2, b = (l(hugFront) - l(hugBack)) / 2 * fit + ease
        return (l(hugA) * fit + ease, z + b, z - b)
    }

    // MARK: - Shape

    private func buildRows() {
        let n = hugA.count
        let top = profileY0 + profileStep * Float(n - 1)
        let widest = hugA[0...bodyTopBin].max() ?? 0.5
        let bodyTop = profileY0 + profileStep * Float(bodyTopBin)
        cinchY = min(bodyTop + 0.085, bodyTop + (top - bodyTop) * 0.4)
        let body = hug(bodyTop - 0.02)
        let neckA = max(hug(cinchY, round: 1).a + 0.01, widest * 0.24)
        let neckB = neckA * 0.62
        let neckZ = (body.front + body.back) / 2
        let ruffle: Float = 0.07
        cordLength = 0.26 * (widest / 0.5)

        var rows: [Row] = []
        var looseRows: [Row] = []
        func add(_ r: Row, _ l: Row) { rows.append(r); looseRows.append(l) }
        func around(_ y: Float, round: Float) -> Row {
            let h = hug(y)
            return Row(y: y, a: h.a, b: (h.front - h.back) / 2, z: (h.front + h.back) / 2, round: round)
        }

        // Under the bag: a soft rounded base.
        let base = around(bottom + 0.05, round: 0)
        let corner: Float = 0.06
        add(Row(y: bottom, a: 0, b: 0, z: base.z, round: 0), Row(y: bottom, a: 0, b: 0, z: base.z, round: 0))
        for f: Float in [0.45, 0.8] {
            let r = Row(y: bottom, a: (base.a - corner) * f, b: (base.b - corner) * f, z: base.z, round: 0)
            add(r, r)
        }
        for k in 0...4 {
            let phi = Float(k) / 4 * .pi / 2
            let y = bottom + corner * (1 - cos(phi))
            let h = around(max(y, bottom + 0.05), round: 0)
            let r = Row(y: y, a: h.a - corner + corner * sin(phi), b: h.b - corner + corner * sin(phi), z: h.z, round: 0)
            add(r, r)
        }
        // Up the body.
        let bodyStart = bottom + corner
        let bodyRows = 14
        for k in 1...bodyRows {
            let y = bodyStart + (bodyTop - bodyStart) * Float(k) / Float(bodyRows)
            let r = around(y, round: 0)
            add(r, r)
        }
        // Over the shoulder to the cinch; loosened, it barely narrows.
        let shoulderRows = 12
        let topRow = rows.last!
        for k in 1...shoulderRows {
            let t = Float(k) / Float(shoulderRows)
            let y = bodyTop + (cinchY - bodyTop) * t
            let pull = pow(t, 1.8)
            let w = Row(y: y, a: topRow.a + (neckA - topRow.a) * pull, b: topRow.b + (neckB - topRow.b) * pull,
                        z: topRow.z + (neckZ - topRow.z) * pull, round: smoothstep(0, 1, t))
            let l = Row(y: bodyTop + (cinchY - 0.02 - bodyTop) * t, a: topRow.a * (1 - 0.1 * t), b: topRow.b * (1 - 0.1 * t),
                        z: topRow.z, round: 0.3 * t)
            add(w, l)
        }
        cinchRow = rows.count - 1
        // Drawstring channel, then the ruffle flaring out above it; loosened,
        // it opens into a wide, soft mouth.
        for (y, grow) in [(Float(0.012), Float(0.01)), (0.022, 0.004)] {
            let w = Row(y: cinchY + y, a: neckA + grow, b: neckB + grow, z: neckZ, round: 1)
            let l = Row(y: cinchY - 0.02 + y * 0.6, a: topRow.a * 0.9 + grow, b: topRow.b * 0.9 + grow, z: topRow.z, round: 0.3)
            add(w, l)
        }
        let ruffleRows = 6
        for k in 1...ruffleRows {
            let t = Float(k) / Float(ruffleRows)
            let w = Row(y: cinchY + 0.022 + ruffle * t, a: neckA + 0.045 * pow(t, 1.3), b: neckB + 0.04 * pow(t, 1.3),
                        z: neckZ, round: 1)
            let l = Row(y: cinchY - 0.008 + ruffle * 0.8 * t, a: topRow.a * 0.9 + 0.035 * t,
                        b: topRow.b * 0.9 + 0.035 * t, z: topRow.z, round: 0.3)
            add(w, l)
        }
        wrapped = rows
        loose = looseRows

        bodyPerimeter = Self.perimeter(topRow.a, topRow.b, round: 0)
        arc = [0]
        for i in 1..<rows.count {
            arc.append(arc[i - 1] + hypot(rows[i].y - rows[i - 1].y, rows[i].a - rows[i - 1].a))
        }
        fabricLength = rows.indices.map { i in
            i < Self.baseRows ? Self.perimeter(rows[i].a, rows[i].b, round: 0) : bodyPerimeter * 1.06
        }
        freedom = rows.indices.map { i in
            i > cinchRow ? 0.35 + 0.65 * Float(i - cinchRow) / Float(rows.count - 1 - cinchRow)
                : 0.06 * smoothstep(bottom, cinchY, rows[i].y)
        }
    }

    /// Superellipse-ish ring perimeter.
    private static func perimeter(_ a: Float, _ b: Float, round: Float) -> Float {
        let h = pow(a - b, 2) / max(1e-6, pow(a + b, 2))
        let ellipse = Float.pi * (a + b) * (1 + 3 * h / (10 + sqrt(4 - 3 * h)))
        return ellipse * (1.1 - 0.1 * round)
    }

    private func buildMesh() {
        let seg = Self.segments
        // Boxy outline (n = 4) spaced evenly along its length at the body's
        // proportions, so the weave isn't stretched across the panels.
        let body = wrapped[Self.baseRows + 2]
        var dense: [SIMD2<Float>] = []
        var length: [Float] = [0]
        for i in 0...720 {
            let t = Float(i % 720) / 720 * 2 * .pi
            let cs = cos(t), sn = sin(t)
            dense.append([copysign(sqrt(abs(cs)), cs), copysign(sqrt(abs(sn)), sn)])
            if i > 0 {
                length.append(length[i - 1] + simd_length((dense[i] - dense[i - 1]) * SIMD2(body.a, body.b)))
            }
        }
        var j = 0
        for c in 0...seg {
            let target = Float(c) / Float(seg) * length[720]
            while j < 719 && length[j + 1] < target { j += 1 }
            let f = min(1, max(0, (target - length[j]) / max(1e-6, length[j + 1] - length[j])))
            boxy.append(dense[j] + (dense[j + 1] - dense[j]) * f)
            let theta = Float(c % seg) / Float(seg) * 2 * .pi
            circle.append([cos(theta), sin(theta)])
        }
        let rows = wrapped.count
        for r in 0..<rows {
            let y = wrapped[r].y
            for c in 0...seg {
                let theta = Float(c % seg) / Float(seg) * 2 * .pi
                // Gathers: two out-of-step waves, drifting a little with height
                // and varying in depth so they read as cloth, not fluting.
                let n: Float = 21
                let drift = 0.5 * sin(y * 3.1 + 0.4) + 0.25 * sin(theta * 3 + y * 5)
                let depth = 0.7 + 0.3 * sin(theta * 4 + 1.3) * sin(theta * 2.2 + 0.7)
                let g = (0.72 * sin(n * theta + drift) + 0.28 * sin(n * 1.62 * theta + 2.1 - drift)) * depth
                gather.append(g)
                // Broad soft folds over the body.
                drapeWave.append(sin(9 * theta + 0.8 + y * 1.5) * 0.6 + sin(5 * theta - 0.4 + y * 2.5) * 0.4)
            }
        }
        var idx: [UInt32] = []
        for r in 0..<(rows - 1) {
            for c in 0..<seg {
                let a = UInt32(r * cols + c), b = a + 1
                let up = a + UInt32(cols), upB = up + 1
                idx += [a, up, b, b, up, upB]
            }
        }
        elements = [SCNGeometryElement(indices: idx, primitiveType: .triangles)]
        var uv: [SIMD2<Float>] = []
        for r in 0..<rows {
            for c in 0...seg { uv.append([Float(c) / Float(seg) * bodyPerimeter, arc[r]]) }
        }
        texcoords = SCNGeometrySource(
            data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count,
            usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4,
            dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride)
        pos = [SIMD3<Float>](repeating: .zero, count: rows * cols)
        nrm = pos
    }

    private func buildCords() {
        let radius = 0.0085 * cordLength / 0.26
        for side: Float in [-1, 1] {
            let pivot = SCNNode()
            let upper = SCNNode(geometry: capsule(radius, cordLength * 0.55, cordMaterial))
            upper.simdPosition = [0, -cordLength * 0.275, 0]
            pivot.addChildNode(upper)
            let knee = SCNNode()
            knee.simdPosition = [0, -cordLength * 0.5, 0]
            pivot.addChildNode(knee)
            let lower = SCNNode(geometry: capsule(radius, cordLength * 0.55, cordMaterial))
            lower.simdPosition = [0, -cordLength * 0.25, 0]
            knee.addChildNode(lower)
            // Finished ends: a slim leather tip over the cord.
            let tip = SCNNode(geometry: capsule(radius * 1.7, cordLength * 0.2, tipMaterial))
            tip.simdPosition = [0, -cordLength * 0.5, 0]
            knee.addChildNode(tip)
            node.addChildNode(pivot)
            cords.append((pivot, knee, side))
        }
    }

    private func capsule(_ r: Float, _ h: Float, _ m: SCNMaterial) -> SCNGeometry {
        let g = SCNCapsule(capRadius: CGFloat(r), height: CGFloat(h))
        g.radialSegmentCount = 16
        g.heightSegmentCount = 1
        g.capSegmentCount = 6
        g.materials = [m]
        return g
    }

    // MARK: - Posing

    /// - u: 0 wrapped … 1 off. The drawstring loosens, the cotton slides down
    ///   off the bag, slumping as it goes, and drops away.
    /// - drape: sideways lag of the loose cotton; billow: its bounce.
    /// - cordAngles: the cord ends' pendulums, relative to the bag.
    func pose(_ u: Float, drape: Float, billow: Float, cordAngles: SIMD2<Float> = .zero) {
        let state = SIMD3(u, drape, billow)
        if simd_distance(state, last) > 1e-4 {
            last = state
            shape(u, drape: drape, billow: billow)
        }
        poseCords(u, cordAngles)
    }

    private func shape(_ u: Float, drape: Float, billow: Float) {
        let loosen = smoothstep(0, 0.28, u)
        let slide = smoothstep(0.08, 0.8, u)
        let fall = smoothstep(0.6, 1, u)
        let rows = wrapped.count
        // It slips down off the bag: the mouth slides past the bottom while
        // the base, hanging below, only sinks a little, so the cotton
        // slumps into soft folds in between. Then it drops away.
        let top = wrapped[rows - 1].y
        let span = top - bottom
        let shift = slide * (span + 0.1)
        let sackBottom = bottom - 0.26 * (1 - exp(-shift / 0.26)) - fall * fall * 0.2
        let mouth = top - shift - fall * fall * 0.2
        let slump = 1 - (mouth - sackBottom) / span
        let seg = Self.segments

        for r in 0..<rows {
            var row = wrapped[r].mix(loose[r], loosen)
            let f = (row.y - bottom) / span
            row.y = sackBottom + f * (mouth - sackBottom)
            // Slumped cotton bellies out.
            let belly = slump * 0.07 * sin(.pi * min(1, max(0, f))) * (r < Self.baseRows ? 0 : 1)
            row.a += belly
            row.b += belly
            // Never inside the bag, while there's bag beside it.
            if r >= Self.baseRows {
                let hg = hug(row.y, round: row.round)
                let on = smoothstep(bottom - 0.1, bottom + 0.04, row.y)
                let front = row.z + row.b + max(0, hg.front - row.z - row.b) * on
                let back = row.z - row.b - max(0, row.z - row.b - hg.back) * on
                row.a += max(0, hg.a - row.a) * on
                row.b = (front - back) / 2
                row.z = (front + back) / 2
                row.round *= 1 - slide
            }
            let free = min(1, freedom[r] * (1 + loosen) + slide * 0.4)
            // A hop bounces the ruffle open and the slack cotton up and down.
            if r > cinchRow {
                let flare = billow * 0.06 * freedom[r]
                row.a += flare
                row.b += flare
            }
            row.y -= billow * 0.025 * free

            // Spare cotton round this ring gathers into folds: a sine of depth
            // A over perimeter P adds about (πAN/P)² of length. Folds stand
            // out from the bag rather than into it.
            let p = Self.perimeter(row.a, row.b, round: row.round)
            let excess = max(0, fabricLength[r] / p - 1)
            let cap: Float = r > cinchRow ? 0.05 : 0.034
            var fold = min(cap, 1.4 * p * sqrt(excess) / (.pi * 21)) * (1 + 0.5 * billow * free)
            // Crumpled while it moves, more so as it slumps.
            fold = max(fold, 0.016 * sin(.pi * slide), slump * 0.035)
            // Broad soft folds down the body.
            let soft = Float(0.024) * smoothstep(bottom + 0.04, bottom + 0.3, wrapped[r].y)
                * (1 - smoothstep(cinchY - 0.05, cinchY, wrapped[r].y))
            let dx = drape * 0.09 * free
            let base = r * cols
            for c in 0...seg {
                let unit = boxy[c] + (circle[c] - boxy[c]) * row.round
                let outward = simd_normalize(SIMD2(unit.x / max(row.a, 1e-4), unit.y / max(row.b, 1e-4)))
                let i = base + c
                let g = gather[i]
                let d = fold * (0.5 + 0.5 * g) + soft * (0.5 + 0.5 * drapeWave[i])
                let q = SIMD2(unit.x * row.a, unit.y * row.b + row.z) + outward * d
                // The ruffle's edge isn't cut dead level.
                let lift = r > cinchRow ? d * 0.4 * freedom[r] : 0
                pos[i] = [q.x + dx, row.y + lift, q.y]
            }
        }
        // Bottom centre.
        for c in 0...seg { pos[c].x = 0; pos[c].z = wrapped[0].z }

        // Normals from the grid.
        for r in 0..<rows {
            for c in 0...seg {
                let cl = c == 0 ? seg - 1 : c - 1, cr = c == seg ? 1 : c + 1
                let along = pos[r * cols + cr] - pos[r * cols + cl]
                let up = pos[min(rows - 1, r + 1) * cols + c] - pos[max(0, r - 1) * cols + c]
                let n = simd_cross(up, along)
                nrm[r * cols + c] = simd_length(n) > 1e-9 ? simd_normalize(n) : [0, -1, 0]
            }
        }
        for c in 0...seg { nrm[c] = [0, -1, 0] }

        let stride = MemoryLayout<SIMD3<Float>>.stride
        let vertices = SCNGeometrySource(
            data: pos.withUnsafeBytes { Data($0) }, semantic: .vertex, vectorCount: pos.count,
            usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
            dataOffset: 0, dataStride: stride)
        let normals = SCNGeometrySource(
            data: nrm.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: nrm.count,
            usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
            dataOffset: 0, dataStride: stride)
        let geometry = SCNGeometry(sources: [vertices, normals] + (texcoords.map { [$0] } ?? []), elements: elements)
        geometry.materials = [fabric]
        cloth.geometry = geometry
    }

    /// Cords come out of the front of the cinch and lie over the cloth
    /// below it (riding down with it), their ends swinging free.
    private func poseCords(_ u: Float, _ angles: SIMD2<Float>) {
        let loosen = smoothstep(0, 0.28, u)
        let fade = CGFloat(1 - smoothstep(0.4, 0.6, u))
        let seg = Self.segments
        let half = cordLength / 2
        let lift = 0.009 * cordLength / 0.26
        for (i, cord) in cords.enumerated() {
            cord.pivot.opacity = fade
            guard fade > 0 else { continue }
            // The ends part as the drawstring lets go.
            let c = seg / 4 + Int((cord.side * (2 + 7 * loosen)).rounded())
            func surface(_ r: Int) -> SIMD3<Float> { pos[r * cols + c] + nrm[r * cols + c] * lift }
            let anchor = surface(cinchRow)
            // Where each half reaches, lying on the cloth.
            func reach(from start: SIMD3<Float>, below row: Int) -> (SIMD3<Float>, Int) {
                for r in stride(from: row - 1, through: 0, by: -1) {
                    let p = surface(r)
                    if simd_distance(p, start) >= half { return (start + simd_normalize(p - start) * half, r) }
                }
                return (start + SIMD3(0, -half, 0), 0)
            }
            let (knee, kneeRow) = reach(from: anchor, below: cinchRow)
            let (tip, _) = reach(from: knee, below: kneeRow + 1)
            func turn(_ dir: SIMD3<Float>) -> simd_quatf {
                simd_quatf(from: [0, -1, 0], to: simd_length(dir) > 1e-5 ? simd_normalize(dir) : [0, -1, 0])
            }
            // The upper half is held by the cloth; the free end swings.
            let swing = angles[i]
            let upper = simd_quatf(angle: swing * 0.3 + cord.side * 0.06, axis: [0, 0, 1]) * turn(knee - anchor)
            let lower = simd_quatf(angle: swing, axis: [0, 0, 1]) * turn(tip - knee)
            cord.pivot.simdPosition = anchor
            cord.pivot.simdOrientation = upper
            cord.knee.simdOrientation = upper.inverse * lower
        }
    }
}

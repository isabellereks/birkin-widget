import AppKit
import SceneKit
import simd

/// The heavy unbleached cotton drawstring bag the bag arrives in, cut to fit
/// whatever bag it's wrapped around: cloth with body over the bag, still
/// creased from being folded in its box, broad gathers under a stitched
/// drawstring channel, a rolled hem on the frill, and two cord ends dangling.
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
    private let holeMaterial = SCNMaterial()
    private let threadMaterial = SCNMaterial()
    private let cordGroup = SCNNode()
    private var eyelets: [SCNNode] = []
    private var cordRadius: Float = 0.01
    private let stitches = SCNNode()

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
    /// Box-fold creases and side seams: a fixed outward ridge per vertex.
    private var crease: [Float] = []
    private var cinchRow = 0
    /// Top of the drawstring channel (its lower seam is `cinchRow`).
    private var casingTopRow = 0
    /// Rings rolled over the frill's top edge and back down inside it.
    private static let hemRows = 3
    private var meshRows: Int { wrapped.count + Self.hemRows }
    private var bodyStartY: Float = 0
    private var bodyTopY: Float = 0
    private var creaseY: Float = 0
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
    private var topOutward = [SIMD2<Float>](repeating: [1, 0], count: DustBag.segments + 1)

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
        node.addChildNode(stitches)
        pose(0, drape: 0, billow: 0)
    }

    // MARK: - Materials

    private func setUpMaterials() {
        // Heavy unbleached cotton: oat-coloured with natural flecks, fully
        // matte (no gloss at all), and a soft brushed nap that catches light
        // only at grazing angles, the way flannel does and satin doesn't.
        fabric.lightingModel = .physicallyBased
        fabric.diffuse.contents = Self.unbleached()
        // Flecks and slubs at real size: one tile is 12 cm.
        fabric.diffuse.contentsTransform = SCNMatrix4MakeScale(30 / 12, 30 / 12, 1)
        fabric.diffuse.wrapS = .repeat
        fabric.diffuse.wrapT = .repeat
        fabric.diffuse.mipFilter = .linear
        fabric.roughness.contents = NSNumber(value: 0.97)
        fabric.metalness.contents = NSNumber(value: 0)
        if let scan = Textures.fabric("cotton") {
            // Scanned cotton (a 26.4 cm sample; 1 unit = 30 cm), at true scale.
            let tile = SCNMatrix4MakeScale(30 / 26.4, 30 / 26.4, 1)
            fabric.normal.contents = scan.normal
            fabric.normal.intensity = 1
            fabric.ambientOcclusion.contents = scan.occlusion
            fabric.multiply.contents = scan.detail
            for p in [fabric.normal, fabric.ambientOcclusion, fabric.multiply] { p.contentsTransform = tile }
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
        // Nap: fibres standing off the cloth brighten it toward the
        // silhouette and soften the falloff, instead of a specular streak.
        fabric.shaderModifiers = [.fragment: """
            float nv = saturate(abs(dot(normalize(_surface.normal), normalize(_surface.view))));
            // Only on cloth turned away from the camera at the sides; tops seen
            // edge-on are just lit cotton, not a bright rim.
            float rim = pow(1.0 - nv, 2.6) * (1.0 - saturate(abs(normalize(_surface.normal).y) * 1.4));
            _output.color.rgb = _output.color.rgb * (0.96 + 0.2 * rim) + float3(0.016, 0.014, 0.011) * rim;
            """]

        // Stitching in a slightly deeper cotton thread.
        threadMaterial.lightingModel = .physicallyBased
        threadMaterial.diffuse.contents = NSColor(srgbRed: 0.64, green: 0.58, blue: 0.48, alpha: 1)
        threadMaterial.roughness.contents = NSNumber(value: 0.92)
        threadMaterial.metalness.contents = NSNumber(value: 0)
        threadMaterial.isDoubleSided = true

        // Cord: plain cotton a few shades deeper than the cloth, fully matte,
        // with the fine fibres of each ply running against its twist.
        cordMaterial.lightingModel = .physicallyBased
        cordMaterial.diffuse.contents = NSColor(srgbRed: 0.56, green: 0.47, blue: 0.37, alpha: 1)
        cordMaterial.roughness.contents = NSNumber(value: 0.95)
        cordMaterial.metalness.contents = NSNumber(value: 0)
        cordMaterial.normal.contents = Self.fibres()
        cordMaterial.normal.intensity = 0.8
        cordMaterial.normal.wrapS = .repeat
        cordMaterial.normal.wrapT = .repeat
        cordMaterial.normal.mipFilter = .linear
        cordMaterial.shaderModifiers = fabric.shaderModifiers

        holeMaterial.lightingModel = .constant
        holeMaterial.diffuse.contents = NSColor(srgbRed: 0.22, green: 0.18, blue: 0.14, alpha: 1)
    }

    private static var fibresCache: CGImage?

    /// Tangent-space normals for fibres lying diagonally across a ply.
    /// Tiled per cord: u goes twice round, v along one circumference.
    private static func fibres() -> CGImage? {
        if let fibresCache { return fibresCache }
        let size = 128
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let u = Float(x) / Float(size), v = Float(y) / Float(size)
                // Fine diagonal fibres plus a slower irregularity.
                let phase = (u * 9 + v * 14) * 2 * .pi
                let wobble = 0.6 * sin((u * 3 - v * 5) * 2 * .pi)
                let slope = cos(phase + wobble) * 0.55
                let nx = slope * 0.55, ny = slope * 0.85
                let nz = (1 - nx * nx - ny * ny).squareRoot()
                let i = (y * size + x) * 4
                px[i] = UInt8((nx * 0.5 + 0.5) * 255)
                px[i + 1] = UInt8((ny * 0.5 + 0.5) * 255)
                px[i + 2] = UInt8((nz * 0.5 + 0.5) * 255)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB),
              let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        fibresCache = image
        return image
    }

    private static var unbleachedCache: CGImage?

    /// Unbleached cotton: oat ground, faint cloudy variation, slubs (thicker
    /// stretches of yarn) running along the weft, and the dark specks of
    /// seed husk natural cotton keeps.
    private static func unbleached() -> CGImage? {
        if let unbleachedCache { return unbleachedCache }
        let size = 512
        var seed: UInt64 = 0xC0770
        func random() -> Float {
            // SplitMix64: the same cloth every launch.
            seed &+= 0x9E37_79B9_7F4A_7C15
            var z = seed
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Float((z ^ (z >> 31)) >> 40) / Float(1 << 24)
        }
        func noise(_ cells: Int) -> [Float] {
            let grid = (0..<(cells * cells)).map { _ in random() }
            var out = [Float](repeating: 0, count: size * size)
            for y in 0..<size { for x in 0..<size {
                let fx = Float(x) / Float(size) * Float(cells), fy = Float(y) / Float(size) * Float(cells)
                let x0 = Int(fx) % cells, y0 = Int(fy) % cells
                let x1 = (x0 + 1) % cells, y1 = (y0 + 1) % cells
                let tx = smoothstep(0, 1, fx - floor(fx)), ty = smoothstep(0, 1, fy - floor(fy))
                let a = grid[y0 * cells + x0] + (grid[y0 * cells + x1] - grid[y0 * cells + x0]) * tx
                let b = grid[y1 * cells + x0] + (grid[y1 * cells + x1] - grid[y1 * cells + x0]) * tx
                out[y * size + x] = a + (b - a) * ty
            } }
            return out
        }
        let cloud = noise(4), mid = noise(16)
        var shade = [Float](repeating: 0, count: size * size)
        for i in shade.indices { shade[i] = (cloud[i] - 0.5) * 0.05 + (mid[i] - 0.5) * 0.03 }
        // Slubs: short soft streaks along the weft, a touch lighter or darker.
        for _ in 0..<90 {
            let cx = Int(random() * Float(size)), cy = Int(random() * Float(size))
            let len = 20 + Int(random() * 50)
            let amt = -0.05 + random() * 0.09
            for dx in -len...len {
                let w = 1 - Float(abs(dx)) / Float(len)
                for dy in -1...1 {
                    let i = ((cy + dy + size) % size) * size + (cx + dx + size) % size
                    shade[i] += amt * w * (dy == 0 ? 1 : 0.4)
                }
            }
        }
        // Husk flecks: small, dark, slightly elongated.
        var fleck = [Float](repeating: 0, count: size * size)
        for _ in 0..<28 {
            let cx = Int(random() * Float(size)), cy = Int(random() * Float(size))
            let r = 1.4 + random() * 1.8, stretch = 1 + random() * 1.8
            let angle = random() * .pi
            let strength = 0.15 + random() * 0.35
            let reach = Int(r * stretch) + 2
            for dy in -reach...reach { for dx in -reach...reach {
                let u = Float(dx) * cos(angle) + Float(dy) * sin(angle)
                let v = -Float(dx) * sin(angle) + Float(dy) * cos(angle)
                let d = ((u / stretch) * (u / stretch) + v * v).squareRoot() / r
                guard d < 1 else { continue }
                let i = ((cy + dy + size) % size) * size + (cx + dx + size) % size
                fleck[i] = max(fleck[i], strength * (1 - d * d))
            } }
        }
        // Oat ground and a brown husk colour (sRGB).
        let ground: SIMD3<Float> = [0.86, 0.815, 0.735], husk: SIMD3<Float> = [0.5, 0.42, 0.33]
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for i in 0..<(size * size) {
            var c = ground * (1 + shade[i])
            c += (husk - c) * fleck[i]
            px[i * 4] = UInt8(max(0, min(255, c.x * 255)))
            px[i * 4 + 1] = UInt8(max(0, min(255, c.y * 255)))
            px[i * 4 + 2] = UInt8(max(0, min(255, c.z * 255)))
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        let image = CGImage(width: size, height: size, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: size * 4,
                            space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        unbleachedCache = image
        return image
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
        // Up the body, finely enough to hold a pressed crease.
        let bodyStart = bottom + corner
        let bodyRows = 30
        for k in 1...bodyRows {
            let y = bodyStart + (bodyTop - bodyStart) * Float(k) / Float(bodyRows)
            let r = around(y, round: 0)
            add(r, r)
        }
        bodyStartY = bodyStart
        bodyTopY = bodyTop
        // Folded in half in its box: the crease sits a little below the middle.
        creaseY = bodyStart + (bodyTop - bodyStart) * 14 / Float(bodyRows)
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
        // Drawstring channel: a stitched casing, plump with the cord inside,
        // then the frill flaring out above it; loosened, it opens into a
        // wide, soft mouth.
        let casing: Float = 0.05
        for (t, grow) in [(Float(0.2), Float(0.009)), (0.5, 0.014), (0.8, 0.009), (1, 0.003)] {
            let w = Row(y: cinchY + casing * t, a: neckA + grow, b: neckB + grow, z: neckZ, round: 1)
            let l = Row(y: cinchY - 0.02 + casing * 0.6 * t, a: topRow.a * 0.9 + grow, b: topRow.b * 0.9 + grow,
                        z: topRow.z, round: 0.3)
            add(w, l)
        }
        casingTopRow = rows.count - 1
        let ruffleRows = 6
        for k in 1...ruffleRows {
            let t = Float(k) / Float(ruffleRows)
            let w = Row(y: cinchY + casing + ruffle * t, a: neckA + 0.05 * pow(t, 1.15), b: neckB + 0.045 * pow(t, 1.15),
                        z: neckZ, round: 1)
            let l = Row(y: cinchY - 0.02 + casing * 0.6 + ruffle * 0.8 * t, a: topRow.a * 0.9 + 0.035 * t,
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
        // Heavy cotton barely moves over the body; the casing is held by the
        // cord; only the frill swings, and that stiffly.
        freedom = rows.indices.map { i in
            if i > casingTopRow { return 0.3 + 0.45 * Float(i - casingTopRow) / Float(rows.count - 1 - casingTopRow) }
            if i > cinchRow { return 0.15 }
            return 0.04 * smoothstep(bottom, cinchY, rows[i].y)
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
        let rows = meshRows
        // Which column is nearest a point on the body's front or back.
        func column(x: Float, front: Bool) -> Int {
            (0...seg).filter { (boxy[$0].y > 0) == front }
                .min { abs(boxy[$0].x * body.a - x) < abs(boxy[$1].x * body.a - x) } ?? 0
        }
        // Folded in half across and once down: one pressed crease down the
        // front and back, a little off-centre as real folding is.
        let vertical = [column(x: body.a * 0.12, front: true), column(x: -body.a * 0.09, front: false)]
        let seams = [0, seg / 2, seg]
        let rowGap = (bodyTopY - bodyStartY) / 30
        for r in 0..<rows {
            let y = wrapped[min(r, wrapped.count - 1)].y
            for c in 0...seg {
                let theta = Float(c % seg) / Float(seg) * 2 * .pi
                // Gathers: fewer, broader pleats than silk would make, uneven
                // in spacing and depth so they read as cloth, not fluting.
                let n: Float = 12
                let drift = 0.6 * sin(y * 2.3 + 0.4) + 0.35 * sin(theta * 2 + y * 4)
                let depth = 0.6 + 0.4 * sin(theta * 3 + 1.3) * sin(theta * 1.7 + 0.7)
                let g = (0.7 * sin(n * theta + drift) + 0.3 * sin(n * 1.71 * theta + 2.1 - drift)) * depth
                gather.append(g)
                // Body: a couple of broad, slow undulations; the cotton holds its shape.
                drapeWave.append(sin(3 * theta + 0.8 + y * 0.9) * 0.6 + sin(5 * theta - 0.4 + y * 1.4) * 0.4)
                // Pressed creases: one across, and the vertical fold lines, both
                // fading out toward the base and the shoulder. Side seams show
                // as a narrow ridge all the way up.
                var k: Float = 0
                let onBody = smoothstep(bodyStartY, bodyStartY + 0.06, y) * (1 - smoothstep(bodyTopY - 0.05, bodyTopY, y))
                // Pressed folds come and go along their length; a quilting
                // line wouldn't, so they never read as one.
                let across = max(0, 1 - abs(y - creaseY) / (rowGap * 1.3))
                let fadeAcross = smoothstep(-0.2, 1, sin(theta * 2 + 1.2) * 0.6 + sin(theta * 5 + 0.3) * 0.4)
                k = max(k, across * across * onBody * fadeAcross)
                for (n, v) in vertical.enumerated() {
                    let dc = Float(abs(c - v))
                    let fadeDown = smoothstep(-0.3, 1, sin(y * 11 + Float(n) * 2.1) * 0.7 + 0.3)
                    if dc < 2.5 { k = max(k, pow(1 - dc / 2.5, 2) * onBody * 0.75 * fadeDown) }
                }
                var seam: Float = 0
                for v in seams where abs(c - v) <= 1 {
                    seam = c == v ? 1 : 0.35
                }
                crease.append(k * 0.0042 + seam * 0.0035 * smoothstep(bottom, bottom + 0.06, y)
                              * (1 - smoothstep(cinchY - 0.03, cinchY, y)))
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
            let v = r < arc.count ? arc[r] : arc[arc.count - 1] + 0.008 * Float(r - arc.count + 1)
            for c in 0...seg { uv.append([Float(c) / Float(seg) * bodyPerimeter, v]) }
        }
        texcoords = SCNGeometrySource(
            data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count,
            usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4,
            dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride)
        pos = [SIMD3<Float>](repeating: .zero, count: rows * cols)
        nrm = pos
    }

    /// The drawstring: a thick round cotton cord, three plies twisted
    /// together, a shade deeper than the cloth. Each end leaves the casing
    /// through a small hand-stitched eyelet and finishes in a tight overhand
    /// knot with a short, cleanly cut tail.
    private func buildCords() {
        // About 6 mm across on a 30 cm bag.
        let radius = 0.0098 * cordLength / 0.26
        cordRadius = radius
        let half = cordLength / 2
        // Twist: one full turn of the plies every ~2.6 cord diameters.
        let pitch = radius * 5.2
        let upperGeometry = Self.cordGeometry(Self.straight(half), radius: radius, pitch: pitch, phase: 0,
                                              ends: (true, true), material: cordMaterial)
        let lowerGeometry = Self.cordGeometry(Self.straight(half), radius: radius, pitch: pitch,
                                              phase: half, ends: (true, false), material: cordMaterial)
        for side: Float in [-1, 1] {
            let pivot = SCNNode()
            pivot.addChildNode(SCNNode(geometry: upperGeometry))
            let knee = SCNNode()
            knee.simdPosition = [0, -half, 0]
            pivot.addChildNode(knee)
            knee.addChildNode(SCNNode(geometry: lowerGeometry))
            let knot = SCNNode(geometry: knotGeometry(radius: radius, pitch: pitch, mirrored: side > 0))
            knot.simdPosition = [0, -half, 0]
            knee.addChildNode(knot)
            cordGroup.addChildNode(pivot)
            cords.append((pivot, knee, side))

            let eyelet = eyeletNode(radius: radius)
            cordGroup.addChildNode(eyelet)
            eyelets.append(eyelet)
        }
        node.addChildNode(cordGroup)
    }

    /// A straight run of cord hanging down from the origin.
    private static func straight(_ length: Float) -> [SIMD3<Float>] {
        let n = max(2, Int(length / 0.004))
        return (0...n).map { [0, -length * Float($0) / Float(n), 0] }
    }

    /// The overhand knot (a pulled-tight trefoil) and the short tail below it.
    private func knotGeometry(radius: Float, pitch: Float, mirrored: Bool) -> SCNGeometry {
        // Trefoil, pulled tight: the strands crowd into one firm lump about
        // three cord widths across, the wraps showing only as grooves.
        let k = radius * 0.6
        let flip: Float = mirrored ? -1 : 1
        let centre = SIMD3<Float>(0, -radius * 1.7, 0)
        // Seen at an angle, as a knot hangs, not face-on like a pretzel.
        let tilt = simd_quatf(angle: 0.95, axis: [1, 0, 0]) * simd_quatf(angle: 0.45 * flip, axis: [0, 1, 0])
        let loop: [SIMD3<Float>] = (0...180).map { i in
            let t = Float(i) / 180 * 2 * .pi
            let x = sin(t) + 2 * sin(2 * t), y = cos(t) - 2 * cos(2 * t), z = -sin(3 * t)
            return centre + tilt.act(SIMD3(x * flip * k, y * k * 0.9, z * k * 1.3))
        }
        // The tail: out of the bottom of the knot, about 1.2 cm, cut square.
        let tailStart = centre + SIMD3<Float>(0, -radius * 0.9, 0)
        let tailLength = radius * 3.6
        let tail: [SIMD3<Float>] = (0...12).map { i in
            let t = Float(i) / 12
            return tailStart + SIMD3(0.12 * radius * sin(t * 2), -tailLength * t, 0)
        }
        let a = Self.tubeMesh(loop, radius: radius * 0.97, pitch: pitch, phase: 0.7, closed: true, ends: (false, false), flare: false)
        let b = Self.tubeMesh(tail, radius: radius, pitch: pitch, phase: 2.1, closed: false, ends: (true, true), flare: true)
        return Self.geometry(merging: [a, b], material: cordMaterial)
    }

    /// A small hand-stitched eyelet: a ring of tight radial buttonhole
    /// stitches round a dark opening, lying in the local XY plane (+Z out).
    private func eyeletNode(radius: Float) -> SCNNode {
        var v: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], idx: [UInt32] = []
        let inner = radius * 1.15, outer = radius * 1.95
        let count = 30
        for i in 0..<count {
            let a = Float(i) / Float(count) * 2 * .pi
            let dir = SIMD2(cos(a), sin(a)), side = SIMD2(-sin(a), cos(a)) * 0.0011
            let base = UInt32(v.count)
            // Slightly domed: stitches stand up off the cloth at the inner edge.
            for (r, z) in [(inner, Float(0.0016)), (outer, Float(0.0004))] {
                let p = dir * r
                v += [[p.x - side.x, p.y - side.y, z], [p.x + side.x, p.y + side.y, z]]
                n += [[dir.x * 0.3, dir.y * 0.3, 1], [dir.x * 0.3, dir.y * 0.3, 1]]
            }
            idx += [base, base + 2, base + 1, base + 1, base + 2, base + 3]
        }
        let thread = Self.geometry(v: v, n: n, uv: nil, idx: idx, material: threadMaterial)
        // The opening itself, in shadow.
        var hv: [SIMD3<Float>] = [[0, 0, 0.0002]], hn: [SIMD3<Float>] = [[0, 0, 1]], hidx: [UInt32] = []
        for i in 0...count {
            let a = Float(i) / Float(count) * 2 * .pi
            hv.append([cos(a) * inner * 1.04, sin(a) * inner * 1.04, 0.0002])
            hn.append([0, 0, 1])
            if i > 0 { hidx += [0, UInt32(i), UInt32(i + 1)] }
        }
        let hole = Self.geometry(v: hv, n: hn, uv: nil, idx: hidx, material: holeMaterial)
        let eyelet = SCNNode()
        eyelet.addChildNode(SCNNode(geometry: hole))
        eyelet.addChildNode(SCNNode(geometry: thread))
        return eyelet
    }

    private static func cordGeometry(_ path: [SIMD3<Float>], radius: Float, pitch: Float, phase: Float,
                                     ends: (Bool, Bool), material: SCNMaterial) -> SCNGeometry {
        geometry(merging: [tubeMesh(path, radius: radius, pitch: pitch, phase: phase, closed: false, ends: ends, flare: false)],
                 material: material)
    }

    private struct Mesh { var v: [SIMD3<Float>] = []; var n: [SIMD3<Float>] = []; var uv: [SIMD2<Float>] = []; var idx: [UInt32] = [] }

    /// A tube of twisted three-ply cord along `path`: each ply a rounded
    /// ridge spiralling round, grooves between them. `ends` round off the
    /// start/end (so jointed pieces meet without a seam); `flare` gives the
    /// end a slightly spread, cut-square finish instead.
    private static func tubeMesh(_ path: [SIMD3<Float>], radius: Float, pitch: Float, phase: Float, closed: Bool,
                                 ends: (Bool, Bool), flare: Bool) -> Mesh {
        let radial = 20
        var rings = path
        if closed { rings.append(path[1]) }
        // Arc length.
        var s: [Float] = [0]
        for i in 1..<rings.count { s.append(s[i - 1] + simd_distance(rings[i], rings[i - 1])) }
        // Parallel-transported frames.
        func tangent(_ i: Int) -> SIMD3<Float> {
            let a = rings[max(0, i - 1)], b = rings[min(rings.count - 1, i + 1)]
            let d = b - a
            return simd_length(d) > 1e-7 ? simd_normalize(d) : [0, -1, 0]
        }
        var t0 = tangent(0)
        var normal = simd_normalize(simd_cross(t0, abs(t0.z) < 0.9 ? [0, 0, 1] : [1, 0, 0]))
        var m = Mesh()
        let total = s.last ?? 1
        // Rounded ends: extra rings closing in over one radius.
        let capRings = 5
        func ring(_ p: SIMD3<Float>, _ t: SIMD3<Float>, _ nrm: SIMD3<Float>, _ arc: Float, _ scale: Float) {
            let b = simd_cross(t, nrm)
            for j in 0...radial {
                let phi = Float(j) / Float(radial) * 2 * .pi
                let twist = phi * 3 - (arc + phase) / pitch * 2 * .pi
                // Three plies: rounded crowns, tighter grooves.
                let ply = 0.86 + 0.14 * pow(0.5 + 0.5 * cos(twist), 0.6)
                let r = radius * ply * scale
                m.v.append(p + (nrm * cos(phi) + b * sin(phi)) * r)
                m.uv.append([Float(j) / Float(radial) * 2, (arc + phase) / (radius * 2 * .pi)])
            }
        }
        var ringCount = 0
        if ends.0 && !closed {
            for k in 0..<capRings {
                let f = Float(k) / Float(capRings)          // 0 … <1
                let theta = (1 - f) * .pi / 2
                ring(rings[0] - t0 * radius * sin(theta) * 0.9, t0, normal, -radius * sin(theta), max(0.05, cos(theta)))
                ringCount += 1
            }
        }
        for i in 0..<rings.count {
            let t = tangent(i)
            // Transport the normal onto the new tangent.
            normal = simd_normalize(normal - t * simd_dot(normal, t))
            t0 = t
            var scale: Float = 1
            if flare && !closed { scale = 1 + 0.12 * smoothstep(0.8, 1, s[i] / total) }
            ring(rings[i], t, normal, s[i], scale)
            ringCount += 1
        }
        if ends.1 && !closed {
            for k in 1...capRings {
                let f = Float(k) / Float(capRings)
                let theta = f * .pi / 2
                ring(rings[rings.count - 1] + t0 * radius * sin(theta) * 0.9, t0, normal, total + radius * sin(theta),
                     max(0.05, cos(theta)) * (flare ? 1.12 : 1))
                ringCount += 1
            }
        }
        let cols = radial + 1
        for r in 0..<(ringCount - 1) {
            for c in 0..<radial {
                let a = UInt32(r * cols + c), b = a + 1, up = a + UInt32(cols), upB = up + 1
                m.idx += [a, b, up, b, upB, up]
            }
        }
        // Normals from the grid (smooth across the ply ridges).
        m.n = [SIMD3<Float>](repeating: [0, 0, 1], count: m.v.count)
        for r in 0..<ringCount {
            for c in 0...radial {
                let cl = c == 0 ? radial - 1 : c - 1, cr = c == radial ? 1 : c + 1
                let around = m.v[r * cols + cr] - m.v[r * cols + cl]
                let along = m.v[min(ringCount - 1, r + 1) * cols + c] - m.v[max(0, r - 1) * cols + c]
                let nn = simd_cross(around, along)
                m.n[r * cols + c] = simd_length(nn) > 1e-12 ? simd_normalize(nn) : [0, 0, 1]
            }
        }
        // Closed loops: average the seam.
        if closed {
            for c in 0...radial {
                let a = c, b = (ringCount - 1) * cols + c
                let avg = simd_normalize(m.n[a] + m.n[b])
                m.n[a] = avg; m.n[b] = avg
            }
        }
        return m
    }

    private static func geometry(merging meshes: [Mesh], material: SCNMaterial) -> SCNGeometry {
        var all = Mesh()
        for mesh in meshes {
            let base = UInt32(all.v.count)
            all.v += mesh.v; all.n += mesh.n; all.uv += mesh.uv
            all.idx += mesh.idx.map { $0 + base }
        }
        return geometry(v: all.v, n: all.n, uv: all.uv, idx: all.idx, material: material)
    }

    private static func geometry(v: [SIMD3<Float>], n: [SIMD3<Float>], uv: [SIMD2<Float>]?, idx: [UInt32],
                                 material: SCNMaterial) -> SCNGeometry {
        let stride = MemoryLayout<SIMD3<Float>>.stride
        var sources = [
            SCNGeometrySource(data: v.withUnsafeBytes { Data($0) }, semantic: .vertex, vectorCount: v.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: stride),
            SCNGeometrySource(data: n.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: n.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: stride),
        ]
        if let uv {
            sources.append(SCNGeometrySource(data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord,
                                             vectorCount: uv.count, usesFloatComponents: true, componentsPerVector: 2,
                                             bytesPerComponent: 4, dataOffset: 0,
                                             dataStride: MemoryLayout<SIMD2<Float>>.stride))
        }
        let g = SCNGeometry(sources: sources, elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        g.materials = [material]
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
        let slide = smoothstep(0.08, 0.72, u)
        // Once off the bag it settles into a loose heap, rests a moment, then drops away.
        let heap = smoothstep(0.42, 0.74, u)
        let drop = smoothstep(0.84, 1, u)
        let rows = wrapped.count
        // It slips down off the bag: the mouth slides past the bottom while
        // the base, hanging below, only sinks a little, so the cotton
        // slumps into soft folds in between.
        let top = wrapped[rows - 1].y
        let span = top - bottom
        let shift = slide * (span + 0.1)
        let sackBottom = bottom - 0.26 * (1 - exp(-shift / 0.26))
        let mouth = top - shift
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
            // A hop nudges the frill open and the slack cotton down; heavy
            // cloth, so only a little.
            if r > cinchRow {
                let flare = billow * 0.032 * freedom[r]
                row.a += flare
                row.b += flare
            }
            row.y -= billow * 0.014 * free

            // Spare cotton round this ring gathers into folds: a sine of depth
            // A over perimeter P adds about (πAN/P)² of length. Folds stand
            // out from the bag rather than into it.
            let p = Self.perimeter(row.a, row.b, round: row.round)
            let excess = max(0, fabricLength[r] / p - 1)
            let cap: Float = r > casingTopRow ? 0.042 : r > cinchRow ? 0.03 : 0.034
            var fold = min(cap, 1.4 * p * sqrt(excess) / (.pi * 12)) * (1 + 0.3 * billow * free)
            fold = max(fold, 0.01 * sin(.pi * slide))
            // Slumping, the cotton is pushed together from above and buckles
            // into a few deep, uneven rolls round the bag, not ripples.
            let buckleDepth = slump * 0.05 * sin(.pi * min(1, max(0, f))) * (r < Self.baseRows ? 0 : 1)
            // Broad soft undulations down the body.
            let soft = Float(0.012) * smoothstep(bottom + 0.04, bottom + 0.3, wrapped[r].y)
                * (1 - smoothstep(cinchY - 0.05, cinchY, wrapped[r].y))
            let pressed = 1 - 0.6 * slide
            let dx = drape * 0.06 * free
            let base = r * cols
            for c in 0...seg {
                let unit = boxy[c] + (circle[c] - boxy[c]) * row.round
                let outward = simd_normalize(SIMD2(unit.x / max(row.a, 1e-4), unit.y / max(row.b, 1e-4)))
                let i = base + c
                let theta = Float(c) / Float(seg) * 2 * .pi
                let g = gather[i]
                // Rolls wander up and down round the bag and come and go, so
                // no two rings line up.
                let wander = 1.8 * sin(theta + 0.5) + 1.1 * sin(2 * theta + 2.6) + 0.5 * sin(3 * theta + 1.1)
                let roll = 0.5 + 0.5 * sin(arc[r] / 0.21 * 2 * .pi + wander)
                let comes = 0.3 + 0.7 * smoothstep(-0.3, 0.8, sin(2 * theta + 0.9 + arc[r] * 4) * sin(theta - 0.3))
                let d = fold * (0.5 + 0.5 * g) + soft * (0.5 + 0.5 * drapeWave[i]) + crease[i] * pressed
                    + buckleDepth * smoothstep(0, 1, roll) * comes + buckleDepth * 0.3 * (0.5 + 0.5 * g)
                let q = SIMD2(unit.x * row.a, unit.y * row.b + row.z) + outward * d
                // The frill's edge isn't cut dead level.
                let lift = r > casingTopRow ? d * 0.3 * freedom[r] : 0
                pos[i] = [q.x + dx, row.y + lift, q.y]
                if r == rows - 1 { topOutward[c] = outward }
            }
        }
        if heap > 0 { settleIntoHeap(heap, floor: sackBottom) }
        // Bottom centre.
        for c in 0...seg { pos[c].x = 0; pos[c].z = wrapped[0].z }
        // Dropping away: falls out of the bottom of the window.
        if drop > 0 {
            let dy = drop * drop * 0.55
            for r in 0..<rows { for c in 0...seg { pos[r * cols + c].y -= dy } }
        }
        // Rolled hem: the frill's edge turns over and comes back down inside,
        // so the top shows the double thickness of good cotton.
        let hem: Float = 0.011
        let edge = (rows - 1) * cols
        for c in 0...seg {
            let top = pos[edge + c]
            let o = SIMD3(topOutward[c].x, 0, topOutward[c].y)
            pos[(rows) * cols + c] = top + SIMD3(0, hem * 0.55, 0) - o * hem * 0.5
            pos[(rows + 1) * cols + c] = top + SIMD3(0, hem * 0.1, 0) - o * hem
            pos[(rows + 2) * cols + c] = top + SIMD3(0, -hem * 2.6, 0) - o * hem * 1.05
        }
        let allRows = meshRows

        // Normals from the grid.
        for r in 0..<allRows {
            for c in 0...seg {
                let cl = c == 0 ? seg - 1 : c - 1, cr = c == seg ? 1 : c + 1
                let along = pos[r * cols + cr] - pos[r * cols + cl]
                let up = pos[min(allRows - 1, r + 1) * cols + c] - pos[max(0, r - 1) * cols + c]
                let n = simd_cross(up, along)
                nrm[r * cols + c] = simd_length(n) > 1e-9 ? simd_normalize(n) : [0, -1, 0]
            }
        }
        for c in 0...seg { nrm[c] = [0, -1, 0] }
        buildStitches(rows: [cinchRow, casingTopRow, rows - 2])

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

    /// Off the bag, the cotton settles under it in a soft, uneven heap: the
    /// walls crumple down over the base in a couple of loose folds that
    /// wander round it, higher on one side than the other, and the mouth
    /// falls in across the top with its gathers. Blends the slumped shape
    /// already in `pos` toward that by `t`.
    private func settleIntoHeap(_ t: Float, floor: Float) {
        let seg = Self.segments
        let rows = wrapped.count
        let base = wrapped[Self.baseRows]
        let a0 = base.a * 0.96, b0 = base.b * 0.96, z0 = base.z
        let wallStart = arc[Self.baseRows], wallLength = max(1e-4, arc[rows - 1] - wallStart)
        let height: Float = 0.2
        for r in 0..<rows {
            let s = r < Self.baseRows ? 0 : (arc[r] - wallStart) / wallLength
            for c in 0...seg {
                let theta = Float(c) / Float(seg) * 2 * .pi
                // Uneven all round: higher where more cloth slumped, lower elsewhere.
                let lobe = 0.72 + 0.2 * sin(2 * theta + 0.7) + 0.12 * sin(3 * theta + 2.1) + 0.06 * sin(5 * theta + 0.4)
                // The loose folds drift up and down round the heap so they never close into rings.
                let phase = 2.6 * sin(theta + 0.3) + 1.4 * sin(2 * theta + 1.9) + 0.6 * sin(4 * theta + 0.8)
                var y: Float, spread: Float
                if r < Self.baseRows {
                    y = floor
                    spread = 0
                } else {
                    let rise = min(1, s * 1.5)
                    // The mouth lies a little lower than the folds it fell over.
                    y = floor + height * lobe * sin(rise * .pi / 2) * (0.85 + 0.15 * sin(s * 9 + phase))
                        - 0.05 * lobe * smoothstep(0.75, 1, s)
                    // Out over the base edge in a soft bulge, two loose folds in
                    // it, and the mouth falling in across the top, nearly
                    // closing over the middle.
                    let bulge = 0.07 * pow(sin(.pi * min(1, s * 1.4)), 0.7)
                    let folds = 0.04 * sin(2 * .pi * 1.6 * s + phase) * sin(.pi * s) * lobe
                    let inward = min(a0, b0) * 0.8 * smoothstep(0.55, 1, s)
                    spread = bulge + folds - inward
                }
                let i = r * cols + c
                let round: Float = 0.35
                let unit = boxy[c] + (circle[c] - boxy[c]) * round
                let ringA = r < Self.baseRows ? wrapped[r].a * 0.96 : max(0.02, a0 + spread)
                let ringB = r < Self.baseRows ? wrapped[r].b * 0.96 : max(0.02, b0 + spread)
                let outward = simd_normalize(SIMD2(unit.x / max(ringA, 1e-4), unit.y / max(ringB, 1e-4)))
                // Gathers: soft over the heap, bunched where the mouth falls in.
                let pleat = (0.008 + 0.022 * smoothstep(0.6, 1, s)) * (0.5 + 0.5 * gather[i]) * (r < Self.baseRows ? 0 : 1)
                let q = SIMD2(unit.x * ringA, unit.y * ringB + z0) + outward * pleat
                let target = SIMD3(q.x, y + pleat * 0.6, q.y)
                pos[i] += (target - pos[i]) * t
                if r == rows - 1 {
                    topOutward[c] += (outward - topOutward[c]) * t
                }
            }
        }
    }

    /// Running stitches along the given rings: short thread dashes lying
    /// just proud of the cloth, following its folds.
    private func buildStitches(rows stitchRows: [Int]) {
        let seg = Self.segments
        let width: Float = 0.0028, proud: Float = 0.0016
        var v: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], idx: [UInt32] = []
        for r in stitchRows where r > 0 && r < wrapped.count {
            for c in stride(from: 0, to: seg, by: 2) {
                let a = r * cols + c, b = a + 1
                let p0 = pos[a] + nrm[a] * proud
                let p1 = pos[a] + (pos[b] - pos[a]) * 0.72 + nrm[b] * proud
                let along = p1 - p0
                guard simd_length(along) > 1e-6 else { continue }
                let side = simd_normalize(simd_cross(nrm[a], along)) * (width / 2)
                let base = UInt32(v.count)
                v += [p0 - side, p0 + side, p1 - side, p1 + side]
                n += [nrm[a], nrm[a], nrm[b], nrm[b]]
                idx += [base, base + 2, base + 1, base + 1, base + 2, base + 3]
            }
        }
        let stride = MemoryLayout<SIMD3<Float>>.stride
        let geometry = SCNGeometry(sources: [
            SCNGeometrySource(data: v.withUnsafeBytes { Data($0) }, semantic: .vertex, vectorCount: v.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: stride),
            SCNGeometrySource(data: n.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: n.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: stride),
        ], elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        geometry.materials = [threadMaterial]
        stitches.geometry = geometry
    }

    /// Cords come out of the front of the cinch and lie over the cloth
    /// below it (riding down with it), their ends swinging free.
    private func poseCords(_ u: Float, _ angles: SIMD2<Float>) {
        let loosen = smoothstep(0, 0.28, u)
        // The cords go with the cloth as it slumps; gone before it heaps.
        let fade = CGFloat(1 - smoothstep(0.36, 0.48, u))
        cordGroup.opacity = fade
        cordGroup.isHidden = fade <= 0
        guard fade > 0 else { return }
        let seg = Self.segments
        let half = cordLength / 2
        let lift = cordRadius * 0.9
        // Eyelets: a little either side of the front centre of the casing.
        let spread = max(2, Int((cordRadius * 2.6 / max(1e-4, bodyPerimeter) * Float(seg)).rounded()))
        for (i, cord) in cords.enumerated() {
            let c = seg / 4 + Int(cord.side) * spread
            func surface(_ r: Int) -> SIMD3<Float> { pos[r * cols + c] + nrm[r * cols + c] * lift }
            let eyeRow = cinchRow + 2
            let n = nrm[eyeRow * cols + c]
            let along = pos[eyeRow * cols + c + 1] - pos[eyeRow * cols + c - 1]
            let x = simd_normalize(along), z = simd_normalize(n), y = simd_normalize(simd_cross(z, x))
            eyelets[i].simdTransform = simd_float4x4(columns: (SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0),
                                                              SIMD4(pos[eyeRow * cols + c] + z * 0.0012, 1)))
            // Out of the eyelet, the slack lying over the cloth, ends swinging
            // free; as the drawstring loosens the ends drop a little lower.
            let anchor = surface(eyeRow) + SIMD3(0, -cordRadius * 0.6 * loosen, 0)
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
            // The upper half is held by the cloth; the free end swings. Both
            // swing across the cloth's surface, never into it.
            func across(_ d: SIMD3<Float>, _ normal: SIMD3<Float>, _ angle: Float) -> SIMD3<Float> {
                let n = simd_normalize(normal)
                var r = simd_quatf(angle: angle, axis: n).act(simd_length(d) > 1e-6 ? simd_normalize(d) : [0, -1, 0])
                let into = simd_dot(r, n)
                if into < 0.05 { r += n * (0.05 - into) }
                return simd_normalize(r)
            }
            let swing = angles[i]
            let upperDir = across(knee - anchor, nrm[eyeRow * cols + c], swing * 0.3 + cord.side * 0.06)
            let lowerDir = across(tip - knee, nrm[kneeRow * cols + c], swing)
            let upper = turn(upperDir)
            cord.pivot.simdPosition = anchor
            cord.pivot.simdOrientation = upper
            cord.knee.simdOrientation = upper.inverse * turn(lowerDir)
        }
    }
}

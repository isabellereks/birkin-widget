import AppKit
import Metal
import SceneKit
import simd

/// The cotton twill dust bag the bag arrives in: a flat pouch of two
/// rectangular panels sewn at the sides and bottom, cut a little wider and
/// taller than whatever bag it holds. The panels lie taut where the bag
/// pushes them out and flat everywhere else; the top channel is drawn shut
/// into a small gathered ruffle, with long soft folds fanning down from it.
/// A classic double drawstring leaves the channel at both top corners and
/// runs down each side to the bottom corners, where it's knotted.
///
/// The cloth is two panel grids, re-posed on the CPU only while something
/// moves (the drawstring loosening, the pouch slipping down off the bag and
/// settling, the loose cloth lagging the bag's swing) and written straight
/// into reused GPU buffers.
@MainActor
final class DustBag {
    let node = SCNNode()
    private let cloth = SCNNode()
    private let cordNode = SCNNode()
    private let stitchNode = SCNNode()
    private let fabric = SCNMaterial()
    private let cordMaterial = SCNMaterial()
    private let threadMaterial = SCNMaterial()
    private var knots: [SCNNode] = []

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
    private var bottom: Float = 0

    // The pouch, in the bag's space at rest.
    /// Half width of the flat panels.
    private var halfWidth: Float = 0.5
    /// Bottom seam and top edge.
    private var seamY: Float = 0
    private var topY: Float = 1
    /// Height of the drawstring channel.
    private var channel: Float = 0.045
    /// Where the sides start drawing in toward the gathered top.
    private var taperY: Float = 0.6
    /// The bag: bottom, top of body, top of handles; centre depth.
    private var bagBottom: Float = 0
    private var bodyTop: Float = 0.5
    private var bagTop: Float = 0.8
    private var midZ: Float = 0
    /// Bag width and depth at the top of the body, where handles rise from.
    private var topA: Float = 0.3
    private var topD: Float = 0.1
    /// How far handles and straps reach out from the middle, above the body.
    private var handleX: Float = 0
    private var handleZ: Float = 0
    /// The same, per height bin.
    private var handleReachA: [Float] = []
    private var handleReachD: [Float] = []
    /// The bag's section for each row this frame, and after the cloth
    /// bridges its dips (cloth can't follow a hollow).
    private var rawA: [Float] = [], rawD: [Float] = [], rawZ: [Float] = []
    private var spanA: [Float] = [], spanD: [Float] = []

    private static let columns = 64
    private var cols: Int { Self.columns + 1 }
    /// Heights of the grid rows, pouch-local (bottom seam to top edge).
    private var rowY: [Float] = []
    private var rows: Int { rowY.count }
    private var channelRow = 0
    /// Fixed fold patterns per column, front and back, so folds keep their place.
    private var foldFront: [Float] = []
    private var foldBack: [Float] = []

    /// Per-row shape this frame (for laying the cords on the cloth).
    private struct RowShape { var y: Float, w: Float, a: Float, d: Float, z: Float, dx: Float }
    private var shapes: [RowShape] = []

    // Scratch buffers, reused every frame.
    private var pos: [SIMD3<Float>] = []
    private var nrm: [SIMD3<Float>] = []
    private var clothMesh: DynamicMesh?
    private var cordPos: [SIMD3<Float>] = []
    private var cordNrm: [SIMD3<Float>] = []
    private var cordMesh: DynamicMesh?
    private var stitchPos: [SIMD3<Float>] = []
    private var stitchNrm: [SIMD3<Float>] = []
    private var stitchMesh: DynamicMesh?

    private var cordRadius: Float = 0.005
    private var cordPath = [SIMD3<Float>](repeating: .zero, count: DustBag.cordSamples)
    private static let cordSamples = 40
    private static let cordSides = 10
    private var last = SIMD3<Float>(-1, 0, 0)
    private var lastCords = SIMD2<Float>(-9, -9)

    init(around bag: SCNNode) {
        setUpMaterials()
        measure(bag, ease: 0.02)
        layout()
        buildMeshes()
        node.addChildNode(cloth)
        node.addChildNode(stitchNode)
        node.addChildNode(cordNode)
        pose(0, drape: 0, billow: 0)
    }

    // MARK: - Materials

    private func setUpMaterials() {
        // Cotton twill: oat, fully matte, a fine clean weave, and a soft
        // nap that catches light only at grazing angles.
        fabric.lightingModel = .physicallyBased
        fabric.diffuse.contents = Self.unbleached()
        // Flecks and slubs at real size: one tile is 12 cm.
        fabric.diffuse.contentsTransform = SCNMatrix4MakeScale(30 / 12, 30 / 12, 1)
        fabric.diffuse.wrapS = .repeat
        fabric.diffuse.wrapT = .repeat
        fabric.diffuse.mipFilter = .linear
        fabric.roughness.contents = NSNumber(value: 0.96)
        fabric.metalness.contents = NSNumber(value: 0)
        if let scan = Textures.fabric("cotton") {
            // Scanned cotton (a 26.4 cm sample; 1 unit = 30 cm), at true scale.
            let tile = SCNMatrix4MakeScale(30 / 26.4, 30 / 26.4, 1)
            fabric.normal.contents = scan.normal
            fabric.normal.intensity = 0.7
            fabric.ambientOcclusion.contents = scan.occlusion
            fabric.multiply.contents = scan.detail
            for p in [fabric.normal, fabric.ambientOcclusion, fabric.multiply] { p.contentsTransform = tile }
        } else {
            fabric.normal.contents = Textures.cotton()
            fabric.normal.intensity = 0.3
            fabric.normal.contentsTransform = SCNMatrix4MakeScale(9, 9, 1)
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

        // Topstitching in thread a shade deeper than the cloth.
        threadMaterial.lightingModel = .physicallyBased
        threadMaterial.diffuse.contents = NSColor(srgbRed: 0.7, green: 0.65, blue: 0.56, alpha: 1)
        threadMaterial.roughness.contents = NSNumber(value: 0.92)
        threadMaterial.metalness.contents = NSNumber(value: 0)
        threadMaterial.isDoubleSided = true

        // Cord: soft white cotton, fully matte, with the fine fibres of each
        // ply running against its twist. BIRKIN_CORD=brown shows the dark
        // brown cord some houses use, for comparison.
        let brown = ProcessInfo.processInfo.environment["BIRKIN_CORD"] == "brown"
        cordMaterial.lightingModel = .physicallyBased
        cordMaterial.diffuse.contents = brown
            ? NSColor(srgbRed: 0.2, green: 0.14, blue: 0.11, alpha: 1)
            : NSColor(srgbRed: 0.7, green: 0.7, blue: 0.68, alpha: 1)
        cordMaterial.roughness.contents = NSNumber(value: 0.9)
        cordMaterial.metalness.contents = NSNumber(value: 0)
        cordMaterial.normal.contents = Self.fibres()
        cordMaterial.normal.intensity = 0.8
        cordMaterial.normal.wrapS = .repeat
        cordMaterial.normal.wrapT = .repeat
        cordMaterial.normal.mipFilter = .linear
        // No edge brightening: a slim cord is nearly all edge and would glow.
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
        // How far handles and straps reach out above the body, so the cloth
        // drapes over them instead of through them.
        let topLevel = minY + profileStep * Float(top)
        var reachX: Float = 0, reachZ: Float = 0
        handleReachA = [Float](repeating: 0, count: bins)
        handleReachD = handleReachA
        for p in solid + thinParts where p.y > topLevel {
            reachX = max(reachX, abs(p.x))
            reachZ = max(reachZ, abs(p.z - middle))
            let i = bin(p.y)
            handleReachA[i] = max(handleReachA[i], abs(p.x))
            handleReachD[i] = max(handleReachD[i], abs(p.z - middle))
        }
        handleX = reachX
        handleZ = reachZ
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


    // MARK: - Cut

    /// Sizes the pouch from the measured bag and lays out the grid.
    private func layout() {
        let bins = hugA.count
        bagBottom = profileY0
        bodyTop = profileY0 + profileStep * Float(bodyTopBin)
        bagTop = profileY0 + profileStep * Float(bins - 1)
        let widest = hugA[0...bodyTopBin].max() ?? 0.4
        let mid = hug((bagBottom + bodyTop) / 2)
        midZ = (mid.front + mid.back) / 2
        let top = hug(bodyTop - 0.01)
        topA = top.a
        topD = (top.front - top.back) / 2
        let h = bodyTop - bagBottom
        // A little wider than the bag, and taller: room for the handles,
        // and the channel drawn shut above them. Long straps that would make
        // it absurdly tall come out of the gathered top instead.
        // Laid flat, each panel spans the bag's front and half of each side,
        // so the seams sit at the sides and the cloth slopes round them.
        // Cut generously, as real ones are (about 45 cm for a 30 cm bag), and
        // at least as tall as it is wide.
        let depth = (mid.front - mid.back) / 2
        seamY = bagBottom - 0.035
        let room = min(bagTop + 0.1, bodyTop + max(0.24, 0.66 * h)) - seamY
        // Straight sides from the gathered top (a little over half the width)
        // to the bottom corners, wide enough that the bag inside never pushes
        // them out: the narrowest such pouch, plus room for the bag's depth.
        halfWidth = (widest + ease) * 1.15 + depth * 0.5
        for _ in 0..<3 {
            let height = max(room, halfWidth * 2 * 0.95)
            var need = halfWidth
            for i in 0...bodyTopBin {
                let y = profileY0 + profileStep * Float(i)
                let t = (y - seamY) / height
                need = max(need, (hugA[i] + ease + 0.03 + depth * 0.5) / (1 - 0.53 * t))
            }
            halfWidth = need
        }
        topY = seamY + max(room, halfWidth * 2 * 0.95)
        channel = 0.045
        // The sides run from the gathered top all the way down to the bottom
        // corners: a tall trapezoid, pushed out wherever the bag is wider.
        taperY = seamY
        cordRadius = 0.0056

        // Rows: even up the panels, then closer through the channel's gathers.
        let panelRows = 46, channelRows = 8
        rowY = (0...panelRows).map { seamY + (topY - channel - seamY) * Float($0) / Float(panelRows) }
        channelRow = rowY.count - 1
        rowY += (1...channelRows).map { topY - channel + channel * Float($0) / Float(channelRows) }

        // Folds fanning down from the gathers: about six, unevenly spaced and
        // of uneven depth, different on the back.
        func folds(_ seed: Float) -> [Float] {
            (0...Self.columns).map { (c: Int) -> Float in
                let t = Float(c) / Float(Self.columns)
                let tau: Float = 2 * .pi
                let wander: Float = 0.9 * sin(tau * 2 * t + seed)
                let phase: Float = tau * 6 * t + wander + seed
                let swell: Float = 0.5 + 0.5 * sin(tau * 1.3 * t + seed * 1.7)
                let depth: Float = 0.45 + 0.55 * swell * swell
                let ridge: Float = pow(0.5 + 0.5 * sin(phase), 1.6)
                let edges: Float = smoothstep(0, 0.14, t) * (1 - smoothstep(0.86, 1, t))
                return ridge * depth * edges
            }
        }
        foldFront = folds(0.4)
        foldBack = folds(2.3)
        shapes = [RowShape](repeating: RowShape(y: 0, w: 0, a: 0, d: 0, z: 0, dx: 0), count: rowY.count)
        rawA = [Float](repeating: 0, count: rowY.count)
        rawD = rawA; rawZ = rawA; spanA = rawA; spanD = rawA
    }

    /// The bag's cross-section at a height (bag space): half width and half
    /// depth the cloth has to clear, and its centre depth. Zero where there's
    /// no bag. Handles narrow toward their top.
    private func bagSection(_ y: Float) -> (a: Float, d: Float, z: Float) {
        if y < bagBottom - 0.045 || y > bagTop + 0.04 { return (0, 0, midZ) }
        if y <= bodyTop {
            let h = hug(max(y, bagBottom))
            var d = (h.front - h.back) / 2
            if y < bagBottom { d *= pow(smoothstep(bagBottom - 0.045, bagBottom + 0.01, y), 0.7) }
            return (h.a, d, (h.front + h.back) / 2)
        }
        // Over the handles: held out to their reach, closing in only above them.
        let s = smoothstep(bodyTop, bagTop, y)
        let over = smoothstep(bagTop - 0.02, bagTop + 0.04, y)
        let top = hug(bodyTop - 0.01)
        let a = (topA + (max(handleX + ease, topA * 0.4) - topA) * s) * (1 - 0.7 * over)
        // The cloth leans back as it rises over the handles (standing
        // straight up it reads as a dark box), but always clears what's
        // actually there at that height.
        let reach = min(max(handleZ + ease, 0.02), topD) * 0.62
        let f = min(Float(handleReachD.count - 1), max(0, (y - profileY0) / profileStep))
        let i = min(handleReachD.count - 2, Int(f)), t = f - Float(i)
        let near: (Int) -> Float = { j in
            (max(0, j - 1)...min(self.handleReachD.count - 1, j + 1)).map { self.handleReachD[$0] }.max() ?? 0
        }
        let here = near(i) + (near(i + 1) - near(i)) * t
        let clear = here > 0 ? here + ease * 0.7 : 0
        let d = max(topD + (reach - topD) * s, clear) * (1 - over)
        return (a, d, (top.front + top.back) / 2)
    }

    /// How far a panel stands off the seam plane at `x`: a straight, taut run
    /// from the side seam up to where the bag holds it out, flat over the bag.
    private static func panelOffset(_ x: Float, w: Float, a: Float, d: Float) -> Float {
        let fromSeam = max(0, w - abs(x))
        let run = max(0.02, w - a)
        // Rounded where it meets the bag, scaled to the depth so the two
        // panels can never pass through each other where the cloth is flat.
        return max(0, softMin(d, d * fromSeam / run, min(0.05, d * 0.6 + 1e-5)))
    }

    private static func softMin(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    // MARK: - Meshes

    private func buildMeshes() {
        let seg = Self.columns
        let panel = rows * cols
        pos = [SIMD3<Float>](repeating: .zero, count: panel * 2)
        nrm = pos
        var idx: [UInt32] = []
        idx.reserveCapacity((rows - 1) * seg * 12)
        for r in 0..<(rows - 1) {
            for c in 0..<seg {
                let a = UInt32(r * cols + c), b = a + 1, up = a + UInt32(cols), upB = up + 1
                idx += [a, b, up, b, upB, up]                       // front faces +z
                let o = UInt32(panel)
                idx += [a + o, up + o, b + o, b + o, up + o, upB + o] // back faces -z
            }
        }
        var uv: [SIMD2<Float>] = []
        for _ in 0..<2 {
            for r in 0..<rows {
                for c in 0...seg { uv.append([Float(c) / Float(seg) * halfWidth * 2, rowY[r]]) }
            }
        }
        let bounds = (SCNVector3(-halfWidth * 1.8 - 0.3, seamY - 1.4, midZ - 1),
                      SCNVector3(halfWidth * 1.8 + 0.3, topY + 0.3, midZ + 1))
        clothMesh = DynamicMesh(count: pos.count, indices: idx, uv: uv, material: fabric, bounds: bounds)

        // Topstitching along the bottom of the channel, front and back:
        // a dash every other column.
        let dashes = seg / 2 * 2
        stitchPos = [SIMD3<Float>](repeating: .zero, count: dashes * 4)
        stitchNrm = stitchPos
        var sidx: [UInt32] = []
        for d in 0..<dashes {
            let b = UInt32(d * 4)
            sidx += [b, b + 2, b + 1, b + 1, b + 2, b + 3]
        }
        stitchMesh = DynamicMesh(count: stitchPos.count, indices: sidx, uv: nil, material: threadMaterial, bounds: bounds)

        // Cords: two tubes, top corner to bottom corner.
        let n = Self.cordSamples, m = Self.cordSides
        cordPos = [SIMD3<Float>](repeating: .zero, count: 2 * n * (m + 1))
        cordNrm = cordPos
        var cidx: [UInt32] = []
        var cuv: [SIMD2<Float>] = []
        let estimate = (topY - seamY) * 1.1
        for side in 0..<2 {
            let o = side * n * (m + 1)
            for k in 0..<n {
                for j in 0...m {
                    cuv.append([Float(j) / Float(m) * 2, Float(k) / Float(n - 1) * estimate / (cordRadius * 2 * .pi)])
                    if k < n - 1 && j < m {
                        let a = UInt32(o + k * (m + 1) + j), b = a + 1, up = a + UInt32(m + 1), upB = up + 1
                        cidx += [a, up, b, b, up, upB]
                    }
                }
            }
        }
        cordMesh = DynamicMesh(count: cordPos.count, indices: cidx, uv: cuv, material: cordMaterial, bounds: bounds)

        // The knots at the bottom corners.
        let pitch = cordRadius * 5.2
        for side: Float in [-1, 1] {
            let knot = SCNNode(geometry: knotGeometry(radius: cordRadius, pitch: pitch, mirrored: side > 0))
            cordNode.addChildNode(knot)
            knots.append(knot)
        }
    }

    // MARK: - Posing

    /// - u: 0 wrapped … 1 off. The drawstring loosens and the mouth opens,
    ///   the pouch slips down off the bag, settles into a soft heap, and
    ///   drops away.
    /// - drape: sideways lag of the loose cloth; billow: its bounce.
    /// - cordAngles: the cords' swing, relative to the bag.
    func pose(_ u: Float, drape: Float, billow: Float, cordAngles: SIMD2<Float> = .zero) {
        let state = SIMD3(u, drape, billow)
        let moved = simd_distance(state, last) > 1e-4
        if moved {
            last = state
            shape(u, drape: drape, billow: billow)
        }
        if moved || simd_distance(cordAngles, lastCords) > 1e-4 {
            lastCords = cordAngles
            layCords(u, cordAngles)
        }
    }

    private func shape(_ u: Float, drape: Float, billow: Float) {
        let loosen = smoothstep(0, 0.25, u)
        let slide = smoothstep(0.1, 0.7, u)
        let settle = smoothstep(0.45, 0.8, u)
        // Where slipped cloth pools: just under the bag.
        let floorY = bagBottom - 0.05
        let drop = smoothstep(0.84, 1, u)
        let height = topY - seamY
        let shift = slide * (height + 0.08)
        // Drawn shut, the channel gathers to about half the width; loosened,
        // the mouth opens nearly full width and gapes front to back.
        let gathered = halfWidth * (0.47 + 0.48 * loosen)
        let pleatDepth = 0.016 * (1 - 0.8 * loosen)
        let foldDepth = 0.028 * (1 - 0.75 * loosen)
        let mouth = 0.012 + 0.06 * loosen
        let seg = Self.columns
        let panel = rows * cols
        let fall = drop * drop * 0.55

        // Where the bag holds the cloth out at each row. Cloth bridges dips
        // and only falls away from a support so steeply: no lumps over
        // hardware, no ridge at the shoulder, a taut slope from the handles
        // up to the gathers.
        for r in 0..<rows {
            let b = bagSection(rowY[r] - shift)
            rawA[r] = b.a; rawD[r] = b.d; rawZ[r] = b.z
        }
        for r in 0..<rows {
            var a: Float = 0, d: Float = 0
            for j in 0..<rows {
                // Falls away from each support in a smooth curve, not a cone,
                // so there's no crease where it leaves the bag.
                let gap = rowY[r] - rowY[j]
                a = max(a, rawA[j] - gap * gap * 1.4)
                d = max(d, rawD[j] - gap * gap * 2.2)
            }
            // The bottom seam closes flat, with a soft sag above it.
            spanA[r] = a
            spanD[r] = d * pow(smoothstep(seamY, seamY + 0.05, rowY[r]), 0.6)
        }
        // Above whatever's inside, the cloth runs in one taut slope up to the
        // gathered channel (no flat shelf, no sudden drop).
        if let support = (0..<rows).last(where: { rawD[$0] > 0.01 }) {
            let from = rowY[support], to = topY - channel
            let depth = spanD[support], width = spanA[support]
            for r in (support + 1)..<rows where to > from {
                let t = min(1, (rowY[r] - from) / (to - from))
                spanD[r] = max(spanD[r] * (1 - t), depth * (1 - t))
                spanA[r] = max(spanA[r] * (1 - t), width * (1 - t * 0.6))
            }
        }

        for r in 0..<rows {
            let yl = rowY[r]
            let v = (yl - seamY) / height
            let bag = (a: spanA[r], d: spanD[r], z: rawZ[r])
            let toTop = min(1, max(0, (yl - taperY) / (topY - taperY)))
            // Straight sides, bowing out just a touch with what's inside.
            var w = halfWidth + (gathered - halfWidth) * toTop + halfWidth * 0.03 * sin(.pi * toTop)
            // Slipping off, the cloth doesn't fall away whole: what passes
            // below the bag pools there, bunching into soft rolls, and the
            // pile spreads a little wider and fuller as it grows.
            let below = max(0, floorY - (yl - shift))
            let pile = smoothstep(0, 0.06, below)
            let y = (below > 0 ? floorY - below * (0.2 - 0.06 * settle) : yl - shift) - fall
            w = max(w, bag.a + 0.025) * (1 + 0.14 * pile)
            let inChannel = smoothstep(topY - channel - 0.004, topY - channel * 0.5, yl)
            var d = max(bag.d * (1 - inChannel), 0.004 + inChannel * mouth)
            d += pile * (0.035 + 0.05 * (0.5 + 0.5 * sin(below * 8 + 1.3)))
            let held = smoothstep(0, 0.03, bag.d)
            let z = midZ + (bag.z - midZ) * smoothstep(0, 0.03, rawD[r])
            // Loose cloth (not held out by the bag) swings and bounces.
            let free = (1 - held) * (1 - 0.5 * inChannel)
            let dx = drape * 0.07 * free * (1 - 0.6 * v)
            d += billow * 0.012 * free
            shapes[r] = RowShape(y: y, w: w, a: bag.a, d: d, z: z, dx: dx)
            // Folds fan down from just under the channel and fade lower down.
            let fan = pow(smoothstep(taperY - 0.3, topY - channel, yl), 1.4) * (1 - inChannel)
            for c in 0...seg {
                let t = Float(c) / Float(seg)
                let x = (-1 + 2 * t) * w
                let off = Self.panelOffset(x, w: w, a: bag.a, d: d)
                // Gathers: uneven in spacing and depth, as cloth bunched on a cord is.
                let bunch: Float = 2 * .pi * 17 * t + 1.3 * sin(2 * .pi * 4.3 * t) + 0.7 * sin(2 * .pi * 7.1 * t)
                let swell: Float = 0.6 + 0.4 * sin(2 * .pi * 2.7 * t + 1)
                let pleat = inChannel * pleatDepth * (0.5 + 0.5 * sin(bunch)) * swell
                let ff = fan * foldDepth * foldFront[c]
                let fb = fan * foldDepth * foldBack[c]
                var crumple = SIMD3<Float>.zero
                if pile > 0 {
                    // Rolls that wander round the pile rather than stacking in rings.
                    let wander: Float = 2.4 * sin(2 * .pi * t * 1.3 + 0.5) + 1.2 * sin(2 * .pi * t * 3.1 + 2)
                    let roll: Float = 0.5 + 0.5 * sin(below * 9 + wander)
                    let lump: Float = 0.5 + 0.5 * sin(5 * t + 2 + below * 4)
                    crumple = [0.025 * sin(below * 6 + 3 * t), 0.03 * sin(below * 9 + 4 * t + wander * 0.5),
                               0.05 * roll * (0.4 + 0.6 * lump)]
                    crumple *= pile
                }
                // The top edge isn't dead level: it rides up and down with the gathers.
                let lift = r == rows - 1 ? pleat * 0.7 : 0
                let px = x + dx + crumple.x, py = y + crumple.y + lift
                pos[r * cols + c] = [px, py, z + off + pleat + ff + crumple.z]
                pos[panel + r * cols + c] = [px, py, z - off - pleat * 0.9 - fb - crumple.z * 0.8]
            }
        }

        // Normals per panel, so the side and bottom seams stay crisp.
        for p in 0..<2 {
            let o = p * panel
            let sign: Float = p == 0 ? 1 : -1
            for r in 0..<rows {
                for c in 0...seg {
                    let along = pos[o + r * cols + min(seg, c + 1)] - pos[o + r * cols + max(0, c - 1)]
                    let up = pos[o + min(rows - 1, r + 1) * cols + c] - pos[o + max(0, r - 1) * cols + c]
                    let n = simd_cross(along, up) * sign
                    nrm[o + r * cols + c] = simd_length(n) > 1e-12 ? simd_normalize(n) : [0, 0, sign]
                }
            }
        }
        clothMesh?.show(pos, nrm, on: cloth)

        // Channel topstitching: dashes just proud of the cloth.
        var i = 0
        let half: Float = 0.0011
        for p in 0..<2 {
            let o = p * panel + channelRow * cols
            for c in stride(from: 0, to: seg - 1, by: 2) {
                let a = pos[o + c], b = pos[o + c + 1]
                let n = nrm[o + c]
                let p0 = a + n * 0.0012, p1 = a + (b - a) * 0.7 + n * 0.0012
                let side = SIMD3<Float>(0, half, 0)
                stitchPos[i] = p0 - side; stitchPos[i + 1] = p0 + side
                stitchPos[i + 2] = p1 - side; stitchPos[i + 3] = p1 + side
                for k in 0..<4 { stitchNrm[i + k] = n }
                i += 4
            }
        }
        stitchMesh?.show(stitchPos, stitchNrm, on: stitchNode)
    }

    /// The front panel's surface depth at a point, from this frame's rows.
    private func frontSurface(x: Float, y: Float) -> Float? {
        guard let first = shapes.first, let lastRow = shapes.last, y >= first.y, y <= lastRow.y else { return nil }
        var r = 0
        while r < shapes.count - 2 && shapes[r + 1].y < y { r += 1 }
        let s = shapes[r], n = shapes[r + 1]
        let t = n.y > s.y ? min(1, max(0, (y - s.y) / (n.y - s.y))) : 0
        let w = s.w + (n.w - s.w) * t, a = s.a + (n.a - s.a) * t, d = s.d + (n.d - s.d) * t
        let z = s.z + (n.z - s.z) * t, dx = s.dx + (n.dx - s.dx) * t
        guard abs(x - dx) < w else { return nil }
        return z + Self.panelOffset(x - dx, w: w, a: a, d: d)
    }

    /// Each cord leaves the channel at a top corner and runs down the side
    /// to the bottom corner, lying on the cloth where the side draws in,
    /// slack and bowing out a little, with its knot just past the corner.
    private func layCords(_ u: Float, _ angles: SIMD2<Float>) {
        let loosen = smoothstep(0, 0.25, u)
        let n = Self.cordSamples, m = Self.cordSides
        let r = cordRadius
        let topRow = channelRow + (rows - 1 - channelRow) / 2
        let seg = Self.columns
        for (side, s) in [Float(-1), 1].enumerated() {
            let column = s < 0 ? 0 : seg
            let start = pos[topRow * cols + column] + SIMD3(s * r * 0.8, 0, r * 0.9)
            let end = pos[column] + SIMD3(s * r * 1.4, -r * 0.4, r * 1.1)
            let swing = angles[side]
            for k in 0..<n {
                let v = Float(k) / Float(n - 1)
                // Down the side seam, pulled a little straighter than the
                // seam itself (it's a cord under light tension).
                let rowF = Float(topRow) * (1 - v)
                let r0 = min(topRow, Int(rowF)), r1 = min(topRow, r0 + 1), f = rowF - Float(r0)
                let seam = pos[r0 * cols + column] + (pos[r1 * cols + column] - pos[r0 * cols + column]) * f
                let straight = start + (end - start) * v
                // Where the cloth has pooled, the cord lies over the pile
                // rather than tracing every crumple of the seam.
                let pooled = smoothstep(0, 0.04, bagBottom - 0.05 - seam.y + 0.02)
                var p = seam + (straight - seam) * (0.4 + 0.6 * pooled)
                // Always just outside the edge, never inside the cloth.
                let outside = seam.x + s * r * 1.4
                if s * p.x < s * outside { p.x = outside }
                p.z = max(p.z, seam.z + r * 0.7)
                let bow = sin(.pi * v)
                p.x += s * (0.004 + 0.02 * loosen) * bow + swing * 0.03 * bow
                if let surface = frontSurface(x: p.x, y: p.y) { p.z = max(p.z, surface + r * 1.05) }
                cordPath[k] = p
            }
            // A tube along the path, with parallel-transported frames.
            let o = side * n * (m + 1)
            var normal = SIMD3<Float>(0, 0, 1)
            for k in 0..<n {
                let a = cordPath[max(0, k - 1)], b = cordPath[min(n - 1, k + 1)]
                let t = simd_length(b - a) > 1e-7 ? simd_normalize(b - a) : SIMD3<Float>(0, -1, 0)
                normal = normal - t * simd_dot(normal, t)
                normal = simd_length(normal) > 1e-6 ? simd_normalize(normal) : simd_normalize(simd_cross(t, [1, 0, 0]))
                let binormal = simd_cross(t, normal)
                for j in 0...m {
                    let phi = Float(j) / Float(m) * 2 * .pi
                    let dir = normal * cos(phi) + binormal * sin(phi)
                    cordPos[o + k * (m + 1) + j] = cordPath[k] + dir * r
                    cordNrm[o + k * (m + 1) + j] = dir
                }
            }
            knots[side].simdPosition = cordPath[n - 1]
        }
        cordMesh?.show(cordPos, cordNrm, on: cordNode)
    }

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

}

/// A mesh whose vertices change every frame: positions and normals are
/// written straight into GPU buffers that are made once and reused, in a
/// ring of three so the GPU is never reading the set being written.
/// Indices and texture coordinates never change.
@MainActor
private final class DynamicMesh {
    private static let device = MTLCreateSystemDefaultDevice()
    private let count: Int
    private let element: SCNGeometryElement
    private let uv: SCNGeometrySource?
    private let material: SCNMaterial
    private let bounds: (min: SCNVector3, max: SCNVector3)
    private var sets: [(geometry: SCNGeometry, pos: MTLBuffer, nrm: MTLBuffer)] = []
    private var next = 0

    init(count: Int, indices: [UInt32], uv: [SIMD2<Float>]?, material: SCNMaterial,
         bounds: (min: SCNVector3, max: SCNVector3)) {
        self.count = count
        self.material = material
        self.bounds = bounds
        element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        self.uv = uv.map { uv in
            SCNGeometrySource(data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count,
                              usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4,
                              dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride)
        }
        guard let device = Self.device else { return }
        let stride = MemoryLayout<SIMD3<Float>>.stride
        for _ in 0..<3 {
            guard let p = device.makeBuffer(length: count * stride, options: .storageModeShared),
                  let n = device.makeBuffer(length: count * stride, options: .storageModeShared) else {
                sets.removeAll()
                return
            }
            let sources = [
                SCNGeometrySource(buffer: p, vertexFormat: .float3, semantic: .vertex, vertexCount: count,
                                  dataOffset: 0, dataStride: stride),
                SCNGeometrySource(buffer: n, vertexFormat: .float3, semantic: .normal, vertexCount: count,
                                  dataOffset: 0, dataStride: stride),
            ] + (self.uv.map { [$0] } ?? [])
            let geometry = SCNGeometry(sources: sources, elements: [element])
            geometry.materials = [material]
            // The GPU buffers aren't readable for bounds; give a box that
            // covers everywhere the cloth goes.
            geometry.boundingBox = bounds
            sets.append((geometry, p, n))
        }
    }

    /// Shows these positions and normals on `node`.
    func show(_ pos: [SIMD3<Float>], _ nrm: [SIMD3<Float>], on node: SCNNode) {
        guard !sets.isEmpty else {
            // No Metal device to share buffers with: plain data geometry.
            let stride = MemoryLayout<SIMD3<Float>>.stride
            let sources = [
                SCNGeometrySource(data: pos.withUnsafeBytes { Data($0) }, semantic: .vertex, vectorCount: count,
                                  usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                                  dataOffset: 0, dataStride: stride),
                SCNGeometrySource(data: nrm.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: count,
                                  usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4,
                                  dataOffset: 0, dataStride: stride),
            ] + (uv.map { [$0] } ?? [])
            let geometry = SCNGeometry(sources: sources, elements: [element])
            geometry.materials = [material]
            node.geometry = geometry
            return
        }
        let set = sets[next]
        next = (next + 1) % sets.count
        pos.withUnsafeBytes { set.pos.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        nrm.withUnsafeBytes { set.nrm.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        node.geometry = set.geometry
    }
}

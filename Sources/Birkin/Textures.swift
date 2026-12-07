import AppKit
import simd

/// Leather grain: scanned (CC0, see LEATHER-CREDITS.md) for the calf and goat
/// leathers, procedural for the exotics and whenever the scans are missing.
/// Everything tiles seamlessly so it can repeat across the bag.
/// Generated on demand and cached. Safe to call from any thread: one lock
/// guards the caches, and `prewarm()` fills them in the background at launch
/// so nothing heavy happens on the main thread when the panel opens.
enum Textures {
    private static let lock = NSRecursiveLock()

    static func prewarm() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) {
            for texture in LeatherTexture.allCases {
                _ = normalMap(for: texture)
                _ = roughnessMap(for: texture)
                _ = occlusionMap(for: texture)
            }
            _ = normalMap(for: .chevre)
            // Then the swatch shading, a texture at a time between frames.
            DispatchQueue.main.async {
                for (i, texture) in LeatherTexture.allCases.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.05) { _ = TexturePreview.layers(texture) }
                }
            }
        }
    }

    private static var normalCache: [LeatherTexture: CGImage] = [:]
    private static var heightCache: [LeatherTexture: [Float]] = [:]
    private static var roughnessCache: [LeatherTexture: CGImage] = [:]
    private static var mottleCache: CGImage?
    private static var occlusionCache: [LeatherTexture: CGImage] = [:]

    // MARK: - Scanned grain

    /// The resource bundle SwiftPM builds (`Birkin_Birkin.bundle`). Found by
    /// hand rather than through `Bundle.module`, whose accessor traps when the
    /// bundle is missing: inside the .app it lives in Contents/Resources, in a
    /// dev build next to the binary. Missing means procedural grain, never a crash.
    private static let resourceBundle: Bundle? = {
        let name = "Birkin_Birkin.bundle"
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle.main.executableURL?.deletingLastPathComponent()]
        for case let dir? in places {
            let url = dir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path), let bundle = Bundle(url: url) { return bundle }
        }
        return nil
    }()

    private static func scanURL(_ name: String) -> URL? {
        resourceBundle?.url(forResource: name, withExtension: "jpg", subdirectory: "Leather")
    }

    /// Whether this leather draws its grain from a scan (shipped and present).
    static func usesScan(_ texture: LeatherTexture) -> Bool {
        guard let scan = texture.scan else { return false }
        return scanAvailable[scan.name] ?? false
    }
    private static let scanAvailable: [String: Bool] = {
        var found: [String: Bool] = [:]
        for texture in LeatherTexture.allCases {
            guard let name = texture.scan?.name else { continue }
            found[name] = ["normal", "rough", "ao"].allSatisfy { scanURL("\(name)-\($0)") != nil }
        }
        return found
    }()

    /// Decoded scan pixels, as RGBX (normals) or one grey channel. Drawn into
    /// a context in the image's own colour space, so nothing is colour-managed:
    /// these are data, not colours.
    private struct Pixels { var bytes: [UInt8]; var width: Int; var height: Int }

    private static func scanPixels(_ file: String, channels: Int) -> Pixels? {
        guard let url = scanURL(file),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let w = image.width, h = image.height
        let wantGrey = channels == 1
        let space = image.colorSpace.flatMap { ($0.numberOfComponents == (wantGrey ? 1 : 3)) ? $0 : nil }
            ?? (wantGrey ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB())
        var bytes = [UInt8](repeating: 255, count: w * h * channels)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * channels, space: space,
                                      bitmapInfo: wantGrey ? CGImageAlphaInfo.none.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? Pixels(bytes: bytes, width: w, height: h) : nil
    }

    private static func scanNormal(_ texture: LeatherTexture) -> CGImage? {
        guard usesScan(texture), let name = texture.scan?.name,
              let px = scanPixels("\(name)-normal", channels: 4) else { return nil }
        return makeImage(px.bytes, width: px.width, height: px.height, space: CGColorSpaceCreateDeviceRGB())
    }

    /// How much a scan's roughness varies around the leather's base (per
    /// standard deviation of the scan's detail).
    static func scanRoughnessSpread(_ texture: LeatherTexture) -> Float {
        texture == .box ? 0.02 : (texture == .swift ? 0.035 : 0.05)
    }

    /// How dark a scan's creases get.
    static func scanOcclusionDepth(_ texture: LeatherTexture) -> Float {
        switch texture {
        case .box: 0.05
        case .swift: 0.1
        case .clemence: 0.14
        default: 0.22
        }
    }

    /// Roughness: the leather's own base, varied by the scan's measured detail
    /// (stored as 128 +- 40 per standard deviation).
    private static func scanRoughness(_ texture: LeatherTexture) -> CGImage? {
        guard usesScan(texture), let name = texture.scan?.name,
              let px = scanPixels("\(name)-rough", channels: 1) else { return nil }
        let base = Float(texture.roughness)
        let sd = scanRoughnessSpread(texture)
        var out = [UInt8](repeating: 255, count: px.width * px.height * 4)
        for i in 0..<(px.width * px.height) {
            let r = min(1, max(0.05, base + (Float(px.bytes[i]) - 128) / 40 * sd))
            let v = UInt8(r * 255)
            out[i * 4] = v; out[i * 4 + 1] = v; out[i * 4 + 2] = v
        }
        return makeImage(out, width: px.width, height: px.height, space: CGColorSpaceCreateDeviceRGB())
    }

    /// Occlusion: the scan's creases (255 = open), darkened per leather.
    private static func scanOcclusion(_ texture: LeatherTexture) -> CGImage? {
        guard usesScan(texture), let name = texture.scan?.name,
              let px = scanPixels("\(name)-ao", channels: 1) else { return nil }
        let depth = scanOcclusionDepth(texture)
        var out = [UInt8](repeating: 255, count: px.width * px.height * 4)
        for i in 0..<(px.width * px.height) {
            let v = UInt8((1 - depth * (1 - Float(px.bytes[i]) / 255)) * 255)
            out[i * 4] = v; out[i * 4 + 1] = v; out[i * 4 + 2] = v
        }
        return makeImage(out, width: px.width, height: px.height, space: CGColorSpaceCreateDeviceRGB())
    }

    // MARK: - Maps

    static func normalMap(for texture: LeatherTexture) -> CGImage {
        lock.lock(); defer { lock.unlock() }
        if let cached = normalCache[texture] { return cached }
        if let scan = scanNormal(texture) {
            normalCache[texture] = scan
            return scan
        }
        // 512px with cell counts doubled: same grain size, twice the detail.
        let size = 512
        let height: [Float]
        let strength: Float
        switch texture {
        case .togo:
            // Irregular, slightly veined pebbles with fine wrinkles between them.
            height = add(add(
                worleyPebbles(size: size, cells: 60, seed: 11, crease: 2.2, dome: 0.45, warp: 0.6),
                valueNoise(size: size, cells: 128, seed: 2), 0.12
            ), valueNoise(size: size, cells: 230, seed: 61), 0.05)
            strength = 5.2
        case .clemence:
            // Like Togo but larger, flatter and slouchier.
            height = add(add(
                worleyPebbles(size: size, cells: 38, seed: 23, crease: 1.4, dome: 0.3, warp: 0.8),
                valueNoise(size: size, cells: 96, seed: 4), 0.1
            ), valueNoise(size: size, cells: 230, seed: 62), 0.05)
            strength = 4
        case .epsom:
            // Fine, very even embossed grain with a faint linear structure.
            height = add(
                worleyPebbles(size: size, cells: 128, seed: 5, crease: 3.2, dome: 0.1, warp: 0.15),
                streaks(size: size, seed: 9), 0.3
            )
            strength = 4.4
        case .chevre:
            // Goatskin: small, crisp, pronounced grain.
            height = worleyPebbles(size: size, cells: 92, seed: 37, crease: 3.0, dome: 0.55, warp: 0.5)
            strength = 5.2
        case .swift:
            // Smooth calf with barely visible pores.
            height = add(valueNoise(size: size, cells: 192, seed: 31), valueNoise(size: size, cells: 48, seed: 8), 0.4)
            strength = 1.2
        case .box:
            height = valueNoise(size: size, cells: 32, seed: 12)
            strength = 0.3
        case .croc:
            // Porosus: smaller, tighter scales, each with a follicle pore.
            height = reptileScales(size: size, seed: 3, rows: 7, pores: true)
            strength = 6.4
        case .alligator:
            // Mississippiensis: larger, irregular polygonal tiles, no pores.
            height = reptileScales(size: size, seed: 11, rows: 5, pores: false)
            strength = 6.8
        case .ostrich:
            height = add(
                worleyPebbles(size: size, cells: 104, seed: 17, crease: 1.6, dome: 0.15, warp: 0.4),
                quills(size: size, seed: 41), 1.3
            )
            strength = 6
        }
        let image = normalImage(from: height, size: size, strength: strength)
        normalCache[texture] = image
        heightCache[texture] = height
        return image
    }

    /// Per-pixel roughness from the grain: the raised tops of the pebbles are
    /// polished by handling and catch the light, the creases stay matte.
    static func roughnessMap(for texture: LeatherTexture) -> CGImage {
        lock.lock(); defer { lock.unlock() }
        if let cached = roughnessCache[texture] { return cached }
        if let scan = scanRoughness(texture) {
            roughnessCache[texture] = scan
            return scan
        }
        _ = normalMap(for: texture)
        let h = heightCache[texture] ?? []
        let lo = h.min() ?? 0, hi = h.max() ?? 1
        let base = Float(texture.roughness)
        let spread: Float = texture == .box ? 0.06 : 0.22
        var px = [UInt8](repeating: 255, count: h.count * 4)
        for i in h.indices {
            let t = (h[i] - lo) / max(1e-5, hi - lo)
            let r = min(1, max(0.05, base + (0.5 - t) * spread))
            let v = UInt8(r * 255)
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v
        }
        let side = Int(Double(h.count).squareRoot())
        let image = makeImage(px, width: side, height: side, space: CGColorSpaceCreateDeviceRGB())
        roughnessCache[texture] = image
        return image
    }

    /// Creases and grooves sit darker in the light than the raised grain.
    static func occlusionMap(for texture: LeatherTexture) -> CGImage {
        lock.lock(); defer { lock.unlock() }
        if let cached = occlusionCache[texture] { return cached }
        if let scan = scanOcclusion(texture) {
            occlusionCache[texture] = scan
            return scan
        }
        _ = normalMap(for: texture)
        let h = heightCache[texture] ?? []
        let lo = h.min() ?? 0, hi = h.max() ?? 1
        let depth: Float = texture == .croc || texture == .alligator ? 0.5 : (texture == .box || texture == .swift ? 0.06 : 0.16)
        var px = [UInt8](repeating: 255, count: h.count * 4)
        for i in h.indices {
            let t = (h[i] - lo) / max(1e-5, hi - lo)
            let v = UInt8(min(1, 1 - depth * pow(1 - t, 2)) * 255)
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v
        }
        let side = Int(Double(h.count).squareRoot())
        let image = makeImage(px, width: side, height: side, space: CGColorSpaceCreateDeviceRGB())
        occlusionCache[texture] = image
        return image
    }

    /// Faint, large-scale variation in the leather's colour, as on real hides.
    static func mottle() -> CGImage {
        lock.lock(); defer { lock.unlock() }
        if let mottleCache { return mottleCache }
        let size = 256
        let a = valueNoise(size: size, cells: 4, seed: 91)
        let b = valueNoise(size: size, cells: 11, seed: 92)
        let c = valueNoise(size: size, cells: 29, seed: 93)
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for i in 0..<(size * size) {
            let n = a[i] * 0.55 + b[i] * 0.3 + c[i] * 0.15
            let v = UInt8(min(255, (0.965 + 0.035 * n) * 255))
            px[i * 4] = v; px[i * 4 + 1] = v; px[i * 4 + 2] = v
        }
        let image = makeImage(px, width: size, height: size, space: CGColorSpaceCreateDeviceRGB())
        mottleCache = image
        return image
    }

    /// Scanned fabric maps (Poly Haven, CC0): `cotton` for the dust bag,
    /// `fleece` for plush. Nil when the resource bundle is missing.
    struct Fabric { let normal: CGImage; let roughness: CGImage; let occlusion: CGImage; let detail: CGImage }

    private static var fabricCache: [String: Fabric] = [:]

    static func fabric(_ name: String) -> Fabric? {
        lock.lock(); defer { lock.unlock() }
        if let cached = fabricCache[name] { return cached }
        func load(_ part: String) -> CGImage? {
            guard let url = resourceBundle?.url(forResource: "\(name)-\(part)", withExtension: "jpg", subdirectory: "Fabric"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let n = load("normal"), let r = load("rough"), let a = load("ao"), let d = load("detail") else { return nil }
        let fabric = Fabric(normal: n, roughness: r, occlusion: a, detail: d)
        fabricCache[name] = fabric
        return fabric
    }

    private static var cottonCache: CGImage?

    /// Plain-weave cotton for the dust bag.
    static func cotton() -> CGImage {
        lock.lock(); defer { lock.unlock() }
        if let cottonCache { return cottonCache }
        let size = 256
        let threads = 64.0
        let noise = valueNoise(size: size, cells: 32, seed: 77)
        var h = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for x in 0..<size {
                let u = Double(x) / Double(size) * threads * 2 * .pi
                let v = Double(y) / Double(size) * threads * 2 * .pi
                // Warp and weft alternate over and under.
                let over = sin(u / 2) * sin(v / 2) > 0
                let thread = over ? 0.5 + 0.5 * cos(v) : 0.5 + 0.5 * cos(u)
                h[y * size + x] = Float(thread * 0.8) + noise[y * size + x] * 0.25
            }
        }
        let image = normalImage(from: h, size: size, strength: 1.4)
        cottonCache = image
        return image
    }

    // MARK: - Height fields

    /// Worley noise: raised pebbles separated by creases, like Togo grain.
    private static func worleyPebbles(size: Int, cells: Int, seed: UInt64, crease: Double, dome: Double, warp: Double = 0) -> [Float] {
        var rng = SplitMix(seed)
        let cs = Double(size) / Double(cells)
        var points = [SIMD2<Double>](repeating: .zero, count: cells * cells)
        for j in 0..<cells {
            for i in 0..<cells {
                points[j * cells + i] = SIMD2(Double(i) + 0.1 + rng.unit() * 0.8,
                                              Double(j) + 0.1 + rng.unit() * 0.8) * cs
            }
        }
        var h = [Float](repeating: 0, count: size * size)
        let fsize = Double(size)
        // Domain warp so pebbles come out irregular rather than evenly round.
        let wx = valueNoise(size: size, cells: 8, seed: seed &+ 101)
        let wy = valueNoise(size: size, cells: 8, seed: seed &+ 202)
        for y in 0..<size {
            for x in 0..<size {
                var p = SIMD2(Double(x) + 0.5, Double(y) + 0.5)
                if warp > 0 {
                    let i = y * size + x
                    p.x += (Double(wx[i]) - 0.5) * cs * warp * 2
                    p.y += (Double(wy[i]) - 0.5) * cs * warp * 2
                    p.x = (p.x + fsize).truncatingRemainder(dividingBy: fsize)
                    p.y = (p.y + fsize).truncatingRemainder(dividingBy: fsize)
                }
                let ci = min(cells - 1, Int(p.x / cs)), cj = min(cells - 1, Int(p.y / cs))
                var f1 = Double.greatestFiniteMagnitude, f2 = f1
                for dj in -1...1 {
                    for di in -1...1 {
                        var ni = ci + di, nj = cj + dj
                        var off = SIMD2<Double>(0, 0)
                        if ni < 0 { ni += cells; off.x = -fsize } else if ni >= cells { ni -= cells; off.x = fsize }
                        if nj < 0 { nj += cells; off.y = -fsize } else if nj >= cells { nj -= cells; off.y = fsize }
                        let d = simd_distance(p, points[nj * cells + ni] + off)
                        if d < f1 { f2 = f1; f1 = d } else if d < f2 { f2 = d }
                    }
                }
                let edge = min(1, (f2 - f1) / cs * crease)
                let domeShape = 1 - dome * min(1, (f1 / cs) * (f1 / cs))
                h[y * size + x] = Float(edge.squareRoot() * domeShape)
            }
        }
        return h
    }

    /// Porosus crocodile belly: rows of large, slightly irregular rectangular
    /// scales, each a soft dome with a flat-ish top, separated by narrow deep
    /// creases, staggered row to row, with the follicle pore porosus is known for.
    private static func porosusScales(size: Int, seed: UInt64) -> [Float] {
        var rng = SplitMix(seed)
        let rows = 5
        // Uneven row heights that still tile.
        var heights = (0..<rows).map { _ in 0.85 + rng.unit() * 0.3 }
        let total = heights.reduce(0, +)
        heights = heights.map { $0 / total * Double(size) }
        var rowStart: [Double] = [0]
        for h in heights { rowStart.append(rowStart.last! + h) }

        var bounds: [[Double]] = []
        var pores: [[Double]] = []
        for r in 0..<rows {
            let rh = heights[r]
            let offset = rng.unit() * rh
            var b: [Double] = []
            var x = -offset
            while x < Double(size) + rh {
                b.append(x)
                x += rh * (0.75 + rng.unit() * 0.6)
            }
            bounds.append(b)
            pores.append(b.map { _ in 0.25 + rng.unit() * 0.5 })
        }
        let wrinkle = valueNoise(size: size, cells: 48, seed: seed &+ 3)
        let wobble = valueNoise(size: size, cells: 5, seed: seed &+ 7)
        let crease = 3.5 * Double(size) / 256
        var h = [Float](repeating: 0, count: size * size)
        for y in 0..<size {
            for xi in 0..<size {
                let i = y * size + xi
                let yy = Double(y) + (Double(wobble[i]) - 0.5) * 6
                var r = 0
                while r < rows - 1 && yy >= rowStart[r + 1] { r += 1 }
                let fy = yy - rowStart[r]
                let rh = heights[r]
                let b = bounds[r]
                let fx = Double(xi) + 0.5
                var k = 0
                while k + 1 < b.count - 1 && fx >= b[k + 1] { k += 1 }
                let w = b[k + 1] - b[k]
                let dx = min(fx - b[k], b[k + 1] - fx)
                let dy = min(fy, rh - fy)
                // Soft dome: rises quickly out of the crease, flattish on top.
                let edge = min(dx / (w * 0.5), dy / (rh * 0.5))
                let rise = min(1, min(dx, dy) / crease)
                var v = rise.squareRoot() * (0.75 + 0.25 * (1 - pow(1 - edge, 3)))
                let cx = (fx - b[k]) / w, cy = fy / rh
                let pd = hypot((cx - pores[r][k % pores[r].count]) * w, (cy - 0.78) * rh)
                let pore = 2.0 * Double(size) / 256
                if pd < pore { v -= 0.18 * (1 - pd / pore) }
                v += Double(wrinkle[i]) * 0.04
                h[i] = Float(v)
            }
        }
        return h
    }

    /// Reptile belly scales: rows of irregular, roughly rectangular tiles of
    /// very different widths (some split in two), as a tileable Voronoi with a
    /// squarish metric. Each tile is a soft flat-topped dome between narrow
    /// creases, with fine wrinkles and, for crocodile, a follicle pore.
    private static func reptileScales(size: Int, seed: UInt64, rows: Int, pores: Bool) -> [Float] {
        var rng = SplitMix(seed)
        let S = Double(size)
        var heights = (0..<rows).map { _ in 0.7 + rng.unit() * 0.6 }
        let total = heights.reduce(0, +)
        heights = heights.map { $0 / total * S }
        var points: [SIMD2<Double>] = []
        var pore: [SIMD2<Double>] = []
        var y0 = 0.0
        for rh in heights {
            var x = rng.unit() * rh
            let start = x
            while x < start + S - rh * 0.5 {
                let w = rh * (0.55 + rng.unit() * 1.1)
                let cy = y0 + rh * (0.5 + (rng.unit() - 0.5) * 0.3)
                if w > rh * 1.25 && rng.unit() < 0.55 {
                    // A wide tile split into two unequal ones.
                    let split = 0.35 + rng.unit() * 0.3
                    points.append([x + w * split * 0.5, cy + (rng.unit() - 0.5) * rh * 0.15])
                    points.append([x + w * (split + (1 - split) * 0.5), cy + (rng.unit() - 0.5) * rh * 0.15])
                } else {
                    points.append([x + w * 0.5 + (rng.unit() - 0.5) * w * 0.15, cy])
                }
                x += w
            }
            y0 += rh
        }
        for _ in points { pore.append([(rng.unit() - 0.5) * 0.4, 0.15 + rng.unit() * 0.2]) }
        let pts = points.map { SIMD2<Double>($0.x.truncatingRemainder(dividingBy: S), $0.y) }
        let warpA = valueNoise(size: size, cells: 6, seed: seed &+ 5)
        let warpB = valueNoise(size: size, cells: 6, seed: seed &+ 9)
        let wrinkle = valueNoise(size: size, cells: 64, seed: seed &+ 3)
        let fine = valueNoise(size: size, cells: 160, seed: seed &+ 13)
        let crease = (pores ? 2.2 : 2.8) * S / 256
        let avgRow = S / Double(rows)
        var h = [Float](repeating: 0, count: size * size)
        func metric(_ d: SIMD2<Double>) -> Double {
            let ax = abs(d.x), ay = abs(d.y)
            return pow(pow(ax, 3) + pow(ay * 1.15, 3), 1.0 / 3)
        }
        for y in 0..<size {
            for xi in 0..<size {
                let i = y * size + xi
                let p = SIMD2<Double>(Double(xi) + (Double(warpA[i]) - 0.5) * 10,
                                      Double(y) + (Double(warpB[i]) - 0.5) * 10)
                var f1 = Double.infinity, f2 = Double.infinity, best = 0
                for (k, q) in pts.enumerated() {
                    var d = p - q
                    d.x -= S * (d.x / S).rounded()
                    d.y -= S * (d.y / S).rounded()
                    if abs(d.y) > avgRow * 2.2 { continue }
                    let m = metric(d)
                    if m < f1 { f2 = f1; f1 = m; best = k } else if m < f2 { f2 = m }
                }
                let edge = (f2 - f1) * 0.5
                let rise = min(1, edge / crease).squareRoot()
                let top = 1 - min(1, f1 / (avgRow * 0.7)) * 0.1
                var v = rise * (0.88 + 0.12 * top)
                if pores {
                    var d = p - pts[best]
                    d.x -= S * (d.x / S).rounded()
                    d.y -= S * (d.y / S).rounded()
                    let target = SIMD2<Double>(pore[best].x * avgRow, pore[best].y * avgRow)
                    let pd = simd_length(d - target)
                    let r = 1.8 * S / 256
                    if pd < r { v -= 0.2 * (1 - pd / r) }
                }
                v += Double(wrinkle[i]) * 0.05 + Double(fine[i]) * 0.025
                h[i] = Float(v)
            }
        }
        return h
    }

    /// Ostrich: sparse round quill bumps.
    private static func quills(size: Int, seed: UInt64) -> [Float] {
        var rng = SplitMix(seed)
        var h = [Float](repeating: 0, count: size * size)
        let count = 42 * (size / 256) * (size / 256)
        let radius = 9.0 * Double(size) / 256
        for _ in 0..<count {
            let cx = rng.unit() * Double(size), cy = rng.unit() * Double(size)
            let r = radius * (0.75 + rng.unit() * 0.5)
            let ri = Int(r.rounded(.up)) + 1
            for oy in -ri...ri {
                for ox in -ri...ri {
                    let d = (Double(ox * ox + oy * oy)).squareRoot() / r
                    guard d < 1 else { continue }
                    let x = (Int(cx) + ox + size) % size
                    let y = (Int(cy) + oy + size) % size
                    // Raised quill bump with a small hole in the middle.
                    var bump = Float((1 - d * d).squareRoot())
                    if d < 0.22 { bump -= 0.5 * Float(1 - d / 0.22) }
                    h[y * size + x] = max(h[y * size + x], bump)
                }
            }
        }
        return h
    }

    /// Faint diagonal streaks, for Epsom's pressed grain.
    private static func streaks(size: Int, seed: UInt64) -> [Float] {
        var rng = SplitMix(seed)
        let phases = (0..<4).map { _ in rng.unit() * .pi * 2 }
        var h = [Float](repeating: 0, count: size * size)
        let k = 2 * Double.pi / Double(size)
        for y in 0..<size {
            for x in 0..<size {
                let u = Double(x + y) * k
                let v = Double(x - y) * k
                let s = sin(u * 24 + phases[0]) * 0.5 + sin(v * 9 + phases[1]) * 0.3
                    + sin(u * 41 + phases[2]) * 0.2
                h[y * size + x] = Float(s * 0.5 + 0.5)
            }
        }
        return h
    }

    private static func add(_ a: [Float], _ b: [Float], _ weight: Float) -> [Float] {
        zip(a, b).map { $0 + $1 * weight }
    }

    /// Tileable smooth value noise in 0...1.
    private static func valueNoise(size: Int, cells: Int, seed: UInt64) -> [Float] {
        var rng = SplitMix(seed)
        let lattice = (0..<(cells * cells)).map { _ in Float(rng.unit()) }
        var h = [Float](repeating: 0, count: size * size)
        let cs = Float(size) / Float(cells)
        for y in 0..<size {
            let fy = Float(y) / cs
            let j0 = Int(fy) % cells, j1 = (j0 + 1) % cells
            var ty = fy - Float(Int(fy)); ty = ty * ty * (3 - 2 * ty)
            for x in 0..<size {
                let fx = Float(x) / cs
                let i0 = Int(fx) % cells, i1 = (i0 + 1) % cells
                var tx = fx - Float(Int(fx)); tx = tx * tx * (3 - 2 * tx)
                let a = lattice[j0 * cells + i0], b = lattice[j0 * cells + i1]
                let c = lattice[j1 * cells + i0], d = lattice[j1 * cells + i1]
                h[y * size + x] = (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * ty
            }
        }
        return h
    }

    private static func normalImage(from h: [Float], size: Int, strength: Float) -> CGImage {
        var px = [UInt8](repeating: 255, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let l = h[y * size + (x - 1 + size) % size]
                let r = h[y * size + (x + 1) % size]
                let u = h[((y - 1 + size) % size) * size + x]
                let d = h[((y + 1) % size) * size + x]
                let n = simd_normalize(SIMD3<Float>((l - r) * strength, (d - u) * strength, 1))
                let i = (y * size + x) * 4
                px[i] = UInt8(max(0, min(255, (n.x * 0.5 + 0.5) * 255)))
                px[i + 1] = UInt8(max(0, min(255, (n.y * 0.5 + 0.5) * 255)))
                px[i + 2] = UInt8(max(0, min(255, (n.z * 0.5 + 0.5) * 255)))
            }
        }
        return makeImage(px, width: size, height: size, space: CGColorSpaceCreateDeviceRGB())
    }

    // MARK: - Lighting environment

    /// A soft studio: warm top, grey horizon, two soft boxes for highlights on the hardware.
    static func environment() -> CGImage {
        lock.lock(); defer { lock.unlock() }
        let w = 256, h = 128
        var px = [UInt8](repeating: 255, count: w * h * 4)
        let top = SIMD3<Double>(0.97, 0.97, 1.0)
        let horizon = SIMD3<Double>(0.8, 0.8, 0.84)
        let ground = SIMD3<Double>(0.30, 0.28, 0.29)
        func dir(_ az: Double, _ el: Double) -> SIMD3<Double> {
            SIMD3(cos(el) * sin(az), sin(el), cos(el) * cos(az))
        }
        let key = dir(-0.7, 0.65), rim = dir(2.3, 0.35)
        for y in 0..<h {
            let el = (0.5 - (Double(y) + 0.5) / Double(h)) * .pi
            for x in 0..<w {
                let az = (Double(x) + 0.5) / Double(w) * 2 * .pi - .pi
                var c: SIMD3<Double>
                if el > 0 {
                    c = simd_mix(horizon, top, SIMD3(repeating: pow(el / (.pi / 2), 0.6)))
                } else {
                    c = simd_mix(horizon, ground, SIMD3(repeating: pow(-el / (.pi / 2), 0.5)))
                }
                let d = dir(az, el)
                let k = exp(-pow(acos(min(1, simd_dot(d, key))) / 0.32, 2)) * 1.1
                    + exp(-pow(acos(min(1, simd_dot(d, key))) / 0.1, 2)) * 1.6
                let r = exp(-pow(acos(min(1, simd_dot(d, rim))) / 0.25, 2)) * 0.6
                    + exp(-pow(acos(min(1, simd_dot(d, rim))) / 0.08, 2)) * 1.0
                c += SIMD3(repeating: k + r)
                let i = (y * w + x) * 4
                px[i] = UInt8(min(255, c.x * 255))
                px[i + 1] = UInt8(min(255, c.y * 255))
                px[i + 2] = UInt8(min(255, c.z * 255))
            }
        }
        return makeImage(px, width: w, height: h, space: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    private static func makeImage(_ px: [UInt8], width: Int, height: Int, space: CGColorSpace) -> CGImage {
        let data = Data(px) as CFData
        let provider = CGDataProvider(data: data)!
        return CGImage(
            width: width, height: height,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )!
    }
}

struct SplitMix {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func unit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }
}

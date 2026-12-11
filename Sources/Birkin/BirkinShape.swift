import AppKit
import simd

/// The Birkin's pattern: body sections, drape, seams, handle path and the
/// cut pieces of the flap. Pure geometry in bag space (origin at the bottom
/// centre, +y up, +z towards the viewer, 1 unit = 30 cm), built once per rig.
enum Birkin {
    static let dropTilt: Float = -0.27
    static let frontArcOrigin = SIMD3<Float>(0, 0.61, 0.108)
    static let backArcOrigin = SIMD3<Float>(0, 0.61, -0.108)
    static let hingeRest = SIMD3<Float>(0, 0.744, -0.075)
    /// From the hinge at the back of the rim to the crease at the front.
    static let flapDepth: Float = 0.15
    /// From the hinge down the front of the flap to the touret.
    static let beltDrop: Float = 0.192
    static let touretRest = SIMD3<Float>(0, hingeRest.y - beltDrop * cos(dropTilt),
                                         hingeRest.z + flapDepth - beltDrop * sin(dropTilt))
    static let clocheRestTilt: Float = -0.262
    static let footDrop: Float = 0.02
    static let halfFlap: Float = 0.47
    static let handleX: Float = 0.14
    static let top: Float = 0.733

    /// The strap slits, cut through the body on four columns.
    enum Slot {
        static let x: Float = 0.408
        static let radius: Float = 0.0085
        static let bottom: Float = 0.531
        static let top: Float = 0.592
    }

    // MARK: - Profiles

    static func clamp01(_ v: Float) -> Float { min(1, max(0, v)) }
    static func bell(_ t: Float) -> Float { exp(-t * t) }
    static func sign(_ v: Float) -> Float { v > 0 ? 1 : v < 0 ? -1 : 0 }

    static func width(_ y: Float) -> Float { 0.91 + 0.09 * pow(1 - clamp01(y / top), 2.2) }
    static func depth(_ y: Float) -> Float { 0.533 - (0.533 - 0.12) * clamp01(y / top) }

    /// The lid's crown: the mouth dips toward the ends.
    static func crown(_ x: Float) -> Float { -0.046 * (x / halfFlap) * (x / halfFlap) }
    static func rimCurve(_ x: Float, _ y: Float) -> Float { crown(x) * smoothstep(0.55, top, y) }
    static func handleTop(rise: Float) -> Float { hingeRest.y + 0.257 * rise }

    /// How freely the leather slumps: 0 rigid, 1 supple.
    static func drape(_ texture: LeatherTexture) -> Float {
        switch texture {
        case .swift, .clemence: 1
        case .epsom, .box, .croc, .alligator: 0.38
        default: 0.78
        }
    }

    // MARK: - Sections

    /// Projects a ray onto the superellipse. Sampling sin/cos raised to 2/n
    /// skips most of the flat faces at high n, losing the folds and relief.
    static func rayPoint(_ s: Mesh.Section, _ t: Float) -> SIMD2<Float> {
        let x = cos(t), z = sin(t)
        let r = 0.5 / pow(pow(abs(x), s.n) + pow(abs(z), s.n), 1 / s.n)
        return [s.w * x * r, s.d * z * r]
    }

    /// Panels bow out; the gussets fold in, the fold fanning out lower down.
    static func pinched(_ s: Mesh.Section, _ p: SIMD2<Float>) -> SIMD2<Float> {
        let x = p.x
        var z = p.y
        if s.bulge > 0 {
            let across = min(1, abs(x) / (s.w / 2))
            let facing = min(1, abs(z) / (s.d / 2))
            z += (z < 0 ? -1 : 1) * s.bulge * (1 - pow(across, 4)) * smoothstep(0.5, 0.9, facing)
        }
        guard s.pinch > 0 else { return [x, z] }
        let zf = min(1, abs(z) / (s.d / 2))
        let spread = 0.29 + 0.36 * (1 - smoothstep(0.15, 0.62, s.y))
        let fold = exp(-(zf / spread) * (zf / spread)) * (1 - zf * zf)
        return [x * (1 - s.pinch * fold), z]
    }

    struct Sections {
        var closed: [Mesh.Section]
        var open: [Mesh.Section]
        var full: [Mesh.Section]
    }

    /// The rolled base pushes out below the waist. The top band holds the
    /// mouth at a fixed width, so the strap slots stay put whatever the drape.
    static func sections(drape: Float) -> Sections {
        let n = 14 - drape * 3
        var rows = (0..<46).map { Float(45 + 15 * $0) / 1000 }
        rows += [0.03, Slot.bottom, Slot.top, top]
        rows.sort()
        var closed: [Mesh.Section] = [
            .init(y: 0, w: 0.948 - 0.048 * drape, d: 0.476 - 0.026 * drape, n: n),
            .init(y: 0.006, w: 0.974 - 0.049 * drape, d: 0.507 - 0.032 * drape, n: n),
            .init(y: 0.015, w: 0.99 - 0.044 * drape, d: 0.52 - 0.023 * drape, n: n),
        ]
        closed += rows.map { y in
            let heel = bell((y - 0.075) / 0.069)
            let waist = bell((y - 0.35) / 0.15)
            let w = width(y) + drape * (0.016 * heel - 0.022 * waist - 0.046 * bell((y - 0.015) / 0.035))
            let d = depth(y) + drape * (0.053 * bell((y - 0.17) / 0.153)
                - 0.048 * bell((y - 0.015) / 0.048) - 0.014 * bell((y - 0.438) / 0.09))
            let bulge = 0.007 * smoothstep(0.015, 0.08, y)
                + (0.012 + 0.021 * drape) * sin(.pi * clamp01((y - 0.015) / 0.535))
            let pinch = (0.097 + 0.072 * drape) * smoothstep(0.103, 0.607, y)
            return Mesh.Section(y: y, w: w, d: d, n: n, pinch: pinch, bulge: bulge)
        }
        // Stuffed full: the body swells through the middle; the top stays slim.
        let full = closed.map { s in
            let swell = sin(clamp01((s.y - 0.015) / 0.485) * .pi)
            return Mesh.Section(y: s.y, w: s.w + 0.018 * swell, d: s.d + 0.1 * swell, n: s.n,
                                pinch: s.pinch * 0.7, bulge: s.bulge + 0.022 * swell)
        }
        // Open: the gussets unfold and the mouth widens.
        let open = closed.map { s in
            guard s.y > 0.42 else { return s }
            let t = (s.y - 0.42) / (top - 0.42)
            return Mesh.Section(y: s.y, w: s.w + 0.004 * t, d: s.d + 0.06 * t, n: s.n,
                                pinch: s.pinch * (1 - 0.32 * t), bulge: s.bulge)
        }
        return Sections(closed: closed, open: open, full: full)
    }

    /// The same displacement for the leather, piping and stitching, in section
    /// coordinates so the creases move with the opening.
    static func drapePoint(_ s: Mesh.Section, _ p: SIMD2<Float>, softness: Float) -> SIMD3<Float> {
        let x = p.x, z = p.y, y = s.y
        let u = 2 * x / s.w, v = 2 * z / s.d
        let across = abs(u), side = abs(v)
        let free = softness * smoothstep(0.015, 0.08, y) * (1 - smoothstep(0.42, 0.525, y))

        // Fullness gathers either side of the central fold. The crease fans
        // out towards the foot, then relaxes into the rounded corners.
        let gusset = 1 - smoothstep(0.68, 0.97, side)
        let ridge = bell((side - (0.64 - 0.3 * y)) / 0.25)
        let belly = 0.018 * bell((y - 0.17) / 0.115) - 0.013 * bell((y - 0.36) / 0.1)
        let lip = 0.014 * ridge * smoothstep(0.12, 0.46, y) * (1 - smoothstep(0.56, 0.72, y))
        let dx = gusset * (free * belly + softness * lip)

        // Shallow, offset folds run from the lower corners up into the panels.
        let panel = 1 - smoothstep(0.79, 0.96, across)
        let shoulder = 0.334 + 0.06 * u - 0.07 * u * u
        let crease = 0.052 + 0.21 * (1 - across) + 0.013 * u
        let corner = smoothstep(0.32, 0.78, across)
            * (0.016 * bell((y - crease + 0.052) / 0.055) - 0.014 * bell((y - crease) / 0.042))
        let sweep = (0.016 * bell((y - shoulder - 0.077) / 0.088)
            - 0.018 * bell((y - shoulder) / 0.065)) * bell((u + 0.24) / 0.69)
        let dz = free * panel * (corner + sweep)
        return [x + sign(x) * dx, y + rimCurve(x, y), z + sign(z) * dz]
    }

    /// Where the four seams run: the piped edge (part 0) and the stitching
    /// beside it on the panel (part 1).
    static func seamPath(_ sections: [Mesh.Section], sx: Float, sz: Float, part: Int, drape: Float)
        -> (path: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        var path: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        for s in sections.dropFirst(2) {
            let c = pow(Float(0.5), 1 / s.n)
            let x = sx * (s.w / 2 * c - Float(part) * 0.016)
            let z = sz * s.d / 2 * pow(max(0, 1 - pow(abs(2 * x / s.w), s.n)), 1 / s.n)
            let p = drapePoint(s, pinched(s, [x, z]), softness: drape)
            let out: SIMD3<Float> = part == 0 ? simd_normalize(SIMD3(sx, 0, sz)) : [0, 0, sz]
            path.append(p + out * (part == 0 ? 0.002 : 0.001))
            normals.append(out)
        }
        return (path, normals)
    }

    /// The rolled seam round the base of a panel.
    static func baseSeam(_ base: Mesh.Section, sz: Float) -> [SIMD3<Float>] {
        (-48...48).map { i in
            let x = Float(i) / 48 * base.w / 2 * pow(0.5, 1 / base.n)
            let z = sz * base.d / 2 * pow(max(0, 1 - pow(abs(2 * x / base.w), base.n)), 1 / base.n)
            return [x, base.y, z + sz * 0.002]
        }
    }

    // MARK: - Body

    /// Keeps both edges of each strap slit on the same columns through every
    /// row and morph. Samples from the side to the front centre, then mirrors.
    static func panelRing(_ s: Mesh.Section, quarter: Int, slit: Int) -> [SIMD2<Float>] {
        func face(_ x: Float) -> SIMD2<Float> {
            let z = s.d / 2 * pow(max(0, 1 - pow(2 * x / s.w, s.n)), 1 / s.n)
            return pinched(s, [x, z])
        }
        let inner = Slot.x - Slot.radius, outer = Slot.x + Slot.radius
        var arc: [SIMD2<Float>] = []
        for i in 0...180 {
            let p = rayPoint(s, Float(i) * .pi / 360)
            if p.x <= outer { break }
            arc.append(pinched(s, p))
        }
        arc.append(face(outer))
        var points = resample(arc, slit)
        for i in 0..<(quarter - slit) {
            points.append(face(inner * (1 - Float(i) / Float(quarter - slit - 1))))
        }
        var ring: [SIMD2<Float>] = []
        ring.reserveCapacity(4 * quarter + 1)
        for c in 0...(4 * quarter) {
            let i = c % (2 * quarter)
            let p = points[min(i, 2 * quarter - i)]
            ring.append([c > quarter && c < 3 * quarter ? -p.x : p.x, c > 2 * quarter ? -p.y : p.y])
        }
        return ring
    }

    static func resample(_ pts: [SIMD2<Float>], _ segments: Int) -> [SIMD2<Float>] {
        var lengths: [Float] = [0]
        for i in 1..<pts.count { lengths.append(lengths[i - 1] + simd_distance(pts[i], pts[i - 1])) }
        let total = lengths[pts.count - 1]
        var out: [SIMD2<Float>] = []
        var j = 0
        for c in 0...segments {
            let target = Float(c) / Float(segments) * total
            while j < pts.count - 2 && lengths[j + 1] < target { j += 1 }
            let f = min(1, max(0, (target - lengths[j]) / max(1e-6, lengths[j + 1] - lengths[j])))
            out.append(pts[j] + (pts[j + 1] - pts[j]) * f)
        }
        return out
    }

    /// Shell, lining following the folded shell, the walls of the four strap
    /// slits, rim and floors. Element 0 is the outside, element 1 the inside.
    static func bodyMesh(_ sections: [Mesh.Section], segments: Int, inset: Float, liningFrom: Float,
                         drape: Float) -> RawMesh {
        let cols = segments + 1, quarter = segments / 4
        let slit = Int((Float(quarter) * 0.32).rounded())
        let cuts: Set<Int> = [slit, 2 * quarter - slit - 1, 2 * quarter + slit, segments - slit - 1]
        var pos: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        pos.reserveCapacity(sections.count * cols * 2)
        uv.reserveCapacity(sections.count * cols * 2)
        for s in sections {
            let ring = panelRing(s, quarter: quarter, slit: slit)
            let start = pos.count
            for p in ring { pos.append(drapePoint(s, p, softness: drape)) }
            // Texture runs flat across the panels; on the gussets it follows
            // the leather round the fold (by arc length from the side's
            // centre line), so the deep pleat doesn't smear the grain.
            var arc = [Float](repeating: 0, count: ring.count)
            for c in 1..<ring.count {
                let a = pos[start + c - 1], b = pos[start + c]
                arc[c] = arc[c - 1] + simd_length(SIMD2(b.x - a.x, b.z - a.z))
            }
            let perimeter = arc[ring.count - 1]
            let D: Float = 0.3, W: Float = 0.5
            for (c, p) in ring.enumerated() {
                let panel = p.y >= 0 ? D + W - p.x : 3 * D + 3 * W + p.x
                let side: Float
                if c <= quarter { side = arc[c] }
                else if c >= 3 * quarter { side = 4 * D + 4 * W + arc[c] - perimeter }
                else { side = 2 * D + 2 * W + arc[c] - arc[2 * quarter] }
                let w = 1 - smoothstep(0.8, 0.97, abs(p.y) / (s.d / 2))
                uv.append([panel + (side - panel) * w, s.y])
            }
        }
        func inSlot(_ r: Int, _ rows: [Mesh.Section]) -> Bool {
            rows[r].y >= Slot.bottom && rows[r + 1].y <= Slot.top
        }
        func grid(_ start: Int, _ rows: [Mesh.Section]) -> [UInt32] {
            var idx: [UInt32] = []
            idx.reserveCapacity(rows.count * segments * 6)
            for r in 0..<(rows.count - 1) {
                let slot = inSlot(r, rows)
                for c in 0..<segments {
                    if slot && cuts.contains(c) { continue }
                    let a = UInt32(start + r * cols + c), b = a + 1, c2 = a + UInt32(cols), d = c2 + 1
                    idx += [a, b, c2, b, d, c2]
                }
            }
            return idx
        }
        var outer = grid(0, sections)
        Mesh.orient(&outer, pos) { [$0.x, 0, $0.z] }

        // Follow the actual folded shell: a smaller superellipse would narrow
        // the pleat and push the lining out through the sides.
        let lining = sections.filter { $0.y >= liningFrom - 1e-6 }
        let liningStart = pos.count
        let first = liningStart - lining.count * cols
        for i in first..<liningStart {
            let p = pos[i]
            let s = lining[(i - first) / cols]
            let face = smoothstep(0.55, 0.95, abs(p.z) / (s.d / 2))
            pos.append([p.x - sign(p.x) * (1 - face) * inset, p.y, p.z - sign(p.z) * face * inset])
            uv.append(uv[i])
        }
        var inner = grid(liningStart, lining)
        Mesh.orient(&inner, pos) { [-$0.x, 0, -$0.z] }

        var nrm = Array(gridNormals(pos, outer, rows: sections.count, cols: cols, start: 0)[..<liningStart])
        nrm += gridNormals(pos, inner, rows: lining.count, cols: cols, start: liningStart)[liningStart...]

        // Join shell and lining round the four cutouts, with a clean cut edge.
        var walls: [UInt32] = []
        let toLining = liningStart - first
        func wall(_ a: Int, _ b: Int, _ normal: SIMD3<Float>) {
            let k = UInt32(pos.count)
            for i in [a, b, a + toLining, b + toLining] {
                pos.append(pos[i]); uv.append(uv[i]); nrm.append(normal)
            }
            walls += [k, k + 1, k + 2, k + 2, k + 1, k + 3]
        }
        for c in cuts.sorted() {
            let s: Float = c < 2 * quarter ? -1 : 1
            for r in 0..<(sections.count - 1) where inSlot(r, sections) {
                let a = r * cols + c, b = a + 1
                wall(a, a + cols, [s, 0, 0])
                wall(b, b + cols, [-s, 0, 0])
                if sections[r].y == Slot.bottom { wall(a, b, [0, 1, 0]) }
                if sections[r + 1].y == Slot.top { wall(a + cols, b + cols, [0, -1, 0]) }
            }
        }
        Mesh.orient(&walls, pos, normals: nrm)

        func copyRing(_ start: Int, _ normal: SIMD3<Float>) -> Int {
            let s = pos.count
            for c in 0...segments {
                let p = pos[start + c]
                pos.append(p); uv.append([p.x, p.z]); nrm.append(normal)
            }
            return s
        }
        func fan(_ ringStart: Int, _ normal: SIMD3<Float>) -> [UInt32] {
            let center = UInt32(pos.count)
            pos.append([0, pos[ringStart].y, 0]); uv.append([0, 0]); nrm.append(normal)
            var idx: [UInt32] = []
            for c in 0..<segments { idx += [center, UInt32(ringStart + c), UInt32(ringStart + c + 1)] }
            Mesh.orient(&idx, pos) { _ in normal }
            return idx
        }
        let bottom = fan(copyRing(0, [0, -1, 0]), [0, -1, 0])
        let rimOuter = copyRing((sections.count - 1) * cols, [0, 1, 0])
        let rimInner = copyRing(liningStart + (lining.count - 1) * cols, [0, 1, 0])
        var rim: [UInt32] = []
        for c in 0..<segments {
            let a = UInt32(rimOuter + c), b = a + 1, i = UInt32(rimInner + c), j = i + 1
            rim += [a, b, i, b, j, i]
        }
        Mesh.orient(&rim, pos) { _ in [0, 1, 0] }
        let floor = fan(copyRing(liningStart, [0, 1, 0]), [0, 1, 0])
        return RawMesh(pos: pos, nrm: nrm, uv: uv, elements: [outer + bottom, rim + inner + floor + walls])
    }

    /// Smooth normals for a closed grid of rings (first and last columns coincide).
    static func gridNormals(_ pos: [SIMD3<Float>], _ idx: [UInt32], rows: Int, cols: Int, start: Int) -> [SIMD3<Float>] {
        var acc = [SIMD3<Float>](repeating: .zero, count: pos.count)
        for t in stride(from: 0, to: idx.count, by: 3) {
            let a = Int(idx[t]), b = Int(idx[t + 1]), c = Int(idx[t + 2])
            let n = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            acc[a] += n; acc[b] += n; acc[c] += n
        }
        for r in 0..<rows {
            let a = start + r * cols, b = a + cols - 1
            let sum = acc[a] + acc[b]
            acc[a] = sum; acc[b] = sum
        }
        return acc.map { simd_length($0) > 1e-12 ? simd_normalize($0) : [0, 1, 0] }
    }

    // MARK: - Handles

    /// Flares from the stitched foot, then rounds over the grip. Both handles
    /// have the same drop and lean slightly towards one another.
    static func handlePath(side: Float, rise: Float) -> [SIMD3<Float>] {
        let top = handleTop(rise: rise), shoulder = top - min(0.23, (top - 0.65) * 0.68)
        func point(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { [x, y, z * side] }
        let foot = point(handleX, frontArcOrigin.y, frontArcOrigin.z)
        let bend = point(0.161, shoulder, 0.113)
        let curves: [[SIMD3<Float>]] = [
            [foot, point(0.14, 0.658, 0.116), point(0.161, shoulder - 0.055, 0.118), bend],
            [bend, point(0.161, top - 0.092, 0.103), point(0.105, top, 0.082), point(0, top, 0.082)],
        ]
        var dense: [SIMD3<Float>] = []
        for (k, c) in curves.enumerated() {
            for i in (k == 0 ? 0 : 1)...200 {
                let t = Float(i) / 200, u = 1 - t
                dense.append(u * u * u * c[0] + 3 * u * u * t * c[1] + 3 * u * t * t * c[2] + t * t * t * c[3])
            }
        }
        var lengths: [Float] = [0]
        for i in 1..<dense.count { lengths.append(lengths[i - 1] + simd_distance(dense[i], dense[i - 1])) }
        var half: [SIMD3<Float>] = []
        var j = 0
        for k in 0...40 {
            let target = Float(k) / 40 * lengths[dense.count - 1]
            while j < dense.count - 2 && lengths[j + 1] < target { j += 1 }
            let f = min(1, max(0, (target - lengths[j]) / max(1e-6, lengths[j + 1] - lengths[j])))
            half.append(dense[j] + (dense[j + 1] - dense[j]) * f)
        }
        return half + half.dropLast().reversed().map { [-$0.x, $0.y, $0.z] }
    }

    /// Size-dependent handle: roughly hand-sized drop, the same real thickness.
    static func handle(for style: BagStyle) -> (rise: Float, radius: Float) {
        let cm: SIMD3<Float> = switch style {
        case .birkin25: [25, 20, 13]
        case .birkin35: [35, 25, 18]
        case .birkin40: [40, 30, 21]
        default: [30, 22, 16]
        }
        let s = cm / SIMD3(30, 22, 16)
        let rise = (cm.x <= 25 ? 6.5 : 9.5) / (cm.y * 0.35)
        let radius = min(0.019, 0.016 * sqrt(cbrt(s.x * s.y * s.z)) / s.x)
        return (rise, radius)
    }

    // MARK: - Flap

    struct Lid {
        var mesh: RawMesh
        /// Offsets weighted by cos(angle) − 1 and sin(angle) that keep each
        /// section's pivot on the curved rim as the lid turns.
        var cosine: [SIMD3<Float>]
        var sine: [SIMD3<Float>]
    }

    /// The rounded fold, extruded from one end of the bag to the other and
    /// bent to the curved mouth, so its front edge meets the tilted flap all along.
    /// Element 0 is the cut ends, element 1 the leather.
    static func lid() -> Lid {
        // Profile in (z, y): back edge dipping into the rim, over the top,
        // round the front fold and back along the underside.
        var profile: [SIMD2<Float>] = []
        func line(_ p: SIMD2<Float>) { profile.append(p) }
        func cubic(_ c1: SIMD2<Float>, _ c2: SIMD2<Float>, _ e: SIMD2<Float>) {
            let s = profile.last!
            for i in 1...16 {
                let t = Float(i) / 16, u = 1 - t
                profile.append(u * u * u * s + 3 * u * u * t * c1 + 3 * u * t * t * c2 + t * t * t * e)
            }
        }
        func quad(_ c: SIMD2<Float>, _ e: SIMD2<Float>) {
            let s = profile.last!
            for i in 1...16 {
                let t = Float(i) / 16, u = 1 - t
                profile.append(u * u * s + 2 * u * t * c + t * t * e)
            }
        }
        // Drawn as (−z, y) like the pattern, flipped below.
        line([0, -0.032])
        cubic([0, -0.008], [-0.012, 0.007], [-0.036, 0.007])
        line([-0.131, 0.007])
        quad([-0.155, 0.007], [-0.163, -0.023])
        line([-0.149, -0.026])
        quad([-0.145, -0.007], [-0.131, -0.007])
        line([-0.036, -0.007])
        quad([-0.014, -0.007], [-0.014, -0.032])
        profile = profile.map { [-$0.x, $0.y] }  // (z, y)
        let m = profile.count

        // Sharp corners get their own vertices so the cut edges stay crisp.
        var sharp = [Bool](repeating: false, count: m)
        for i in 0..<m {
            let a = simd_normalize(profile[i] - profile[(i + m - 1) % m])
            let b = simd_normalize(profile[(i + 1) % m] - profile[i])
            sharp[i] = simd_dot(a, b) < 0.75
        }
        var ringPoints: [SIMD2<Float>] = []
        var inIdx = [Int](repeating: 0, count: m), outIdx = [Int](repeating: 0, count: m)
        for i in 0..<m {
            inIdx[i] = ringPoints.count
            ringPoints.append(profile[i])
            if sharp[i] { ringPoints.append(profile[i]) }
            outIdx[i] = ringPoints.count - 1
        }
        let per = ringPoints.count
        // Texture runs round the fold by arc length, so the rounded front
        // and back edges keep the grain's real size.
        var ringArc = [Float](repeating: 0, count: per)
        var run: Float = 0
        for i in 0..<m {
            if i > 0 { run += simd_distance(profile[i], profile[i - 1]) }
            ringArc[inIdx[i]] = run
            ringArc[outIdx[i]] = run
        }
        ringArc[inIdx[0]] = run + simd_distance(profile[m - 1], profile[0])
        let steps = 40
        var pos: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        func place(_ x: Float, _ q: SIMD2<Float>) -> SIMD3<Float> {
            let sag = crown(x)
            let z = q.x
            return [x, q.y + sag, z + sag * tan(dropTilt) * (2 * smoothstep(0, flapDepth, z) - 1)]
        }
        for k in 0...steps {
            let x = halfFlap * (2 * Float(k) / Float(steps) - 1)
            for q in ringPoints { pos.append(place(x, q)) }
        }
        // Expected outward direction of each profile edge, for winding.
        var area: Float = 0
        for i in 0..<m { let a = profile[i], b = profile[(i + 1) % m]; area += a.x * b.y - b.x * a.y }
        var sides: [UInt32] = []
        var expected: [SIMD3<Float>] = []
        for k in 0..<steps {
            for i in 0..<m {
                let j = (i + 1) % m
                let a = UInt32(k * per + outIdx[i]), b = UInt32(k * per + inIdx[j])
                let c = a + UInt32(per), d = b + UInt32(per)
                let e = profile[j] - profile[i]
                let n2 = area > 0 ? SIMD2<Float>(e.y, -e.x) : SIMD2<Float>(-e.y, e.x)
                let n: SIMD3<Float> = [0, n2.y, n2.x]
                sides += [a, b, c, b, d, c]
                expected += [n, n]
            }
        }
        for t in 0..<(sides.count / 3) {
            let ia = Int(sides[t * 3]), ib = Int(sides[t * 3 + 1]), ic = Int(sides[t * 3 + 2])
            if simd_dot(simd_cross(pos[ib] - pos[ia], pos[ic] - pos[ia]), expected[t]) < 0 {
                sides.swapAt(t * 3 + 1, t * 3 + 2)
            }
        }
        var nrm = [SIMD3<Float>](repeating: .zero, count: pos.count)
        for t in stride(from: 0, to: sides.count, by: 3) {
            let a = Int(sides[t]), b = Int(sides[t + 1]), c = Int(sides[t + 2])
            let n = simd_cross(pos[b] - pos[a], pos[c] - pos[a])
            nrm[a] += n; nrm[b] += n; nrm[c] += n
        }
        nrm = nrm.map { simd_length($0) > 1e-12 ? simd_normalize($0) : [0, 1, 0] }

        // Cut ends.
        let tris = earClip(profile)
        var caps: [UInt32] = []
        for (x, nx) in [(-halfFlap, Float(-1)), (halfFlap, Float(1))] {
            let base = UInt32(pos.count)
            for q in profile { pos.append(place(x, q)); nrm.append([nx, 0, 0]) }
            var idx = tris.map { base + UInt32($0) }
            Mesh.orient(&idx, pos) { _ in [nx, 0, 0] }
            caps += idx
        }
        var cosine: [SIMD3<Float>] = [], sine: [SIMD3<Float>] = []
        for (i, p) in pos.enumerated() {
            uv.append(i < (steps + 1) * per ? [p.x, ringArc[i % per]] : [p.x, p.z])
            let sag = crown(p.x)
            let weight = 1 - smoothstep(0.012, flapDepth, p.z)
            let dy = (-0.02 + sag) * weight
            let dz = (0.009 - sag * 0.2) * weight
            cosine.append([0, dy, dz])
            sine.append([0, dz, -dy])
        }
        return Lid(mesh: RawMesh(pos: pos, nrm: nrm, uv: uv, elements: [caps, sides]), cosine: cosine, sine: sine)
    }

    /// Triangulates a simple polygon (indices into it).
    static func earClip(_ poly: [SIMD2<Float>]) -> [Int] {
        var area: Float = 0
        for i in poly.indices { let a = poly[i], b = poly[(i + 1) % poly.count]; area += a.x * b.y - b.x * a.y }
        var v = Array(poly.indices)
        if area < 0 { v.reverse() }
        func cross(_ o: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        var out: [Int] = []
        var guardCount = 0
        while v.count > 3 && guardCount < 10000 {
            guardCount += 1
            var clipped = false
            for i in v.indices {
                let ia = v[(i + v.count - 1) % v.count], ib = v[i], ic = v[(i + 1) % v.count]
                let a = poly[ia], b = poly[ib], c = poly[ic]
                if cross(a, b, c) <= 1e-12 { continue }
                let inside = v.contains { j in
                    guard j != ia && j != ib && j != ic else { return false }
                    let p = poly[j]
                    return cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0
                }
                if inside { continue }
                out += [ia, ib, ic]
                v.remove(at: i)
                clipped = true
                break
            }
            if !clipped { break }
        }
        if v.count == 3 { out += v }
        return out
    }

    static let tabBottom: Float = -0.267
    static let tabCut: Float = 0.024
    static let tabs: [(Float, Float)] = [(-0.393, -0.161), (-0.119, 0.119), (0.161, 0.393)]
    /// The flap front's top edge, following the crown.
    static func flapTop(_ x: Float) -> Float { (-0.014 + crown(x)) / cos(dropTilt) }

    /// The front of the flap: curved top, three tabs, round handle openings
    /// running out to the hem in slits, and the slot for the touret.
    static func dropShape() -> NSBezierPath {
        let s = NSBezierPath()
        let half = halfFlap
        s.move(to: pt(-half, flapTop(-half)))
        s.line(to: pt(-half, -0.116))
        s.quad(to: pt(-0.459, -0.128), control: pt(-half, -0.123))
        s.line(to: pt(tabs[0].0, -0.169))
        for (i, (a, b)) in tabs.enumerated() {
            s.line(to: pt(a, tabBottom + tabCut))
            s.line(to: pt(a + tabCut, tabBottom))
            s.line(to: pt(b - tabCut, tabBottom))
            s.line(to: pt(b, tabBottom + tabCut))
            if i == tabs.count - 1 { break }
            let x = (b + tabs[i + 1].0) / 2
            s.line(to: pt(b, -0.141))
            s.appendArc(withCenter: pt(x, -0.117), radius: 0.032, startAngle: -0.73 * 180, endAngle: -0.27 * 180,
                        clockwise: true)
            s.line(to: pt(x + 0.021, -0.141))
        }
        s.line(to: pt(0.393, -0.169))
        s.line(to: pt(0.459, -0.128))
        s.quad(to: pt(half, -0.116), control: pt(half, -0.123))
        for i in stride(from: 40, through: 0, by: -1) {
            let x = half * (Float(i) / 20 - 1)
            s.line(to: pt(x, flapTop(x)))
        }
        s.close()
        s.append(NSBezierPath(roundedRect: NSRect(x: -0.031, y: -0.209, width: 0.062, height: 0.033), xRadius: 0.004, yRadius: 0.004))
        return s
    }

    /// The leather tab each handle is stitched to.
    static func handleTab() -> NSBezierPath {
        let s = NSBezierPath()
        s.move(to: pt(-0.015, 0))
        s.quad(to: pt(-0.047, -0.073), control: pt(-0.047, -0.035))
        s.line(to: pt(-0.047, -0.114))
        s.line(to: pt(0, -0.156))
        s.line(to: pt(0.047, -0.114))
        s.line(to: pt(0.047, -0.073))
        s.quad(to: pt(0.015, 0), control: pt(0.047, -0.035))
        s.close()
        return s
    }

    /// The sewn end of a strap on the back panel, running in from the slit
    /// (mirrored by `side`).
    static func strapEnd(side: Float) -> NSBezierPath {
        let s = NSBezierPath()
        s.move(to: pt(0, 0.024))
        s.line(to: pt(side * 0.078, 0.024))
        s.quad(to: pt(side * 0.12, 0), control: pt(side * 0.106, 0.024))
        s.quad(to: pt(side * 0.078, -0.024), control: pt(side * 0.106, -0.024))
        s.line(to: pt(0, -0.024))
        s.close()
        return s
    }

    static func pt(_ x: Float, _ y: Float) -> NSPoint { NSPoint(x: CGFloat(x), y: CGFloat(y)) }

    /// A flat strap following a curve: outer face, edges and inner face,
    /// facing out from `inner` to `outer`.
    static func ribbon(outer: [SIMD3<Float>], inner: [SIMD3<Float>], height: Float) -> RawMesh {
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
                idx += [k, k + 1, k + 2, k + 1, k + 3, k + 2]
            }
        }
        func faceNormal(_ i: Int) -> SIMD3<Float> { simd_normalize(outer[i] - inner[i]) }
        let top = outer.map { $0 + up * h }, bottom = outer.map { $0 - up * h }
        let itop = inner.map { $0 + up * h }, ibottom = inner.map { $0 - up * h }
        strip(top, bottom, faceNormal)
        strip(itop, top) { _ in up }
        strip(bottom, ibottom) { _ in -up }
        strip(ibottom, itop) { -faceNormal($0) }
        Mesh.orient(&idx, verts, normals: norms)
        return RawMesh(pos: verts, nrm: norms, uv: verts.map { [$0.x + $0.z, $0.y] }, elements: [idx])
    }

    /// Each strap turns through the front slit, runs inside the gusset and
    /// comes back out through the rear slit to its sewn end.
    static func strapThrough(side: Float, open: Float) -> RawMesh {
        let entry = Slot.x - 0.014
        var outer: [SIMD3<Float>] = [], inner: [SIMD3<Float>] = []
        for face: Float in [1, -1] {
            let z = (face > 0 ? touretRest.z + 0.013 : 0.129) + open * 0.011
            let y = touretRest.y + (face > 0 ? 0.004 : 0)
            for i in 0...8 {
                let a = Float.pi / 2 * Float(face > 0 ? i : 8 - i) / 8
                func point(_ r: Float) -> SIMD3<Float> {
                    [side * (entry + r * sin(a)), y, face * (z - 0.014 + r * cos(a))]
                }
                outer.append(point(0.019))
                inner.append(point(0.009))
            }
            if face > 0 {
                for dz: Float in [0.085, 0, -0.085] {
                    let x = Slot.x - (dz == 0 ? 0.054 : 0)
                    outer.append([side * (x + 0.005), y, dz])
                    inner.append([side * (x - 0.005), y, dz])
                }
            }
        }
        var band = ribbon(outer: outer, inner: inner, height: 0.049)
        // Slope the turns to match the rake of the front and back panels.
        let tilt = dropTilt * (1 - 0.35 * open)
        for i in band.pos.indices {
            let p = band.pos[i]
            band.pos[i].z += sign(p.z) * (p.y - touretRest.y) * sin(tilt)
        }
        return band
    }
}

extension NSBezierPath {
    /// Quadratic Bézier, as a cubic.
    func quad(to end: NSPoint, control c: NSPoint) {
        let s = currentPoint
        curve(to: end,
              controlPoint1: NSPoint(x: s.x + 2 / 3 * (c.x - s.x), y: s.y + 2 / 3 * (c.y - s.y)),
              controlPoint2: NSPoint(x: end.x + 2 / 3 * (c.x - end.x), y: end.y + 2 / 3 * (c.y - end.y)))
    }
}

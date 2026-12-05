import Foundation
import simd

/// Signed distance helpers and a surface-nets mesher, for soft one-piece
/// shapes (stuffed plush, resin, die-cast metal) that unions of spheres can't do.
/// Negative is inside. Pure functions only, so sampling runs across cores.
enum SDF {
    typealias V = SIMD3<Float>

    @inline(__always) static func sphere(_ p: V, _ c: V, _ r: Float) -> Float { simd_length(p - c) - r }

    /// Close-to-Euclidean ellipsoid distance (Quilez).
    @inline(__always) static func ellipsoid(_ p: V, _ c: V, _ r: V) -> Float {
        let q = p - c
        let k0 = simd_length(q / r), k1 = simd_length(q / (r * r))
        return k1 > 1e-12 ? k0 * (k0 - 1) / k1 : -r.min()
    }

    /// A rod from `a` to `b` whose radius goes from `ra` to `rb`.
    @inline(__always) static func capsule(_ p: V, _ a: V, _ b: V, _ ra: Float, _ rb: Float) -> Float {
        let pa = p - a, ba = b - a
        let h = simd_clamp(simd_dot(pa, ba) / simd_dot(ba, ba), 0, 1)
        return simd_length(pa - ba * h) - (ra + (rb - ra) * h)
    }

    @inline(__always) static func smin(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }

    @inline(__always) static func smax(_ a: Float, _ b: Float, _ k: Float) -> Float { -smin(-a, -b, k) }

    @inline(__always) static func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = simd_clamp((x - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    @inline(__always) static func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: (x &* 73856093) ^ (y &* 19349663) ^ (z &* 83492791))
        h = (h ^ (h >> 13)) &* 0x5bd1e995
        h ^= h >> 15
        return Float(h & 0xffffff) / Float(0xffffff)
    }

    /// Smooth value noise in -1...1.
    static func noise(_ p: V) -> Float {
        let f = p.rounded(.down), t = p - f
        let s = t * t * (3 - 2 * t)
        let x = Int32(f.x), y = Int32(f.y), z = Int32(f.z)
        func h(_ i: Int32, _ j: Int32, _ k: Int32) -> Float { hash(x &+ i, y &+ j, z &+ k) }
        let x00 = h(0, 0, 0) + (h(1, 0, 0) - h(0, 0, 0)) * s.x
        let x10 = h(0, 1, 0) + (h(1, 1, 0) - h(0, 1, 0)) * s.x
        let x01 = h(0, 0, 1) + (h(1, 0, 1) - h(0, 0, 1)) * s.x
        let x11 = h(0, 1, 1) + (h(1, 1, 1) - h(0, 1, 1)) * s.x
        let y0 = x00 + (x10 - x00) * s.y, y1 = x01 + (x11 - x01) * s.y
        return (y0 + (y1 - y0) * s.z) * 2 - 1
    }

    @inline(__always) static func gradient(_ p: V, _ e: Float, _ f: (V) -> Float) -> V {
        V(f(p + V(e, 0, 0)) - f(p - V(e, 0, 0)),
          f(p + V(0, e, 0)) - f(p - V(0, e, 0)),
          f(p + V(0, 0, e)) - f(p - V(0, 0, e)))
    }

    /// Value and gradient from four taps on a tetrahedron (the value is the
    /// taps' mean, close enough for a Newton step).
    @inline(__always) static func tetra(_ p: V, _ e: Float, _ f: (V) -> Float) -> (Float, V) {
        let a = f(p + V(e, -e, -e)), b = f(p + V(-e, -e, e)), c = f(p + V(-e, e, -e)), d = f(p + V(e, e, e))
        let g = V(a - b - c + d, -a - b + c + d, -a + b - c + d) / (4 * e)
        return ((a + b + c + d) / 4, g)
    }

    /// Pulls `p` onto the zero surface; returns the point and outward normal.
    static func project(_ p: V, _ f: (V) -> Float, steps: Int = 6) -> (V, V) {
        var q = p
        var g = V(0, 1, 0)
        for _ in 0..<steps {
            g = gradient(q, 1e-4, f)
            let l2 = simd_length_squared(g)
            guard l2 > 1e-14 else { break }
            q -= g * (f(q) * 2e-4 / l2)
        }
        return (q, simd_normalize(gradient(q, 1e-4, f)))
    }

    struct Surface {
        var pos: [V]
        var nrm: [V]
        var idx: [UInt32]
    }

    /// Surface nets over a regular grid, with vertices snapped onto the
    /// surface and normals from the field's gradient, so shading is smooth.
    static func mesh(from lo: V, to hi: V, cell: Float, _ f: (V) -> Float) -> Surface {
        let n = SIMD3<Int>(((hi - lo) / cell).rounded(.up)) &+ 1
        let nx = n.x, ny = n.y, nz = n.z
        var v = [Float](repeating: 1, count: nx * ny * nz)
        v.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            withoutActuallyEscaping(f) { f in
                DispatchQueue.concurrentPerform(iterations: nz) { k in
                    for j in 0..<ny {
                        let row = (k * ny + j) * nx
                        for i in 0..<nx {
                            base[row + i] = f(lo + V(Float(i), Float(j), Float(k)) * cell)
                        }
                    }
                }
            }
        }
        @inline(__always) func at(_ i: Int, _ j: Int, _ k: Int) -> Float { v[(k * ny + j) * nx + i] }

        let cx = nx - 1, cy = ny - 1, cz = nz - 1
        var cellVert = [Int32](repeating: -1, count: cx * cy * cz)
        var pos: [V] = []
        pos.reserveCapacity(cx * cy * 2)
        let corners: [V] = (0..<8).map { V(Float($0 & 1), Float(($0 >> 1) & 1), Float(($0 >> 2) & 1)) }
        let edges: [(Int, Int)] = [(0, 1), (2, 3), (4, 5), (6, 7), (0, 2), (1, 3), (4, 6), (5, 7), (0, 4), (1, 5), (2, 6), (3, 7)]
        let sy = nx, sz = nx * ny
        v.withUnsafeBufferPointer { vb in
            let vp = vb.baseAddress!
            var c = (Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0), Float(0))
            for k in 0..<cz {
                for j in 0..<cy {
                    let row = (k * ny + j) * nx
                    for i in 0..<cx {
                        let b = row + i
                        let s0 = vp[b] < 0
                        if (vp[b + 1] < 0) == s0 && (vp[b + sy] < 0) == s0 && (vp[b + sy + 1] < 0) == s0
                            && (vp[b + sz] < 0) == s0 && (vp[b + sz + 1] < 0) == s0
                            && (vp[b + sz + sy] < 0) == s0 && (vp[b + sz + sy + 1] < 0) == s0 { continue }
                        c = (vp[b], vp[b + 1], vp[b + sy], vp[b + sy + 1], vp[b + sz], vp[b + sz + 1], vp[b + sz + sy], vp[b + sz + sy + 1])
                        var sum = V.zero, count: Float = 0
                        withUnsafeBytes(of: &c) { raw in
                            let cv = raw.bindMemory(to: Float.self)
                            for (a, e) in edges where (cv[a] < 0) != (cv[e] < 0) {
                                let t = cv[a] / (cv[a] - cv[e])
                                sum += corners[a] + (corners[e] - corners[a]) * t
                                count += 1
                            }
                        }
                        cellVert[(k * cy + j) * cx + i] = Int32(pos.count)
                        pos.append(lo + (V(Float(i), Float(j), Float(k)) + sum / count) * cell)
                    }
                }
            }
        }
        @inline(__always) func cv(_ i: Int, _ j: Int, _ k: Int) -> UInt32 { UInt32(cellVert[(k * cy + j) * cx + i]) }
        var idx: [UInt32] = []
        idx.reserveCapacity(pos.count * 6)
        @inline(__always) func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, _ flip: Bool) {
            if flip {
                idx.append(a); idx.append(c); idx.append(b); idx.append(a); idx.append(d); idx.append(c)
            } else {
                idx.append(a); idx.append(b); idx.append(c); idx.append(a); idx.append(c); idx.append(d)
            }
        }
        for k in 1..<(nz - 1) {
            for j in 1..<(ny - 1) {
                for i in 1..<(nx - 1) {
                    let a = at(i, j, k) < 0
                    if a != (at(i + 1, j, k) < 0) {
                        quad(cv(i, j - 1, k - 1), cv(i, j, k - 1), cv(i, j, k), cv(i, j - 1, k), !a)
                    }
                    if a != (at(i, j + 1, k) < 0) {
                        quad(cv(i - 1, j, k - 1), cv(i - 1, j, k), cv(i, j, k), cv(i, j, k - 1), !a)
                    }
                    if a != (at(i, j, k + 1) < 0) {
                        quad(cv(i - 1, j - 1, k), cv(i, j - 1, k), cv(i, j, k), cv(i - 1, j, k), !a)
                    }
                }
            }
        }

        // Snap onto the surface and take the gradient as the normal.
        var nrm = [V](repeating: [0, 1, 0], count: pos.count)
        let e = cell * 0.25
        pos.withUnsafeMutableBufferPointer { pb in
            nrm.withUnsafeMutableBufferPointer { nb in
                let pp = pb.baseAddress!, np = nb.baseAddress!, total = pb.count
                let chunks = max(1, min(16, total / 256))
                withoutActuallyEscaping(f) { f in
                    DispatchQueue.concurrentPerform(iterations: chunks) { ch in
                        for i in stride(from: ch, to: total, by: chunks) {
                            var p = pp[i]
                            let start = p
                            var (d, g) = tetra(p, e, f)
                            if simd_length_squared(g) > 1e-14 {
                                p -= g * (d / simd_length_squared(g))
                                if simd_distance(p, start) > cell { p = start }
                                (d, g) = tetra(p, e, f)
                            }
                            pp[i] = p
                            np[i] = simd_length_squared(g) > 1e-14 ? simd_normalize(g) : [0, 1, 0]
                        }
                    }
                }
            }
        }
        Mesh.orient(&idx, pos, normals: nrm)
        return Surface(pos: pos, nrm: nrm, idx: idx)
    }
}

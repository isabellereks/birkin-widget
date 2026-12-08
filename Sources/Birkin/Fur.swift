import AppKit
import SceneKit
import simd

/// Shell fur: the mesh drawn several times, each copy pushed out along its
/// normals on the GPU, with fibres cut out of each layer by a noise test.
/// The copies are baked into one geometry (one draw call); the shell index
/// and the local pile height ride in the vertex colour's alpha.
enum Fur {
    /// A surface ready for fur: per-vertex tint and pile height (0...1).
    struct Pelt {
        var pos: [SIMD3<Float>]
        var nrm: [SIMD3<Float>]
        var tint: [SIMD3<Float>]
        var pile: [Float]
        var idx: [UInt32]
    }

    /// The baked shells; build once, then `geometry()` per charm is cheap.
    final class Shells {
        let sources: [SCNGeometrySource]
        let element: SCNGeometryElement
        let count: Int

        init(_ p: Pelt, shells: Int) {
            count = shells
            let n = p.pos.count
            var pos: [SIMD3<Float>] = [], nrm: [SIMD3<Float>] = [], col: [SIMD4<Float>] = [], uv: [SIMD2<Float>] = []
            pos.reserveCapacity(n * (shells + 1))
            nrm.reserveCapacity(n * (shells + 1))
            col.reserveCapacity(n * (shells + 1))
            // A simple spherical UV for the scanned fabric under the pile.
            let base = p.pos.indices.map { i -> SIMD2<Float> in
                let q = p.pos[i]
                return [atan2(q.x, q.z) * 0.02 + 0.5, q.y * 0.6]
            }
            for s in 0...shells {
                pos += p.pos
                nrm += p.nrm
                uv += base
                for i in 0..<n {
                    // Integer part: shell; fraction: pile height.
                    col.append(SIMD4(p.tint[i], Float(s) + min(max(p.pile[i], 0), 0.999)))
                }
            }
            var idx: [UInt32] = []
            idx.reserveCapacity(p.idx.count * (shells + 1))
            for s in 0...shells {
                let o = UInt32(s * n)
                idx += p.idx.map { $0 + o }
            }
            let s3 = MemoryLayout<SIMD3<Float>>.stride
            sources = [
                SCNGeometrySource(data: pos.withUnsafeBytes { Data($0) }, semantic: .vertex, vectorCount: pos.count,
                                  usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: s3),
                SCNGeometrySource(data: nrm.withUnsafeBytes { Data($0) }, semantic: .normal, vectorCount: nrm.count,
                                  usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: s3),
                SCNGeometrySource(data: col.withUnsafeBytes { Data($0) }, semantic: .color, vectorCount: col.count,
                                  usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4, dataOffset: 0,
                                  dataStride: MemoryLayout<SIMD4<Float>>.stride),
                SCNGeometrySource(data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count,
                                  usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0,
                                  dataStride: MemoryLayout<SIMD2<Float>>.stride),
            ]
            element = SCNGeometryElement(indices: idx, primitiveType: .triangles)
        }

        /// Built once; every keychain gets a copy, which shares the uploaded
        /// GPU mesh (a few hundred thousand triangles) instead of sending it
        /// again each time the keychain is chosen.
        private var base: SCNGeometry?

        func geometry(_ material: SCNMaterial) -> SCNGeometry {
            let shared = base ?? SCNGeometry(sources: sources, elements: [element])
            base = shared
            // swiftlint:disable:next force_cast
            let g = shared.copy() as! SCNGeometry
            g.materials = [material]
            return g
        }
    }

    struct Style {
        /// Full pile height, in the mesh's units.
        var length: Float
        /// Fibre (tuft) spacing, in the mesh's units.
        var fibre: Float
        /// Nap direction and how far the tips lean along it (fraction of length).
        var comb: SIMD3<Float> = [0, -1, 0]
        var lean: Float = 0.35
        /// Root shading: colour multiplier at the base of the pile.
        var root: Float = 0.42
        /// Rim sheen strength.
        var sheen: Float = 0.35
        /// Fibre thickness (0...1 of the tuft cell).
        var thickness: Float = 0.5
    }

    /// Turns `m` into a fur material for shells baked with `shells` layers.
    static func apply(_ style: Style, shells: Int, to m: SCNMaterial) {
        m.shaderModifiers = [.geometry: geometryModifier, .surface: surfaceModifier]
        m.setValue(NSNumber(value: style.length), forKey: "furLength")
        m.setValue(NSNumber(value: 1 / style.fibre), forKey: "furDensity")
        m.setValue(NSNumber(value: Float(shells)), forKey: "furShells")
        m.setValue(SCNVector3(style.comb * style.lean), forKey: "furComb")
        m.setValue(NSNumber(value: style.root), forKey: "furRoot")
        m.setValue(NSNumber(value: style.sheen), forKey: "furSheen")
        m.setValue(NSNumber(value: style.thickness), forKey: "furThickness")
    }

    static func material(_ style: Style, shells: Int) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = NSColor.white
        m.roughness.contents = NSNumber(value: 0.85)
        m.metalness.contents = NSNumber(value: 0)
        apply(style, shells: shells, to: m)
        return m
    }

    private static let geometryModifier = """
    #pragma arguments
    float furLength;
    float furShells;
    float3 furComb;
    #pragma varyings
    float3 furBase;
    float furT;
    float furPile;
    #pragma body
    float code = _geometry.color.a;
    float shell = floor(code + 0.0001);
    float pile = code - shell;
    float t = shell / furShells;
    out.furBase = _geometry.position.xyz;
    out.furT = t;
    out.furPile = pile;
    _geometry.color.a = 1.0;
    float3 dir = _geometry.normal + furComb * t;
    _geometry.position.xyz += dir * (furLength * pile * t);
    """

    private static let surfaceModifier = """
    float furHash(float3 c) { return fract(sin(dot(c, float3(12.9898, 78.233, 37.719))) * 43758.5453); }

    #pragma arguments
    float furDensity;
    float furRoot;
    float furSheen;
    float furThickness;
    #pragma varyings
    float3 furBase;
    float furT;
    float furPile;
    #pragma body
    float t = in.furT;
    float3 p = in.furBase * furDensity;
    // When fibres shrink below a pixel, fatten them and flatten the root
    // shading, so the pile reads as soft nap instead of sparkling noise.
    float lod = saturate(length(fwidth(p)) * 1.2 - 0.35);
    if (t > 0.0001) {
        float keep = 0.0;
        for (int l = 0; l < 3; l++) {
            float3 q = p * (1.0 + 0.31 * float(l)) + float(l) * float3(0.37, 0.71, 0.13);
            float3 c = floor(q);
            float3 f = q - c;
            float h = furHash(c);
            float3 o = float3(furHash(c + 1.3), furHash(c + 2.9), furHash(c + 5.7)) * 0.6 + 0.2;
            float tall = 0.35 + 0.65 * h;
            float r = furThickness * (1.0 + 0.45 * lod) * (1.0 - t / tall);
            if (t < tall && length(f - o) < r) { keep = 1.0; }
        }
        if (keep < 0.5 || in.furPile < 0.02) { discard_fragment(); }
    }
    float shade = mix(mix(furRoot, 1.0, pow(t, 0.7)), mix(furRoot, 1.0, 0.8), lod * 0.75);
    _surface.diffuse.rgb *= shade;
    _surface.ambientOcclusion *= mix(0.6, 1.0, t);
    float rim = pow(1.0 - saturate(dot(_surface.normal, _surface.view)), 3.0);
    _surface.emission.rgb += _surface.diffuse.rgb * rim * furSheen * (0.3 + 0.7 * t);
    """
}

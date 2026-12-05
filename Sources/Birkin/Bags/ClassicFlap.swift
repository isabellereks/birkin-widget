import SceneKit
import simd

/// Classic flap bag, medium (25.5 × 15.5 × 6.5 cm).
/// Placeholder body for now: a plain lofted shape at the real size.
@MainActor
final class ClassicFlap: BagDesign {
    let hangTop: Float = 1.0
    let displayScale: Float = 1.2
    let mouthY: Float = 0.517
    let dropStartY: Float = 1.2

    private var blended: [BlendedMesh] = []

    func build(_ kit: BagKit) {
        let sections = [0, 0.03, 0.5, 1].map { (f: Float) -> Mesh.Section in
            Mesh.Section(y: f * 0.517, w: 0.85 * (f == 0 ? 0.96 : 1), d: 0.217 * (f == 0 ? 0.9 : 1), n: 6)
        }
        let body = BlendedMesh(Mesh.bagBodyMesh(sections, segments: 128, inset: 0.02, liningFrom: 0.517 * 0.6),
                               Mesh.bagBodyMesh(sections, segments: 128, inset: 0.02, liningFrom: 0.517 * 0.6),
                               materials: [kit.leather, kit.interior])
        kit.root.addChildNode(body.node)
        blended.append(body)
    }

    func pose(_ pose: BagPose) {
        for mesh in blended { mesh.set(pose.open, full: pose.full) }
    }
}

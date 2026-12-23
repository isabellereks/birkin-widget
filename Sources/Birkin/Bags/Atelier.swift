import SceneKit
import CoreText

/// Small fittings built at bag scale. Curves stay in local coordinates so
/// moving a clasp or pendant never requires retessellating it.
enum Atelier {
    typealias Point = SIMD3<Float>

    @discardableResult
    static func add(_ geometry: SCNGeometry, _ material: SCNMaterial, to parent: SCNNode,
                    at position: Point = .zero) -> SCNNode {
        geometry.materials = [material]
        let node = SCNNode(geometry: geometry)
        node.simdPosition = position
        parent.addChildNode(node)
        return node
    }

    static func oval(_ centre: Point, _ rx: Float, _ ry: Float, wire: Float, exponent: Float = 1) -> RawMesh {
        let path: [Point] = (0...36).map { i in
            let angle = Float(i) * .pi / 18
            return centre + Point(rx * spow(cos(angle), exponent), ry * spow(sin(angle), exponent), 0)
        }
        return Mesh.tubeMesh(path, radius: wire, sides: 10)
    }

    /// A padded tongue with a round toe. The clasp origin is the snap centre,
    /// so the entire piece can move with the end of its flap.
    static func tongue(width: Float, above: Float, below: Float, thickness: Float, flare: Float) -> SCNGeometry {
        let radius = width * 0.46
        let sections: [Mesh.Section] = (0...32).map { i in
            let u = Float(i) / 32
            let y = -below + (above + below) * u * u
            let d = max(0, 1 - (y + below) / radius)
            let toe = sqrt(max(0.002, 1 - d * d))
            let shoulder = flare * smoothstep(above * 0.4, above, y)
            return .init(y: y, w: width * toe + shoulder, d: thickness * pow(toe, 0.45), n: 3.2)
        }
        return Mesh.loft(sections, segments: 48)
    }

    static func relief(_ path: NSBezierPath, depth: CGFloat, bevel: CGFloat) -> SCNShape {
        path.flatness = 0.0003
        let shape = SCNShape(path: path, extrusionDepth: depth)
        shape.chamferRadius = bevel
        return shape
    }

    /// Use the outline alone. Core Text also works on the rig builder's background queue.
    static func initial(_ letter: Character, height: CGFloat, depth: CGFloat) -> SCNShape {
        let font = CTFontCreateWithName("TimesNewRomanPS-BoldMT" as CFString, 100, nil)
        var code = String(letter).utf16.first!
        var glyph = CGGlyph()
        CTFontGetGlyphsForCharacters(font, &code, &glyph, 1)
        let outline = CTFontCreatePathForGlyph(font, glyph, nil)!
        let b = outline.boundingBoxOfPath
        let scale = height / b.height
        let path = NSBezierPath()
        outline.applyWithBlock { element in
            func point(_ index: Int) -> CGPoint {
                let p = element.pointee.points[index]
                return CGPoint(x: (p.x - b.midX) * scale, y: (p.y - b.midY) * scale)
            }
            switch element.pointee.type {
            case .moveToPoint: path.move(to: point(0))
            case .addLineToPoint: path.line(to: point(0))
            case .addCurveToPoint: path.curve(to: point(2), controlPoint1: point(0), controlPoint2: point(1))
            case .addQuadCurveToPoint:
                func control(_ p: CGPoint) -> CGPoint {
                    CGPoint(x: (p.x + 2 * point(0).x) / 3, y: (p.y + 2 * point(0).y) / 3)
                }
                path.curve(to: point(1), controlPoint1: control(path.currentPoint), controlPoint2: control(point(1)))
            case .closeSubpath: path.close()
            @unknown default: break
            }
        }
        return relief(path, depth: depth, bevel: min(depth * 0.16, height * 0.014))
    }
}

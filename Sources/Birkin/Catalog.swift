import AppKit

/// A Birkin colourway. Names follow Hermès colour names.
/// A personal adjustment of a colour: hue turned a little either way, and
/// how vivid it is.
struct Tint: Equatable {
    var hue = 0.0        // -0.5...0.5 of the colour wheel
    var intensity = 1.0  // 0 (grey)...1.6 (extra vivid)
    static let none = Tint()

    func apply(to color: NSColor) -> NSColor {
        guard self != .none, let c = color.usingColorSpace(.sRGB) else { return color }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        var nh = h + CGFloat(hue)
        nh -= floor(nh)
        let ns = min(1, s * CGFloat(intensity))
        return NSColor(colorSpace: .sRGB, hue: nh, saturation: ns, brightness: b, alpha: a)
    }
}

struct Leather: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: UInt32

    var color: NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Hermès' core Birkin colours, by family: neutrals dark to light,
    /// then earth tones, greens and blues, then reds through to pinks.
    static let all: [Leather] = [
        Leather(id: "noir", name: "Noir", hex: 0x1B1A1A),
        Leather(id: "etain", name: "Étain", hex: 0x77726B),
        Leather(id: "etoupe", name: "Etoupe", hex: 0x8C7E73),
        Leather(id: "gris-tourterelle", name: "Gris Tourterelle", hex: 0xA59E95),
        Leather(id: "trench", name: "Trench", hex: 0xC7B69B),
        Leather(id: "craie", name: "Craie", hex: 0xEAE4D6),
        Leather(id: "nata", name: "Nata", hex: 0xF2ECDF),

        Leather(id: "chocolat", name: "Chocolat", hex: 0x4A2E22),
        Leather(id: "gold", name: "Gold", hex: 0xA9703C),
        Leather(id: "biscuit", name: "Biscuit", hex: 0xD2B48D),
        Leather(id: "vert-cypres", name: "Vert Cyprès", hex: 0x2E3D33),
        Leather(id: "vert-criquet", name: "Vert Criquet", hex: 0x7FAD49),
        Leather(id: "bleu-nuit", name: "Bleu Nuit", hex: 0x222A41),
        Leather(id: "bleu-royal", name: "Bleu Royal", hex: 0x2B4C9E),

        Leather(id: "bleu-jean", name: "Bleu Jean", hex: 0x7C9AC0),
        Leather(id: "rouge-h", name: "Rouge H", hex: 0x6B2026),
        Leather(id: "rouge-casaque", name: "Rouge Casaque", hex: 0xC3202E),
        Leather(id: "orange", name: "Orange", hex: 0xE66A2C),
        Leather(id: "rose-shocking", name: "Rose Shocking", hex: 0xE2509A),
        Leather(id: "rose-confetti", name: "Rose Confetti", hex: 0xF0A2B8),
        Leather(id: "rose-sakura", name: "Rose Sakura", hex: 0xF2CBD0),
    ]

    static let `default` = all.first { $0.id == "rose-sakura" }!


    static func with(id: String?) -> Leather {
        all.first { $0.id == id } ?? .default
    }
}

/// Leather finish. Each has its own procedural grain and sheen.
enum LeatherTexture: String, CaseIterable, Identifiable {
    case togo, epsom, clemence, swift, chevre, box, croc, alligator, ostrich

    var id: String { rawValue }

    var name: String {
        switch self {
        case .togo: "Togo"
        case .epsom: "Epsom"
        case .clemence: "Clemence"
        case .swift: "Swift"
        case .chevre: "Chèvre"
        case .box: "Box"
        case .croc: "Porosus"
        case .alligator: "Alligator"
        case .ostrich: "Ostrich"
        }
    }

    var subtitle: String {
        switch self {
        case .togo: "Pebbled"
        case .epsom: "Embossed"
        case .clemence: "Soft grain"
        case .swift: "Smooth"
        case .chevre: "Goatskin"
        case .box: "Glazed"
        case .croc: "Shiny crocodile"
        case .alligator: "Matte alligator"
        case .ostrich: "Quill bumps"
        }
    }

    var roughness: CGFloat {
        switch self {
        case .togo: 0.84
        case .epsom: 0.72
        case .clemence: 0.88
        case .swift: 0.62
        case .chevre: 0.66
        case .box: 0.36
        case .croc: 0.3
        case .alligator: 0.6
        case .ostrich: 0.74
        }
    }

    var clearCoat: CGFloat {
        switch self {
        case .box: 0.5
        case .croc: 0.55
        case .alligator: 0.08
        case .swift: 0.08
        default: 0
        }
    }

    /// The scanned grain this leather uses (Resources/Leather, credits in
    /// LEATHER-CREDITS.md) and how many scene units (30 cm) one tile spans.
    var scan: (name: String, span: CGFloat)? {
        switch self {
        case .togo: ("togo", 1)               // ambientCG Leather033C, ~30 cm
        case .clemence: ("clemence", 2)       // Poly Haven leather_red_02, 60 cm
        case .epsom: ("epsom", 1)             // Poly Haven leather_white, 30 cm
        case .swift, .box: ("smooth", 0.375)  // Poly Haven leather_red_03, 11.25 cm crop
        // ambientCG Leather037: no recorded size; scaled so its cells come out
        // at goat-grain size (~2 mm).
        case .chevre: ("chevre", 0.4)
        default: nil
        }
    }

    var normalIntensity: CGFloat {
        if Textures.usesScan(self) {
            // Scans are stored at one common slope; this is each leather's relief.
            switch self {
            case .togo: return 1
            case .clemence: return 0.3
            case .epsom: return 0.6
            case .swift: return 0.35
            case .box: return 0.2
            case .chevre: return 1
            default: break
            }
        }
        return switch self {
        case .togo: 0.62
        case .epsom: 0.3
        case .clemence: 0.34
        case .swift: 0.12
        case .chevre: 0.4
        case .box: 0.04
        case .croc: 0.55
        case .alligator: 0.8
        case .ostrich: 0.45
        }
    }

    /// Texture repeats per scene unit.
    var tiling: CGFloat {
        if Textures.usesScan(self), let scan { return 1 / scan.span }
        return switch self {
        case .croc: 2.6
        case .alligator: 1.9
        case .ostrich: 2.2
        case .clemence: 4.5
        case .togo: 6.5
        default: 8
        }
    }
}

/// Hardware finishes Hermès offers.
enum Hardware: String, CaseIterable, Identifiable {
    case gold, brushedGold, roseGold, permabrass, palladium, brushedPalladium, ruthenium, black

    var id: String { rawValue }

    var name: String {
        switch self {
        case .gold: "Gold"
        case .brushedGold: "Brushed Gold"
        case .roseGold: "Rose Gold"
        case .permabrass: "Permabrass"
        case .palladium: "Palladium"
        case .brushedPalladium: "Brushed Palladium"
        case .ruthenium: "Ruthenium"
        case .black: "So Black"
        }
    }

    var color: NSColor {
        switch self {
        case .gold: NSColor(srgbRed: 1.0, green: 0.80, blue: 0.47, alpha: 1)
        case .brushedGold: NSColor(srgbRed: 0.95, green: 0.78, blue: 0.5, alpha: 1)
        case .roseGold: NSColor(srgbRed: 0.96, green: 0.72, blue: 0.62, alpha: 1)
        case .permabrass: NSColor(srgbRed: 0.86, green: 0.72, blue: 0.48, alpha: 1)
        case .palladium: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.88, alpha: 1)
        case .brushedPalladium: NSColor(srgbRed: 0.8, green: 0.8, blue: 0.82, alpha: 1)
        case .ruthenium: NSColor(srgbRed: 0.36, green: 0.36, blue: 0.38, alpha: 1)
        case .black: NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1)
        }
    }

    /// Polished finishes are mirror-like; brushed ones satin; So Black matte.
    var roughness: CGFloat {
        switch self {
        case .gold, .palladium, .roseGold: 0.18
        case .permabrass, .ruthenium: 0.28
        case .brushedGold, .brushedPalladium: 0.46
        case .black: 0.55
        }
    }
}

/// Thread colour for the saddle stitching.
enum Stitching: String, CaseIterable, Identifiable {
    case toneOnTone, craie, noir, gold

    var id: String { rawValue }

    var name: String {
        switch self {
        case .toneOnTone: "Tone on tone"
        case .craie: "Craie contrast"
        case .noir: "Noir contrast"
        case .gold: "Gold thread"
        }
    }

    func color(on leather: NSColor) -> NSColor {
        switch self {
        case .toneOnTone: leather.blended(withFraction: 0.38, of: .white) ?? leather
        case .craie: NSColor(srgbRed: 0.95, green: 0.93, blue: 0.88, alpha: 1)
        case .noir: NSColor(srgbRed: 0.13, green: 0.12, blue: 0.12, alpha: 1)
        case .gold: NSColor(srgbRed: 0.83, green: 0.66, blue: 0.36, alpha: 1)
        }
    }
}

/// The bag can be resized freely between these scales (1 = default).
enum BagScale {
    static let range: ClosedRange<Double> = 0.45...2.2
    static let `default` = 1.0

    static func clamp(_ value: Double) -> Double {
        min(range.upperBound, max(range.lowerBound, value))
    }
}

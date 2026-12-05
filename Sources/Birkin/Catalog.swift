import AppKit

/// A Birkin colourway. Names follow Hermès colour names.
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

    /// Hermès' core Birkin colours, neutrals first.
    static let all: [Leather] = [
        Leather(id: "noir", name: "Noir", hex: 0x1B1A1A),
        Leather(id: "gold", name: "Gold", hex: 0xA9703C),
        Leather(id: "etoupe", name: "Etoupe", hex: 0x8C7E73),
        Leather(id: "etain", name: "Étain", hex: 0x77726B),
        Leather(id: "gris-tourterelle", name: "Gris Tourterelle", hex: 0xA59E95),
        Leather(id: "craie", name: "Craie", hex: 0xEAE4D6),
        Leather(id: "nata", name: "Nata", hex: 0xF2ECDF),
        Leather(id: "biscuit", name: "Biscuit", hex: 0xD2B48D),
        Leather(id: "trench", name: "Trench", hex: 0xC7B69B),
        Leather(id: "chocolat", name: "Chocolat", hex: 0x4A2E22),
        Leather(id: "bleu-nuit", name: "Bleu Nuit", hex: 0x222A41),
        Leather(id: "bleu-jean", name: "Bleu Jean", hex: 0x7C9AC0),
        Leather(id: "bleu-royal", name: "Bleu Royal", hex: 0x2B4C9E),
        Leather(id: "vert-cypres", name: "Vert Cyprès", hex: 0x2E3D33),
        Leather(id: "rouge-h", name: "Rouge H", hex: 0x6B2026),
        Leather(id: "rouge-casaque", name: "Rouge Casaque", hex: 0xC3202E),
        Leather(id: "orange", name: "Orange", hex: 0xE66A2C),
        Leather(id: "vert-criquet", name: "Vert Criquet", hex: 0x7FAD49),
        Leather(id: "rose-sakura", name: "Rose Sakura", hex: 0xF2CBD0),
        Leather(id: "rose-confetti", name: "Rose Confetti", hex: 0xF0A2B8),
        Leather(id: "rose-shocking", name: "Rose Shocking", hex: 0xE2509A),
    ]

    static let `default` = all.first { $0.id == "rose-sakura" }!


    static func with(id: String?) -> Leather {
        all.first { $0.id == id } ?? .default
    }
}

/// Leather finish. Each has its own procedural grain and sheen.
enum LeatherTexture: String, CaseIterable, Identifiable {
    case togo, epsom, clemence, swift, chevre, box, croc, ostrich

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
        case .ostrich: "Quill bumps"
        }
    }

    var roughness: CGFloat {
        switch self {
        case .togo: 0.66
        case .epsom: 0.5
        case .clemence: 0.66
        case .swift: 0.42
        case .chevre: 0.4
        case .box: 0.22
        case .croc: 0.16
        case .ostrich: 0.55
        }
    }

    var clearCoat: CGFloat {
        switch self {
        case .box: 0.9
        case .croc: 1.0
        case .swift: 0.25
        case .chevre: 0.2
        default: 0
        }
    }

    var normalIntensity: CGFloat {
        switch self {
        case .togo: 0.26
        case .epsom: 0.3
        case .clemence: 0.34
        case .swift: 0.12
        case .chevre: 0.4
        case .box: 0.04
        case .croc: 0.75
        case .ostrich: 0.45
        }
    }

    /// Texture repeats per scene unit.
    var tiling: CGFloat {
        switch self {
        case .croc: 2.3
        case .ostrich: 2.2
        case .clemence: 4.5
        default: 8
        }
    }
}

enum Hardware: String, CaseIterable, Identifiable {
    case gold, palladium

    var id: String { rawValue }
    var name: String { self == .gold ? "Gold" : "Palladium" }

    var color: NSColor {
        switch self {
        case .gold: NSColor(srgbRed: 1.0, green: 0.80, blue: 0.47, alpha: 1)
        case .palladium: NSColor(srgbRed: 0.86, green: 0.86, blue: 0.88, alpha: 1)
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

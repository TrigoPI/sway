import SwiftUI
import SwayEngine

/// A theme as the gallery shows it: native or web, with what is said about it.
enum GalleryItem: Identifiable, Hashable {
    case native(ThemeKind)
    case web(WebTheme)

    init(_ aesthetic: Aesthetic) {
        switch aesthetic {
        case .native(let kind): self = .native(kind)
        case .web(let theme): self = .web(theme)
        }
    }

    var id: String {
        switch self {
        case .native(let kind): "native:\(kind.rawValue)"
        case .web(let theme): "web:\(theme.id)"
        }
    }

    var aesthetic: Aesthetic {
        switch self {
        case .native(let kind): .native(kind)
        case .web(let theme): .web(theme)
        }
    }

    var previewKey: ThemePreviews.Key { ThemePreviews.Key(aesthetic) }

    var title: String {
        switch self {
        case .native(let kind): kind.title
        case .web(let theme): theme.name
        }
    }

    var blurb: String {
        switch self {
        case .native(let kind): kind.blurb
        case .web(let theme):
            "A web theme" + (theme.author.map { " by \($0)" } ?? "") + ": a page in its own folder, offline, that reads only its own files."
        }
    }

    /// Short words on what the theme does, the first shown on its card.
    var tags: [String] {
        switch self {
        case .native(let kind): kind.tags
        case .web(let theme): ["Web"] + (theme.author.map { ["By \($0)"] } ?? [])
        }
    }

    /// The colour a card shows while its picture is taken.
    var placeholder: Color {
        switch self {
        case .native(let kind): kind.placeholder
        case .web: Color.secondary.opacity(0.2)
        }
    }

    static func == (lhs: GalleryItem, rhs: GalleryItem) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension WebTheme: Hashable {
    func hash(into hasher: inout Hasher) { hasher.combine(page) }
}

extension ThemeKind {
    var blurb: String {
        switch self {
        case .dots:
            "A calm field of dots that drift, part around your mouse and flow around your icons."
        case .monstera:
            "Big tropical leaves reach in from the edges of the screen, sway in the breeze and bend out of your way."
        case .water:
            "A turquoise lagoon: caustics on the sand, ripples under your mouse, islands with palm trees under your icons, and fish."
        case .pond:
            "A koi pond in pixel art, with lily pads, reeds and tufts of grass around each icon."
        case .space:
            "Deep space in pixel art: a slowly turning galaxy, twinkling stars, shooting stars, a moon around each icon, and a sky that bends around your mouse."
        case .forest:
            "An enchanted forest at night: fireflies, glowing plants that flare when brushed, and butterflies circling your icons."
        case .meadow:
            "A sunny meadow that follows your weather and the time of day: rain, snow and storms, rainbows, birds, and stars at night."
        case .ocean:
            "The open sea from below: schools of fish that scatter from your mouse, swaying kelp, passing sharks, and glowing life at night."
        case .mountains:
            "A pastel mountain range fading into the distance, mist drifting in its valleys, under the sky of your time of day."
        case .aurora:
            "Northern lights waving over a still lake at night, firs on the shore, shooting stars, and rings in the water under your mouse."
        case .zenGarden:
            "Raked sand seen from above, a clear stream, your icons on patches of grass, plants that bend and a groove where your mouse passes, and maple leaves falling now and then."
        }
    }

    var tags: [String] {
        switch self {
        case .dots: ["Minimal", "Mouse"]
        case .monstera: ["Lush", "Mouse"]
        case .water: ["Ripples", "Mouse"]
        case .pond: ["Pixel art", "Koi"]
        case .space: ["Pixel art", "Night sky"]
        case .forest: ["Pixel art", "Night"]
        case .meadow: ["Pixel art", "Real weather", "Day and night"]
        case .ocean: ["Pixel art", "Day and night", "Fish"]
        case .mountains: ["Calm", "Day and night", "Mist"]
        case .aurora: ["Calm", "Night sky", "Mouse"]
        case .zenGarden: ["Calm", "Icons", "Mouse"]
        }
    }

    var placeholder: Color {
        switch self {
        case .dots: Color(red: 0.11, green: 0.12, blue: 0.16)
        case .monstera: Color(red: 0.13, green: 0.30, blue: 0.18)
        case .water: Color(red: 0.25, green: 0.70, blue: 0.75)
        case .pond: Color(red: 0.18, green: 0.40, blue: 0.38)
        case .space: Color(red: 0.06, green: 0.05, blue: 0.16)
        case .forest: Color(red: 0.04, green: 0.12, blue: 0.12)
        case .meadow: Color(red: 0.55, green: 0.78, blue: 0.92)
        case .ocean: Color(red: 0.05, green: 0.25, blue: 0.45)
        case .mountains: Color(red: 0.55, green: 0.62, blue: 0.82)
        case .aurora: Color(red: 0.04, green: 0.14, blue: 0.16)
        case .zenGarden: Color(red: 0.75, green: 0.70, blue: 0.62)
        }
    }
}

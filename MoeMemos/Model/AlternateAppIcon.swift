import SwiftUI

enum AlternateAppIcon: String, CaseIterable, Identifiable, Sendable {
    case `default` = "default"
    case midnight = "AppIconMidnight"
    case espressoGold = "AppIconEspressoGold"
    case matchaHeatmap = "AppIconMatchaHeatmap"
    case retroRainbow = "AppIconRetroRainbow"
    case sakura = "AppIconSakura"
    case blueprint = "AppIconBlueprint"
    case winterHolly = "AppIconWinterHolly"

    var id: String { rawValue }

    var iconName: String? {
        self == .default ? nil : rawValue
    }

    var previewImageName: String {
        switch self {
        case .default: return "AppIconPreviewDefault"
        case .midnight: return "AppIconPreviewMidnight"
        case .espressoGold: return "AppIconPreviewEspressoGold"
        case .matchaHeatmap: return "AppIconPreviewMatchaHeatmap"
        case .retroRainbow: return "AppIconPreviewRetroRainbow"
        case .sakura: return "AppIconPreviewSakura"
        case .blueprint: return "AppIconPreviewBlueprint"
        case .winterHolly: return "AppIconPreviewWinterHolly"
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .default: return "settings.app-icon.default"
        case .midnight: return "settings.app-icon.midnight"
        case .espressoGold: return "settings.app-icon.espresso-gold"
        case .matchaHeatmap: return "settings.app-icon.matcha-heatmap"
        case .retroRainbow: return "settings.app-icon.retro-rainbow"
        case .sakura: return "settings.app-icon.sakura"
        case .blueprint: return "settings.app-icon.blueprint"
        case .winterHolly: return "settings.app-icon.winter-holly"
        }
    }

    var requiresSupport: Bool {
        self != .default
    }

    init(alternateIconName: String?) {
        if let alternateIconName, let matched = Self(rawValue: alternateIconName) {
            self = matched
        } else {
            self = .default
        }
    }
}

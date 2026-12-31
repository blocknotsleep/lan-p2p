import Foundation
import SwiftUI

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case zhHans
    case en

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L10n.currentIsEnglish() ? "Follow System" : "跟随系统"
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }

    var shortBadge: String {
        switch self {
        case .system: return L10n.currentIsEnglish() ? "EN" : "中"
        case .zhHans: return "中"
        case .en: return "EN"
        }
    }
}

/// Centralized reactive localization module for macOS (`Follow System / 简体中文 / English`).
@MainActor
final class L10n: ObservableObject {
    static let shared = L10n()
    nonisolated private static let key = "lanp2p.language"

    @Published var language: AppLanguage {
        didSet {
            UserDefaults.standard.set(language.rawValue, forKey: Self.key)
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.key) ?? ""
        self.language = AppLanguage(rawValue: saved) ?? .system
    }

    nonisolated static func currentIsEnglish() -> Bool {
        let saved = UserDefaults.standard.string(forKey: key) ?? "system"
        if saved == AppLanguage.zhHans.rawValue { return false }
        if saved == AppLanguage.en.rawValue { return true }
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
        return !preferred.hasPrefix("zh")
    }

    var isEnglish: Bool {
        switch language {
        case .zhHans: return false
        case .en: return true
        case .system:
            let preferred = Locale.preferredLanguages.first?.lowercased() ?? "zh"
            return !preferred.hasPrefix("zh")
        }
    }

    func t(_ zh: String, _ en: String) -> String {
        isEnglish ? en : zh
    }
}

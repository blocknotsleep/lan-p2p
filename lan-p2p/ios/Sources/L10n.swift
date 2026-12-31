import Foundation
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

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
}

/// Shared localization module for both `LanP2P` and `LanP2PShare`.
/// Persists in the App Group container so language changes propagate to the Share Extension.
@MainActor
final class L10n: ObservableObject {
    static let shared = L10n()
    nonisolated private static let key = "lanp2p.language"

    private static var store: UserDefaults {
        let group = Bundle.main.object(forInfoDictionaryKey: "LanP2PAppGroup") as? String ?? ""
        if !group.isEmpty, let shared = UserDefaults(suiteName: group) {
            return shared
        }
        return .standard
    }

    @Published var language: AppLanguage {
        didSet {
            Self.store.set(language.rawValue, forKey: Self.key)
        }
    }

    private init() {
        let saved = Self.store.string(forKey: Self.key) ?? ""
        self.language = AppLanguage(rawValue: saved) ?? .system
    }

    nonisolated static func currentIsEnglish() -> Bool {
        let group = Bundle.main.object(forInfoDictionaryKey: "LanP2PAppGroup") as? String ?? ""
        let defaults = (!group.isEmpty ? UserDefaults(suiteName: group) : nil) ?? .standard
        let saved = defaults.string(forKey: key) ?? "system"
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

/// Shared custom self device name persisted in the App Group container.
enum LocalDeviceName {
    private static let key = "lanp2p.selfName"

    private static var store: UserDefaults {
        let group = Bundle.main.object(forInfoDictionaryKey: "LanP2PAppGroup") as? String ?? ""
        if !group.isEmpty, let shared = UserDefaults(suiteName: group) {
            return shared
        }
        return .standard
    }

    static var current: String {
        let saved = store.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !saved.isEmpty { return saved }
        #if os(iOS)
        return UIDevice.current.model
        #else
        return "iPhone"
        #endif
    }

    static func save(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 64,
              trimmed.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            return false
        }
        store.set(trimmed, forKey: key)
        return true
    }
}

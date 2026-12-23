import Foundation
import Observation

/// The language of app-owned text, independent of the language of MapKit content.
enum AppLanguage: String, CaseIterable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case traditionalChinese = "zh-Hant"
    case english = "en"
    case japanese = "ja"
    case spanish = "es"
    case brazilianPortuguese = "pt-BR"

    var locale: Locale { Locale(identifier: rawValue) }

    static var system: AppLanguage { resolve(preferredLanguages: Locale.preferredLanguages) }

    static func resolve(preferredLanguages: [String]) -> AppLanguage {
        for identifier in preferredLanguages {
            let language = Locale.Language(identifier: identifier)
            switch language.languageCode?.identifier {
            case "zh":
                return language.script == .hanTraditional ? .traditionalChinese : .simplifiedChinese
            case "en": return .english
            case "ja": return .japanese
            case "es": return .spanish
            case "pt": return .brazilianPortuguese
            default: continue
            }
        }
        return .english
    }

    func string(
        _ key: StaticString,
        defaultValue: String.LocalizationValue,
        table: String
    ) -> String {
        guard let bundle = Self.localizedBundles[self] else {
            return String(localized: defaultValue, locale: locale)
        }
        return String(localized: key, defaultValue: defaultValue, table: table, bundle: bundle, locale: locale)
    }

    // Foundation uses the bundle, rather than the formatting locale, to choose a translation.
    private static let localizedBundles = Dictionary(uniqueKeysWithValues: allCases.compactMap { language in
        Bundle.main.resourceURL
            .flatMap { Bundle(url: $0.appending(path: "\(language.rawValue).lproj")) }
            .map { (language, $0) }
    })
}

@MainActor
@Observable
final class AppLanguagePreference {
    private static let key = "appLanguage"
    private let defaults: UserDefaults
    private let preferredLanguages: () -> [String]
    private var systemLanguage: AppLanguage

    /// A missing selection follows the system; an explicit selection survives relaunch.
    var selection: AppLanguage? {
        didSet {
            defaults.set(selection?.rawValue, forKey: Self.key)
            if selection == nil { refreshSystemLanguage() }
        }
    }

    var effectiveLanguage: AppLanguage { selection ?? systemLanguage }

    init(defaults: UserDefaults = .standard, preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.defaults = defaults
        self.preferredLanguages = preferredLanguages
        selection = defaults.string(forKey: Self.key).flatMap(AppLanguage.init(rawValue:))
        systemLanguage = AppLanguage.resolve(preferredLanguages: preferredLanguages())
    }

    func refreshSystemLanguage() {
        systemLanguage = AppLanguage.resolve(preferredLanguages: preferredLanguages())
    }
}

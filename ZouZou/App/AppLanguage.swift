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
        resolveSystem(preferredLanguages: preferredLanguages).language
    }

    fileprivate static func resolveSystem(preferredLanguages: [String]) -> (language: AppLanguage, locale: Locale) {
        for identifier in preferredLanguages {
            let language = Locale.Language(identifier: identifier)
            let supported: AppLanguage? = switch language.languageCode?.identifier {
            case "zh": language.script == .hanTraditional ? .traditionalChinese : .simplifiedChinese
            case "en": .english
            case "ja": .japanese
            case "es": .spanish
            case "pt": .brazilianPortuguese
            default: nil
            }
            if let supported {
                let locale = language.region == nil ? supported.locale : Locale(identifier: identifier)
                return (supported, locale)
            }
        }
        return (.english, AppLanguage.english.locale)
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
    private var system: (language: AppLanguage, locale: Locale)

    /// A missing selection follows the system; an explicit selection survives relaunch.
    var selection: AppLanguage? {
        didSet {
            defaults.set(selection?.rawValue, forKey: Self.key)
            if selection == nil { refreshSystemLanguage() }
        }
    }

    var effectiveLanguage: AppLanguage { selection ?? system.language }
    var effectiveLocale: Locale { selection?.locale ?? system.locale }

    init(defaults: UserDefaults = .standard, preferredLanguages: @escaping () -> [String] = { Locale.preferredLanguages }) {
        self.defaults = defaults
        self.preferredLanguages = preferredLanguages
        selection = defaults.string(forKey: Self.key).flatMap(AppLanguage.init(rawValue:))
        system = AppLanguage.resolveSystem(preferredLanguages: preferredLanguages())
    }

    func refreshSystemLanguage() {
        system = AppLanguage.resolveSystem(preferredLanguages: preferredLanguages())
    }
}

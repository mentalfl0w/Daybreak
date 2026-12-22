import Foundation

/// Resolves Daybreak string-catalog keys in an explicit interface language.
///
/// `locale:` formats interpolated values; the bundle selects the translation.
/// Retain one bundle per interface language so repeated gallery accessibility
/// labels reuse Foundation's string tables instead of parsing them per lookup.
///
/// `.current` and `.autoupdatingCurrent` mean "follow the system": the bundle's
/// own language choice is authoritative there, which also honours a per-app
/// language selected in System Settings.
enum MacLocalizedString {
    private static let bundles: [String: Bundle] = {
        var result: [String: Bundle] = [:]
        for language in AppLanguage.allCases where language != .system {
            if let url = Bundle.main.url(forResource: language.rawValue, withExtension: "lproj"),
               let bundle = Bundle(url: url) {
                result[language.rawValue] = bundle
            }
        }
        return result
    }()

    nonisolated static func resolve(
        _ key: String.LocalizationValue,
        locale: Locale
    ) -> String {
        guard locale != .autoupdatingCurrent, locale != .current else {
            return String(localized: key)
        }
        if let bundle = bundles[locale.identifier] {
            return String(localized: key, bundle: bundle, locale: locale)
        }
        return String(localized: LocalizedStringResource(key, locale: locale))
    }
}

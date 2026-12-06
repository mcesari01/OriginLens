import Foundation

/// Localization entry point for non-UI modules.
///
/// Every user-facing string in the package goes through `L10n` with a stable key and an English
/// default, so `Localizable.strings` can be translated without touching code.
public enum L10n {
    public static func string(_ key: String, _ defaultValue: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .module, value: defaultValue, comment: "")
    }

    public static func format(_ key: String, _ defaultValue: String, _ arguments: any CVarArg...) -> String {
        String(format: string(key, defaultValue), locale: Locale.current, arguments: arguments)
    }
}

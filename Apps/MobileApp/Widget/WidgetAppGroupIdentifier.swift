import DaybreakCore
import Foundation
import Security

/// Resolves the configured widget group in the running signing environment.
/// SideStore appends its Team ID to custom App Group identifiers, while normal
/// Xcode signing keeps the configured identifier unchanged. The container
/// accessibility check is authoritative; the Keychain prefix is only used to
/// form a SideStore candidate, never treated as proof of an entitlement.
enum DaybreakWidgetAppGroupIdentifier {
    static let infoDictionaryKey = "DaybreakWidgetAppGroupIdentifier"
    static let keychainProbeService = "dev.daybreak.widget.app-group-probe"

    static func resolve(
        configuredIdentifier: String?,
        bundleIdentifier: String?,
        containerIsAccessible: (String) -> Bool,
        defaultKeychainAccessGroup: () -> String?
    ) -> String? {
        guard let baseIdentifier = normalizedGroupIdentifier(configuredIdentifier) else {
            return nil
        }

        if containerIsAccessible(baseIdentifier) {
            return baseIdentifier
        }

        guard let bundleIdentifier = normalizedBundleIdentifier(bundleIdentifier),
              let accessGroup = defaultKeychainAccessGroup(),
              let prefix = appIdentifierPrefix(
                in: accessGroup,
                bundleIdentifier: bundleIdentifier
              )
        else {
            return nil
        }

        let sideStoreIdentifier = "\(baseIdentifier).\(prefix)"
        return containerIsAccessible(sideStoreIdentifier) ? sideStoreIdentifier : nil
    }

    static func resolve(
        bundle: Bundle = .main,
        fileManager: FileManager = .default
    ) -> String? {
        resolve(
            configuredIdentifier: bundle.object(
                forInfoDictionaryKey: infoDictionaryKey
            ) as? String,
            bundleIdentifier: bundle.bundleIdentifier,
            containerIsAccessible: { identifier in
                guard let store = DaybreakWidgetSnapshotStore(
                    appGroupIdentifier: identifier,
                    fileManager: fileManager
                ) else {
                    return false
                }
                _ = store
                return true
            },
            defaultKeychainAccessGroup: Self.defaultKeychainAccessGroup
        )
    }

    static func appIdentifierPrefix(
        in accessGroup: String,
        bundleIdentifier: String
    ) -> String? {
        guard let bundleIdentifier = normalizedBundleIdentifier(bundleIdentifier) else {
            return nil
        }
        let bundleSuffix = ".\(bundleIdentifier)"
        guard accessGroup.hasSuffix(bundleSuffix) else { return nil }

        let prefix = String(accessGroup.dropLast(bundleSuffix.count))
        guard !prefix.isEmpty,
              !prefix.contains("."),
              prefix.unicodeScalars.allSatisfy({
                  CharacterSet.alphanumerics.contains($0) && $0.isASCII
              })
        else {
            return nil
        }
        return prefix
    }

    private static func normalizedGroupIdentifier(_ identifier: String?) -> String? {
        guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              identifier.hasPrefix("group."),
              identifier.count > "group.".count,
              identifier.unicodeScalars.allSatisfy({
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
                      .contains($0)
              })
        else {
            return nil
        }
        return identifier
    }

    private static func normalizedBundleIdentifier(_ identifier: String?) -> String? {
        guard let identifier = identifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !identifier.isEmpty,
              !identifier.contains("." ) || identifier.split(separator: ".").count > 1,
              identifier.unicodeScalars.allSatisfy({
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
                      .contains($0)
              })
        else {
            return nil
        }
        return identifier
    }

    /// Adds and immediately removes a random, non-secret keychain item so the
    /// system returns the app's default access group. No user data is queried.
    /// If the item cannot be removed, resolution fails closed.
    static func defaultKeychainAccessGroup() -> String? {
        let account = UUID().uuidString
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainProbeService,
            kSecAttrAccount as String: account,
            kSecValueData as String: Data([0]),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecReturnAttributes as String: true
        ]

        var result: CFTypeRef?
        guard SecItemAdd(attributes as CFDictionary, &result) == errSecSuccess else {
            return nil
        }

        let accessGroup = (result as? [String: Any])?[kSecAttrAccessGroup as String] as? String
        var deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainProbeService,
            kSecAttrAccount as String: account
        ]
        if let accessGroup {
            deleteQuery[kSecAttrAccessGroup as String] = accessGroup
        }
        guard SecItemDelete(deleteQuery as CFDictionary) == errSecSuccess else {
            return nil
        }
        return accessGroup
    }
}

import DaybreakCore
import Foundation
import Security

/// Resolves the configured widget group in the running signing environment.
/// macOS also supports a Team-ID-prefixed group identifier without the `group.`
/// prefix for profile-free access. The container check is authoritative;
/// Keychain metadata only forms an iOS SideStore candidate, never proof of access.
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

        guard baseIdentifier.hasPrefix("group."),
              let bundleIdentifier = normalizedBundleIdentifier(bundleIdentifier),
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
        let keychainAccessGroup: () -> String?
#if os(iOS)
        keychainAccessGroup = Self.defaultKeychainAccessGroup
#else
        keychainAccessGroup = { nil }
#endif
        return resolve(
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
            defaultKeychainAccessGroup: keychainAccessGroup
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
              !identifier.isEmpty,
              identifier.unicodeScalars.allSatisfy({
                  CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_")
                      .contains($0)
              })
        else {
            return nil
        }

        let hasGroupPrefix = identifier.hasPrefix("group.")
            && identifier.count > "group.".count
        let teamIdentifierCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let hasTeamIdentifierPrefix = identifier.count > 11
            && identifier.dropFirst(10).first == "."
            && identifier.prefix(10).unicodeScalars.allSatisfy({
                teamIdentifierCharacters.contains($0)
            })
        guard hasGroupPrefix || hasTeamIdentifierPrefix else { return nil }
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

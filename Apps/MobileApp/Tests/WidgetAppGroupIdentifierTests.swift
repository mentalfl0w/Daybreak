import Foundation
import Security
import Testing
@testable import DaybreakMobile

@Suite("Widget app-group identifier resolution")
struct WidgetAppGroupIdentifierTests {
    private let configuredIdentifier = "group.dev.daybreak.shared.widget"
    private let bundleIdentifier = "dev.daybreak.mobile"
    private let signingPrefix = "A1B2C3D4E5"

    @Test("uses the configured group when its shared container is accessible")
    func prefersConfiguredGroup() {
        let resolved = DaybreakWidgetAppGroupIdentifier.resolve(
            configuredIdentifier: configuredIdentifier,
            bundleIdentifier: bundleIdentifier,
            containerIsAccessible: { $0 == configuredIdentifier },
            defaultKeychainAccessGroup: { nil }
        )

        #expect(resolved == configuredIdentifier)
    }

    @Test("resolves SideStore's team-suffixed group from the default keychain access group")
    func resolvesSideStoreTeamSuffix() {
        let rewrittenIdentifier = "\(configuredIdentifier).\(signingPrefix)"
        let resolved = DaybreakWidgetAppGroupIdentifier.resolve(
            configuredIdentifier: configuredIdentifier,
            bundleIdentifier: bundleIdentifier,
            containerIsAccessible: { $0 == rewrittenIdentifier },
            defaultKeychainAccessGroup: { "\(signingPrefix).\(bundleIdentifier)" }
        )

        #expect(resolved == rewrittenIdentifier)
    }

    @Test("does not treat a derived identifier as permission without an accessible container")
    func rejectsUnentitledSideStoreCandidate() {
        let resolved = DaybreakWidgetAppGroupIdentifier.resolve(
            configuredIdentifier: configuredIdentifier,
            bundleIdentifier: bundleIdentifier,
            containerIsAccessible: { _ in false },
            defaultKeychainAccessGroup: { "\(signingPrefix).\(bundleIdentifier)" }
        )

        #expect(resolved == nil)
    }

    @Test("does not probe keychain when group configuration is missing or malformed")
    func rejectsMissingConfigurationWithoutKeychainProbe() {
        var didProbeKeychain = false
        for invalidIdentifier in [nil, "  ", "group.$(DAYBREAK_WIDGET_APP_GROUP_IDENTIFIER)"] {
            let resolved = DaybreakWidgetAppGroupIdentifier.resolve(
                configuredIdentifier: invalidIdentifier,
                bundleIdentifier: bundleIdentifier,
                containerIsAccessible: { _ in false },
                defaultKeychainAccessGroup: {
                    didProbeKeychain = true
                    return "\(signingPrefix).\(bundleIdentifier)"
                }
            )
            #expect(resolved == nil)
        }
        #expect(!didProbeKeychain)
    }

    @Test("requires the keychain group to end with the exact bundle identifier")
    func validatesKeychainGroupShape() {
        #expect(
            DaybreakWidgetAppGroupIdentifier.appIdentifierPrefix(
                in: "\(signingPrefix).\(bundleIdentifier)",
                bundleIdentifier: bundleIdentifier
            ) == signingPrefix
        )
        #expect(
            DaybreakWidgetAppGroupIdentifier.appIdentifierPrefix(
                in: "\(signingPrefix).dev.daybreak.other",
                bundleIdentifier: bundleIdentifier
            ) == nil
        )
        #expect(
            DaybreakWidgetAppGroupIdentifier.appIdentifierPrefix(
                in: "A1B2.C3D4E5.\(bundleIdentifier)",
                bundleIdentifier: bundleIdentifier
            ) == nil
        )
    }

    @Test("the temporary keychain probe removes its item")
    func keychainProbeLeavesNoItem() throws {
        let accessGroup = try #require(
            DaybreakWidgetAppGroupIdentifier.defaultKeychainAccessGroup()
        )
        #expect(accessGroup.contains("."))

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: DaybreakWidgetAppGroupIdentifier.keychainProbeService,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        #expect(status == errSecItemNotFound)
    }
}

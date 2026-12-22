import CoreGraphics
import DaybreakCore
import Foundation
import ImageIO
import SwiftUI
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import DaybreakMobile

@Suite("Mobile settings contract")
struct MobileSettingsContractTests {
    @MainActor
    @Test("A top tab bar extends only the top edge; other placements leave the rail and bottom inset to UIKit")
    func splitSettingsTabBarEdges() {
        #expect(SettingsScreen.splitEdges(for: .topBar) == .top)
        for placement: TabBarPlacement? in [.sidebar, .bottomBar, nil] {
            let edges = SettingsScreen.splitEdges(for: placement)
            #expect(edges.contains(.trailing))
            #expect(edges.contains(.bottom))
        }
    }

    @MainActor
    @Test("Refreshing cache keeps its picker open; switching categories returns to the detail root")
    func splitSettingsCapacityNavigation() {
        let coordinator = SettingsSplitView<EmptyView, EmptyView>.Coordinator()
        coordinator.select(.storage)
        let route = SettingsDetailNavigation(root: coordinator.detail)
        route.showCapacity(.constant(.mb256), locale: .autoupdatingCurrent)
        let picker = coordinator.detailNavigation.topViewController
        #expect(picker !== coordinator.detail)
        coordinator.select(.storage)
        #expect(coordinator.detailNavigation.topViewController === picker)
        coordinator.select(.sync)
        #expect(coordinator.detailNavigation.topViewController === coordinator.detail)
    }

    @Test("settings navigation keeps explicit selections across layouts")
    func settingsNavigationSelectionMapping() {
        #expect(SettingsNavigationMapping.path(for: nil).isEmpty)
        #expect(SettingsNavigationMapping.selection(for: []) == nil)
        #expect(SettingsNavigationMapping.detail(for: nil) == .language)

        for category in SettingsCategory.allCases {
            let path = SettingsNavigationMapping.path(for: category)
            #expect(path == [category])
            #expect(SettingsNavigationMapping.selection(for: path) == category)
            #expect(SettingsNavigationMapping.detail(for: category) == category)
        }
    }

    @Test("defaults are follow-system, high resolution and 1 GB split 20/80")
    func defaults() {
        let settings = MobileSettings()
        #expect(settings.interfaceLanguage == .system)
        #expect(settings.marketPreference == .followSystem)
        #expect(settings.imageQuality == .highResolution)
        #expect(settings.thumbnailCacheLimitBytes == 200_000_000)
        #expect(settings.originalCacheLimitBytes == 800_000_000)
        #expect(settings.totalCacheLimitBytes == 1_000_000_000)
        #expect(settings.totalCacheLimitBytes == MobileSettings.defaultCacheCapacityBytes)
        #expect(settings.cacheLimits.thumbnailBytes == 200_000_000)
        #expect(settings.cacheLimits.originalBytes == 800_000_000)
    }

    @Test("explicit market preference round-trips without losing the tag")
    func marketPreferenceCodable() throws {
        let values: [MobileMarketPreference] = [
            .followSystem,
            .market(.zhCN),
            .market(.enUS),
            .market(.jaJP),
            .market(Market("zh-HK"))
        ]
        for value in values {
            let data = try JSONEncoder().encode(value)
            let decoded = try JSONDecoder().decode(
                MobileMarketPreference.self,
                from: data
            )
            #expect(decoded == value)
        }
    }

    @Test("settings persist in the shared standard key and raw language key")
    func persistence() {
        let environment = MobileTestDefaults()
        defer { environment.cleanUp() }

        let store = environment.settingsStore
        #expect(store.load() == MobileSettings())

        var settings = MobileSettings()
        settings.interfaceLanguage = .japanese
        settings.marketPreference = .market(.jaJP)
        settings.imageQuality = .fullHD
        settings.thumbnailCacheLimitBytes = 100
        settings.originalCacheLimitBytes = 400
        store.save(settings)

        #expect(
            environment.defaults.string(
                forKey: UserDefaultsMobileSettingsStore.interfaceLanguageKey
            ) == "ja"
        )

        let reloaded = environment.settingsStore.load()
        #expect(reloaded == settings)
    }

    @Test("follow-system removes the raw language key")
    func systemLanguageRemovesRawKey() {
        let environment = MobileTestDefaults()
        defer { environment.cleanUp() }
        let store = environment.settingsStore

        var settings = MobileSettings()
        settings.interfaceLanguage = .english
        store.save(settings)
        #expect(
            environment.defaults.string(
                forKey: UserDefaultsMobileSettingsStore.interfaceLanguageKey
            ) == "en"
        )

        settings.interfaceLanguage = .system
        store.save(settings)
        #expect(
            environment.defaults.string(
                forKey: UserDefaultsMobileSettingsStore.interfaceLanguageKey
            ) == nil
        )
        #expect(environment.settingsStore.load().interfaceLanguage == .system)
    }

    @Test("malformed JSON falls back to defaults; a known raw language still applies")
    func malformedSettingsFallback() {
        let environment = MobileTestDefaults()
        defer { environment.cleanUp() }
        let store = environment.settingsStore

        environment.defaults.set(
            Data("not-json".utf8),
            forKey: UserDefaultsMobileSettingsStore.settingsKey
        )
        environment.defaults.set(
            "en",
            forKey: UserDefaultsMobileSettingsStore.interfaceLanguageKey
        )

        let loaded = store.load()
        #expect(loaded.interfaceLanguage == .english)
        #expect(loaded.marketPreference == .followSystem)
        #expect(loaded.imageQuality == .highResolution)
        #expect(loaded.thumbnailCacheLimitBytes == MobileSettings.defaultThumbnailCacheLimitBytes)
        #expect(loaded.originalCacheLimitBytes == MobileSettings.defaultOriginalCacheLimitBytes)
    }

    @Test("section titles resolve in the selected interface language")
    @MainActor
    func sectionTitlesResolveInInterfaceLanguage() {
        let cases = MobileNavigationState.Section.allCases
        // Each expectation pairs a non-source language with the catalog entry
        // for that language. Resolving with `String(localized:locale:)` alone
        // ignores the locale for lookup and returns the launch language for
        // every case, so at least one of these assertions fails on any host.
        #expect(
            cases.map { $0.localizedTitle(in: MobileInterfaceLanguage.english.locale) }
                == ["Today", "Timeline", "Settings"]
        )
        #expect(
            cases.map { $0.localizedTitle(in: MobileInterfaceLanguage.japanese.locale) }
                == ["今日", "タイムライン", "設定"]
        )
        #expect(
            cases.map { $0.localizedTitle(in: MobileInterfaceLanguage.simplifiedChinese.locale) }
                == ["今日", "时光", "设置"]
        )
        // Region-qualified locales still match the catalog's language.
        #expect(
            cases.map { $0.localizedTitle(in: Locale(identifier: "en_GB")) }
                == ["Today", "Timeline", "Settings"]
        )
    }

    @Test("shared localization helper looks the key up in the requested locale")
    func sharedLocalizationHelperUsesRequestedLocale() {
        // Navigation titles resolve through the same helper as the section
        // titles above, so this covers the shared path with other catalog keys.
        #expect(MobileLocalizedString.resolve("缓存", locale: Locale(identifier: "en")) == "Cache")
        #expect(MobileLocalizedString.resolve("缓存", locale: Locale(identifier: "ja")) == "キャッシュ")
        #expect(MobileLocalizedString.resolve("关于", locale: Locale(identifier: "en")) == "About")
        #expect(MobileLocalizedString.resolve("关于", locale: Locale(identifier: "zh-Hans")) == "关于")
    }

    @Test("unknown language raw value stays follow-system")
    func unknownLanguageIsSystem() {
        let environment = MobileTestDefaults()
        defer { environment.cleanUp() }

        environment.defaults.set(
            "fr",
            forKey: UserDefaultsMobileSettingsStore.interfaceLanguageKey
        )
        #expect(environment.settingsStore.load().interfaceLanguage == .system)
    }
}
@Suite("About author avatar")
@MainActor
struct AboutAuthorAvatarTests {
    @Test("uses the official repository portrait when the CDN request fails")
    func fallsBackToRepositoryPortrait() async throws {
        let fallbackPNG = try onePixelPNG()
        var requests: [URLRequest] = []

        let image = await AuthorAvatarImageLoader.load { request in
            requests.append(request)
            guard let url = request.url else {
                throw URLError(.badURL)
            }

            if url.host == AuthorAvatarImageLoader.primaryURL.host {
                throw URLError(.timedOut)
            }

            return (
                fallbackPNG,
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/octet-stream"]
                )!
            )
        }

        #expect(image?.width == 1)
        #expect(requests.map { $0.url?.host } == [
            AuthorAvatarImageLoader.primaryURL.host,
            AuthorAvatarImageLoader.fallbackURL.host
        ])
        #expect(
            requests.last?.value(forHTTPHeaderField: "Accept")
                == "application/vnd.github.raw+json"
        )
    }

    @Test("rejects oversized data before decoding and tries the fallback")
    func rejectsOversizedImage() async throws {
        let fallbackPNG = try onePixelPNG()
        var requests = 0

        let image = await AuthorAvatarImageLoader.load { request in
            requests += 1
            guard let url = request.url else {
                throw URLError(.badURL)
            }

            let data = url.host == AuthorAvatarImageLoader.primaryURL.host
                ? Data(repeating: 0, count: AuthorAvatarImageLoader.maximumImageBytes + 1)
                : fallbackPNG
            let contentType = url.host == AuthorAvatarImageLoader.primaryURL.host
                ? "image/png"
                : "application/octet-stream"
            return (
                data,
                HTTPURLResponse(
                    url: url,
                    statusCode: 200,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": contentType]
                )!
            )
        }

        #expect(image?.width == 1)
        #expect(requests == 2)
    }

    @Test("a network that blocks both GitHub hosts can load the project portrait")
    func loadsPortraitWithoutGitHubConnectivity() async throws {
        let portrait = try onePixelPNG()
        let image = await AuthorAvatarImageLoader.load { request in
            let url = try #require(request.url)
            guard url.host == "cdn.jsdelivr.net" else { throw URLError(.cannotConnectToHost) }
            return (portrait, HTTPURLResponse(
                url: url, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "image/png"]
            )!)
        }
        #expect(image?.width == 1)
    }

    @Test("an unexpected response URL must not replace the author's portrait")
    func rejectsRedirectedPortrait() async throws {
        let portrait = try onePixelPNG()
        let image = await AuthorAvatarImageLoader.load { _ in
            (portrait, HTTPURLResponse(
                url: URL(string: "https://example.org/other.png")!, statusCode: 200, httpVersion: nil,
                headerFields: ["Content-Type": "image/png"]
            )!)
        }
        #expect(image == nil)
    }

    @Test("cancellation stops before trying another host")
    func cancellationStopsFallback() async {
        var requests = 0
        let image = await AuthorAvatarImageLoader.load { _ in
            requests += 1
            throw CancellationError()
        }

        #expect(image?.width == nil)
        #expect(requests == 1)
    }

    private func onePixelPNG() throws -> Data {
        let context = try #require(
            CGContext(
                data: nil,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        )
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(
                data,
                UTType.png.identifier as CFString,
                1,
                nil
            )
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

import CoreGraphics
import DaybreakCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import DaybreakMobile

@Suite("Shortcuts intent link and identity rules")
struct ShortcutIntentTests {
    @Test("Preview handoff retains the selected occurrence independently in each window")
    @MainActor
    func previewHandoffIsWindowScoped() throws {
        let date = try #require(LocalDate(iso8601: "2026-11-25"))
        let wallpaperID = WallpaperID(source: .bing, sourceImageID: "OHR.Example_2026")
        let request = WallpaperPreviewRequest(
            id: "selected",
            displayImageURL: URL(fileURLWithPath: "/preview.jpg"),
            wallpaperID: wallpaperID,
            market: .jaJP,
            sourceDate: date
        )
        let otherRequest = WallpaperPreviewRequest(
            id: "other-market",
            displayImageURL: URL(fileURLWithPath: "/preview.jpg"),
            wallpaperID: wallpaperID,
            market: .zhCN,
            sourceDate: date
        )
        let firstPreview = WindowWallpaperPreview()
        let secondPreview = WindowWallpaperPreview()
        firstPreview.present(request)
        secondPreview.present(otherRequest)

        let action = try #require(firstPreview.presentation?.onSetWallpaperRequested)
        action()
        let selected = try #require(firstPreview.takeShortcutRequest())
        #expect(selected.wallpaperID == wallpaperID)
        #expect(selected.occurrenceKey == OccurrenceKey(
            source: .bing, market: .jaJP, localDate: date
        ))
        #expect(firstPreview.takeShortcutRequest() == nil)
        #expect(secondPreview.takeShortcutRequest() == nil)

        let secondAction = try #require(secondPreview.presentation?.onSetWallpaperRequested)
        secondAction()
        let secondSelected = try #require(secondPreview.takeShortcutRequest())
        #expect(secondSelected.wallpaperID == wallpaperID)
        #expect(secondSelected.occurrenceKey.market == .zhCN)
        #expect(secondPreview.takeShortcutRequest() == nil)
        #expect(firstPreview.takeShortcutRequest() == nil)
    }

    @Test("A photo without a source date cannot schedule an exact Apply")
    @MainActor
    func undatedPreviewCannotScheduleApply() {
        let preview = WindowWallpaperPreview()
        preview.present(WallpaperPreviewRequest(
            id: "undated",
            displayImageURL: URL(fileURLWithPath: "/preview.jpg"),
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "undated"),
            market: .zhCN
        ))
        #expect(preview.presentation?.onSetWallpaperRequested == nil)
        #expect(preview.takeShortcutRequest() == nil)
    }

    @Test("Viewer dismissal hands the displayed asset to the same window, not a later selection")
    @MainActor
    func viewerPreviewTransfer() async throws {
        let environment = MobileTestDefaults()
        let directory = MobileSyntheticFixture.temporaryDirectory("ViewerTransfer")
        defer {
            environment.cleanUp()
            try? FileManager.default.removeItem(at: directory)
        }
        let store = MobileDataStore(
            directory: directory,
            settingsStore: environment.settingsStore,
            selectionStore: environment.selectionStore
        )
        let id = MobileSyntheticFixture.owlID
        let lease = try await store.acquireAssetUse(for: id)
        let file = directory.appendingPathComponent("cached.png")
        let key = OccurrenceKey(source: id.source, market: .jaJP, localDate: try #require(LocalDate(iso8601: "2026-11-25")))
        let preview = WindowWallpaperPreview()
        let other = WindowWallpaperPreview()
        for dated in [true, false] {
            let item = MemoryGalleryItem(
                id: "selected", occurrenceID: dated ? key : nil, wallpaperID: id,
                dateText: "", title: "Selected", sourceText: nil, isFavorite: true
            )
            preview.queueFromViewer(item, file: file, isOriginal: dated, lease: lease)
            #expect(preview.presentation == nil)
            other.viewerDidDismiss()
            #expect(other.presentation == nil)
            preview.viewerDidDismiss()
            let shown = try #require(preview.presentation)
            #expect(shown.request.assetUseLease === lease)
            #expect(shown.request.exportSourceURL == file)
            #expect(shown.request.exportsAtPreviewResolution == !dated)
            #expect(preview.takeShortcutRequest() == nil)
            if dated {
                let apply = try #require(shown.onSetWallpaperRequested)
                apply()
                #expect(preview.takeShortcutRequest()?.occurrenceKey == key)
            } else {
                #expect(shown.request.market == nil)
                #expect(shown.request.sourceDate == nil)
                #expect(shown.onSetWallpaperRequested == nil)
            }
            preview.presentation = nil
            preview.viewerDidDismiss()
            #expect(preview.presentation == nil)
        }
        await lease.release()
    }

    @Test("Wallpaper reference round-trips its ID, market, and source date")
    func wallpaperReferenceRoundTrip() throws {
        let date = try #require(LocalDate(iso8601: "2026-11-25"))
        let key = OccurrenceKey(source: .bing, market: .zhCN, localDate: date)
        let reference = DaybreakWallpaperReference(
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "OHR.Example_2026"),
            occurrenceKey: key
        )
        let parsed = try #require(DaybreakWallpaperReference(text: " \(reference.text) "))

        #expect(parsed == reference)
        #expect(parsed.wallpaperID == WallpaperID(source: .bing, sourceImageID: "OHR.Example_2026"))
        #expect(parsed.occurrenceKey == key)
    }

    @Test("Colons inside the image identifier are preserved")
    func wallpaperReferenceAllowsColonInIdentifier() throws {
        let date = try #require(LocalDate(iso8601: "2026-11-25"))
        let reference = DaybreakWallpaperReference(
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "album:frame"),
            occurrenceKey: OccurrenceKey(source: .bing, market: .zhCN, localDate: date)
        )
        let parsed = try #require(DaybreakWallpaperReference(text: reference.text))
        #expect(parsed.wallpaperID.sourceImageID == "album:frame")
    }

    @Test(
        "Malformed or ID-only wallpaper text is rejected",
        arguments: [
            "",
            "   ",
            "bing",
            "bing:",
            "bing:OHR.Example_2026",
            ":image",
            "bing:image\nnext",
            "daybreak-occurrence-v1|zh-CN|not-a-date|bing:image",
            String(repeating: "a", count: 769)
        ]
    )
    func wallpaperReferenceRejectsInvalidText(_ text: String) {
        #expect(DaybreakWallpaperReference(text: text) == nil)
    }


    @Test("Run URL passes the full occurrence reference as text without losing characters")
    func runURLCarriesTextInput() throws {
        let text = "daybreak-occurrence-v1|zh-CN|2026-11-25|bing:OHR.A+B & C/é"
        let url = try #require(
            DaybreakShortcutURL.runShortcutURL(
                name: DaybreakShortcutName.apply,
                textInput: text
            )
        )
        #expect(url.scheme == "shortcuts")
        #expect(url.host == "run-shortcut")
        #expect(!url.absoluteString.contains("+"))
        #expect(!url.absoluteString.contains(" "))

        let components = try #require(
            URLComponents(url: url, resolvingAgainstBaseURL: false)
        )
        let items = try #require(components.queryItems)
        #expect(items.first(where: { $0.name == "name" })?.value == "Daybreak Apply")
        #expect(items.first(where: { $0.name == "input" })?.value == "text")
        #expect(items.first(where: { $0.name == "text" })?.value == text)
    }

    @Test("Run URL without input omits the text parameters")
    func runURLWithoutInput() throws {
        let url = try #require(
            DaybreakShortcutURL.runShortcutURL(name: DaybreakShortcutName.daily, textInput: nil)
        )
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        let names = Set((components.queryItems ?? []).map(\.name))
        #expect(names == ["name"])
    }

    @Test("No import-shortcut URL is fabricated")
    func noImportURLIsOffered() {
        #expect(DaybreakShortcutURL.openShortcutsApp?.absoluteString == "shortcuts://")
        #expect(DaybreakShortcutURL.runShortcutURL(
            name: "Daybreak Apply",
            textInput: "daybreak-occurrence-v1|zh-CN|2026-11-25|bing:x"
        )?.absoluteString.contains("import-shortcut") == false)
    }

    @Test("Shortcut share links use HTTPS iCloud pages")
    func publishedShortcutLinksAreICloudSharePages() {
        #expect(DaybreakShortcutShareLink.apply.scheme == "https")
        #expect(DaybreakShortcutShareLink.apply.host == "www.icloud.com")
        #expect(DaybreakShortcutShareLink.apply.path.hasPrefix("/shortcuts/"))

        #expect(DaybreakShortcutShareLink.daily.scheme == "https")
        #expect(DaybreakShortcutShareLink.daily.host == "www.icloud.com")
        #expect(DaybreakShortcutShareLink.daily.path.hasPrefix("/shortcuts/"))
    }

    @Test("Automatic market follows the app preference; explicit markets do not")
    func marketOptionResolution() {
        #expect(DaybreakMarketEntity.automatic.resolved(preferred: .jaJP) == .jaJP)
        #expect(DaybreakMarketEntity(market: .zhCN).resolved(preferred: .jaJP) == .zhCN)
        #expect(DaybreakMarketEntity.automatic.explicitMarket == nil)
    }

    @Test("Every catalog market, including non-primary ones, is selectable")
    func catalogMarketsAreSelectable() async throws {
        let query = DaybreakMarketQuery()
        let entities = try await query.suggestedEntities()
        #expect(entities.count == BingMarketProfile.catalog.count + 1)
        for profile in BingMarketProfile.catalog {
            #expect(entities.contains { $0.explicitMarket == profile.market })
        }

        let germanResults = try await query.entities(for: ["de-DE"])
        let german = try #require(germanResults.first)
        #expect(german.explicitMarket == Market("de-DE"))

        #expect(DaybreakMarketEntity(identifier: "xx-XX") == nil)
        #expect(DaybreakMarketEntity(identifier: "automatic")?.explicitMarket == nil)
    }

    @Test("Every crop output maps to a concrete preset; original has none")
    func outputPresetMapping() {
        #expect(DaybreakWallpaperOutput.original.cropPreset == nil)
        #expect(DaybreakWallpaperOutput.lockScreen.cropPreset == .lockScreen)
        #expect(DaybreakWallpaperOutput.homeScreen.cropPreset == .homeScreen)
        #expect(DaybreakWallpaperOutput.landscape.cropPreset == .landscape)
        #expect(DaybreakWallpaperOutput.padLandscape.cropPreset == .padLandscape)
        #expect(DaybreakWallpaperOutput.duoOuter.cropPreset == .duoOuter)
        #expect(DaybreakWallpaperOutput.duoInnerPortrait.cropPreset == .duoInnerPortrait)
        #expect(DaybreakWallpaperOutput.duoInnerWide.cropPreset == .duoInnerWide)
    }

    @Test("Today and by-ID intents expose a usable output default")
    func intentsDefaultToOriginalOutput() {
        #expect(GetTodayWallpaperIntent().output == .original)
        #expect(GetWallpaperByIDIntent().output == .original)
    }

    @Test("Shortcuts calendar picks keep their displayed day")
    func shortcutsDateUsesCalendarPick() throws {
        let timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let pick = try #require(
            calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 23, minute: 30))
        )
        let date = try #require(DaybreakCalendarDate.localDate(from: pick, timeZone: timeZone))
        #expect(date == LocalDate(year: 2026, month: 11, day: 25))
    }

    @Test("Errors stay explanatory and never claim a system wallpaper write")
    func errorDescriptionsAreHonest() {
        let errors: [DaybreakShortcutError] = [
            .malformedWallpaperID,
            .unsupportedMarket(Market("de-DE")),
            .todayNotAvailable(market: .zhCN, date: LocalDate(year: 2026, month: 11, day: 25)!),
            .dayNotStored(date: LocalDate(year: 2026, month: 11, day: 25)!, market: .enUS),
            .unknownWallpaper("bing:missing"),
            .noFavorites,
            .noCachedWallpapers,
            .noCurrentSelection,
            .invalidDate,
            .offline("network unreachable"),
            .repositoryBusy,
            .imageUnavailable("corrupt"),
            .originalUnavailable("bing:thumb"),
            .cropUnavailable("encoder missing"),
            .storeUnavailable("locked"),
            .timedOut
        ]
        for error in errors {
            let text = error.localizedDescription
            #expect(!text.isEmpty)
            #expect(!text.contains("已设置壁纸"))
            #expect(!text.contains("wallpaper set"))
        }
    }
    @Test("Notification reference preserves the image occurrence across the Shortcuts handoff")
    func notificationReferenceRoundTrip() throws {
        let reference = DaybreakShortcutNotificationReference(
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "OHR.Test"),
            sourceDate: LocalDate(iso8601: "2026-11-25")!,
            market: .zhCN
        )

        let fileName = try reference.fileName(withExtension: "jpg")
        #expect(fileName.hasSuffix(".jpg"))
        #expect(DaybreakShortcutNotificationReference(fileName: fileName) == reference)
        #expect(DaybreakShortcutNotificationReference(fileName: fileName)?.occurrenceKey == reference.occurrenceKey)
        #expect(DaybreakShortcutNotificationReference(fileName: "unrelated.jpg") == nil)
        #expect(DaybreakShortcutNotificationReference(fileName: "Daybreak-Notice-!!!.jpg") == nil)
        let oversizedFileName = "Daybreak-Notice-" + String(repeating: "A", count: 240) + ".jpg"
        #expect(DaybreakShortcutNotificationReference(fileName: oversizedFileName) == nil)
    }

    @Test("Current notification uses the photo title, source fact, and attribution")
    func notificationContentPreservesSourceMetadata() {
        let sourceDate = LocalDate(iso8601: "2026-11-25")!
        let now = ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z")!
        let locales = [
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "en"),
            Locale(identifier: "ja")
        ]
        let markets: [Market] = [.zhCN, .enUS, .jaJP]

        for locale in locales {
            for market in markets {
                let content = DaybreakWallpaperNotificationContent.make(
                    title: "Snowy mountain",
                    copyright: "© Source",
                    headline: "A source headline.",
                    storyDescription: "A complete source story description.",
                    quickFact: "A source-provided fact.",
                    market: market,
                    sourceDate: sourceDate,
                    now: now,
                    locale: locale
                )

                #expect(content.title == "Snowy mountain")
                #expect(content.subtitle.isEmpty)
                #expect(content.body == "A source-provided fact.\n\n© Source")
            }
        }
    }

    @Test("Historical notifications show their market date and copyright")
    func historicalNotificationAddsSourceContext() {
        let sourceDate = LocalDate(iso8601: "2026-11-24")!
        let now = ISO8601DateFormatter().date(from: "2026-11-25T01:00:00Z")!
        let locale = Locale(identifier: "en")
        let market = Market.zhCN
        let content = DaybreakWallpaperNotificationContent.make(
            title: "Snowy mountain",
            copyright: "© Source",
            headline: "A source headline.",
            storyDescription: "A complete source story description.",
            quickFact: "A source-provided fact.",
            market: market,
            sourceDate: sourceDate,
            now: now,
            locale: locale
        )

        #expect(content.subtitle.contains(DaybreakShortcutDisplay.marketName(market, locale: locale)))
        #expect(content.subtitle.contains(DaybreakShortcutDisplay.shortDate(sourceDate, locale: locale)))
        #expect(content.subtitle.contains("© Source"))
        #expect(content.body == "A source-provided fact.")
    }

    @Test("Delayed status follows the source market's calendar day")
    func historicalStatusUsesMarketLocalDate() {
        let sourceDate = LocalDate(iso8601: "2026-11-24")!
        let now = ISO8601DateFormatter().date(from: "2026-11-25T01:00:00Z")!
        for (market, isHistorical) in [
            (Market.zhCN, true),
            (.enUS, false),
            (.jaJP, true)
        ] {
            let content = DaybreakWallpaperNotificationContent.make(
                title: "Photo title",
                copyright: nil,
                headline: nil,
                storyDescription: nil,
                quickFact: nil,
                market: market,
                sourceDate: sourceDate,
                now: now,
                locale: Locale(identifier: "en")
            )
            #expect(content.subtitle.isEmpty != isHistorical)
        }
    }

    @Test("Long source descriptions stay intact when shorter fields are absent")
    func notificationContentDoesNotTruncateStoryDescription() {
        let description = "A source-authored story summary that stays complete, including its closing sentence and punctuation."
        let sourceDate = LocalDate(iso8601: "2026-11-25")!
        let now = ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z")!
        let content = DaybreakWallpaperNotificationContent.make(
            title: "Snowy mountain",
            copyright: nil,
            headline: nil,
            storyDescription: description,
            quickFact: nil,
            market: .zhCN,
            sourceDate: sourceDate,
            now: now,
            locale: Locale(identifier: "en")
        )

        #expect(content.body == description)
    }

    @Test("Missing story text falls back to a reliable description or localized absence")
    func notificationContentDoesNotInventQuickFact() {
        let sourceDate = LocalDate(iso8601: "2026-11-25")!
        let now = ISO8601DateFormatter().date(from: "2026-11-25T12:00:00Z")!
        let photoDescription = DaybreakWallpaperNotificationContent.make(
            title: "Snowy mountain",
            copyright: nil,
            headline: nil,
            storyDescription: nil,
            quickFact: nil,
            market: .zhCN,
            sourceDate: sourceDate,
            now: now,
            locale: Locale(identifier: "en")
        )
        #expect(photoDescription.title == "Snowy mountain")
        #expect(photoDescription.body == MobileLocalizedString.resolve(
            "这张图片没有可用的来源知识点。",
            locale: Locale(identifier: "en")
        ))
        #expect(photoDescription.subtitle.isEmpty)

        for locale in [
            Locale(identifier: "zh-Hans"),
            Locale(identifier: "en"),
            Locale(identifier: "ja")
        ] {
            let content = DaybreakWallpaperNotificationContent.make(
                title: nil,
                copyright: nil,
                headline: nil,
                storyDescription: nil,
                quickFact: nil,
                market: .zhCN,
                sourceDate: sourceDate,
                now: now,
                locale: locale
            )
            #expect(content.title == MobileLocalizedString.resolve("Daybreak 壁纸", locale: locale))
            #expect(content.body == MobileLocalizedString.resolve(
                "这张图片没有可用的来源知识点。",
                locale: locale
            ))
        }
    }
}

// MARK: - Service pipeline

@Suite("Shortcuts intent service")
struct ShortcutIntentServiceTests {
    private enum StubFailure: Error, Sendable {
        case domain(DaybreakShortcutError)
        case unknown
    }

    private struct StubSource: DaybreakShortcutDataSource {
        let image: DaybreakShortcutImage
        let failure: StubFailure?

        init(image: DaybreakShortcutImage, failure: StubFailure? = nil) {
            self.image = image
            self.failure = failure
        }

        func prepareImage(_ target: DaybreakShortcutTarget) async throws -> DaybreakShortcutImage {
            switch failure {
            case .domain(let error): throw error
            case .unknown: throw StubFailure.unknown
            case nil: return image
            }
        }
    }

    private actor SequentialSource: DaybreakShortcutDataSource {
        private let images: [DaybreakShortcutImage]
        private var nextIndex = 0

        init(images: [DaybreakShortcutImage]) {
            self.images = images
        }

        func prepareImage(_ target: DaybreakShortcutTarget) async throws -> DaybreakShortcutImage {
            guard images.indices.contains(nextIndex) else {
                throw StubFailure.unknown
            }
            let image = images[nextIndex]
            nextIndex += 1
            return image
        }
    }

    private actor StartLatch {
        private var isStarted = false
        private var waiters: [CheckedContinuation<Void, Never>] = []

        func signal() {
            isStarted = true
            let currentWaiters = waiters
            waiters.removeAll()
            for waiter in currentWaiters {
                waiter.resume()
            }
        }

        func wait() async {
            guard !isStarted else { return }
            await withCheckedContinuation { waiters.append($0) }
        }
    }

    private struct WaitingCropExporter: DaybreakShortcutCropExporting {
        let started: StartLatch

        func export(
            originalURL _: URL,
            preset _: WallpaperCropPreset,
            format _: WallpaperExportFormat,
            maximumLongEdge _: Int,
            fileNameHint _: String?
        ) async throws -> WallpaperExportResult {
            await started.signal()
            try await Task.sleep(for: .seconds(60))
            throw StubFailure.unknown
        }
    }

    private func marketNoon(_ iso8601: String) -> Date {
        let parts = iso8601.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar.date(
            from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 4)
        )!
    }

    private func makeImage(
        ownsTemporaryFile: Bool = false
    ) throws -> (DaybreakShortcutImage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakIntentTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("daybreak-original.png")
        // 1×1 PNG: a real decodable image, so the boundary validation can be
        // tested without depending on Bing or another agent's cache fixture.
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
        try png.write(to: file)
        let image = DaybreakShortcutImage(
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "OHR.Test"),
            fileURL: file,
            mimeType: "image/png",
            fileExtension: "png",
            sourceDate: LocalDate(iso8601: "2026-11-25")!,
            market: .zhCN,
            title: "测试图片",
            sourceURL: URL(string: "https://www.bing.com/"),
            isOriginal: true,
            ownsTemporaryFile: ownsTemporaryFile
        )
        return (image, directory)
    }

    private func makeCropSource(
        ownsTemporaryFile: Bool = true
    ) throws -> (DaybreakShortcutImage, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaybreakIntentCropTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("daybreak-crop-source.png")
        let width = 400
        let height = 200
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw SyntheticImageFailure.context
        }
        context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let cgImage = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(
                file as CFURL,
                UTType.png.identifier as CFString,
                1,
                nil
              ) else {
            throw SyntheticImageFailure.encode
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw SyntheticImageFailure.encode
        }
        let image = DaybreakShortcutImage(
            wallpaperID: WallpaperID(source: .bing, sourceImageID: "OHR.CropTest"),
            fileURL: file,
            mimeType: "image/png",
            fileExtension: "png",
            sourceDate: LocalDate(iso8601: "2026-11-25")!,
            market: .zhCN,
            title: "裁切测试",
            sourceURL: URL(string: "https://www.bing.com/"),
            isOriginal: true,
            ownsTemporaryFile: ownsTemporaryFile
        )
        return (image, directory)
    }

    @Test("iPad landscape output exports a real ~4:3 file instead of the original")
    func padLandscapeExport() async throws {
        let (image, directory) = try makeCropSource()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = DaybreakShortcutService(dataSource: StubSource(image: image))

        let prepared = try await service.prepare(target: .randomCached, output: .padLandscape)
        defer { try? FileManager.default.removeItem(at: prepared.export.fileURL) }

        #expect(prepared.output == .padLandscape)
        #expect(prepared.export.fileURL != image.fileURL)
        #expect(prepared.export.filename.contains("pad-landscape"))
        #expect(prepared.export.removeOnCompletion)
        #expect(!FileManager.default.fileExists(atPath: image.fileURL.path))

        let source = try #require(
            CGImageSourceCreateWithURL(prepared.export.fileURL as CFURL, nil)
        )
        let properties = try #require(
            CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        )
        let width = try #require((properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue)
        let height = try #require((properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue)
        #expect(height > 0)
        #expect(abs(Double(width) / Double(height) - 4.0 / 3.0) < 0.01)
    }

    @Test("Cancellation while cropping releases the owned source copy")
    func cancellationDuringCropReleasesSource() async throws {
        let (image, directory) = try makeCropSource()
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = StartLatch()
        let service = DaybreakShortcutService(
            dataSource: StubSource(image: image),
            cropExporter: WaitingCropExporter(started: started)
        )
        let task = Task {
            try await service.prepare(target: .randomCached, output: .padLandscape)
        }

        await started.wait()
        task.cancel()
        do {
            _ = try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        } catch {
            Issue.record("Expected cancellation, got \(error)")
        }

        #expect(!FileManager.default.fileExists(atPath: image.fileURL.path))
    }

    @Test("Crop exports describe the chosen ratio and never claim a system write")
    func cropDialogIsHonest() throws {
        let prepared = DaybreakPreparedWallpaper(
            image: try makeImage().0,
            output: .padLandscape,
            export: DaybreakShortcutExport(
                fileURL: URL(fileURLWithPath: "/tmp/daybreak-pad.png"),
                filename: "daybreak-pad.png",
                contentType: .png,
                removeOnCompletion: true
            )
        )
        let text = DaybreakShortcutService.live.dialog(for: prepared)
        #expect(text.contains("4:3"))
        #expect(!text.contains("已直接设置"))
    }

    private enum SyntheticImageFailure: Error {
        case context
        case encode
    }

    @Test("Temporary IntentFile delivery leaves the source-copy cleanup directory")
    func temporaryIntentFileMovesToDeliveredDirectory() throws {
        let fileManager = FileManager.default
        let container = fileManager.temporaryDirectory
            .appendingPathComponent("DaybreakIntentDelivery-\(UUID().uuidString)", isDirectory: true)
        let sourceDirectory = container
            .appendingPathComponent("DaybreakIntent", isDirectory: true)
            .appendingPathComponent("SourceCopies", isDirectory: true)
        try fileManager.createDirectory(
            at: sourceDirectory,
            withIntermediateDirectories: true
        )
        defer { try? fileManager.removeItem(at: container) }

        let sourceURL = sourceDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("png")
        let bytes = Data("synthetic intent image".utf8)
        try bytes.write(to: sourceURL)
        let export = DaybreakShortcutExport(
            fileURL: sourceURL,
            filename: "Daybreak-2026-11-25.png",
            contentType: .png,
            removeOnCompletion: true
        )

        let delivered = try DaybreakIntentFileDelivery.moveOwnedExportForHandoff(
            export,
            temporaryDirectory: container,
            fileManager: fileManager
        )
        let expectedDirectory = container
            .appendingPathComponent("DaybreakIntent", isDirectory: true)
            .appendingPathComponent("Delivered", isDirectory: true)

        #expect(delivered.removeOnCompletion)
        #expect(delivered.fileURL.deletingLastPathComponent() == expectedDirectory)
        #expect(!fileManager.fileExists(atPath: sourceURL.path))
        #expect(try Data(contentsOf: delivered.fileURL) == bytes)
    }

    @Test("Non-owned exports remain with their existing owner")
    func nonOwnedIntentExportIsNotMoved() throws {
        let fileManager = FileManager.default
        let container = fileManager.temporaryDirectory
            .appendingPathComponent("DaybreakIntentExternal-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: container) }

        let sourceURL = container.appendingPathComponent("existing.png")
        try Data("external file".utf8).write(to: sourceURL)
        let export = DaybreakShortcutExport(
            fileURL: sourceURL,
            filename: "existing.png",
            contentType: .png,
            removeOnCompletion: false
        )

        let handedOff = try DaybreakIntentFileDelivery.moveOwnedExportForHandoff(
            export,
            temporaryDirectory: container,
            fileManager: fileManager
        )

        #expect(handedOff == export)
        #expect(fileManager.fileExists(atPath: sourceURL.path))
    }

    @Test("Original export points at the store copy and may be removed after the shortcut")
    func originalExport() async throws {
        let (image, directory) = try makeImage(ownsTemporaryFile: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = DaybreakShortcutService(dataSource: StubSource(image: image))

        let prepared = try await service.prepare(
            target: .today(market: .zhCN),
            output: .original,
            now: marketNoon("2026-11-25")
        )

        #expect(prepared.export.fileURL == image.fileURL)
        #expect(prepared.export.removeOnCompletion)
        #expect(FileManager.default.fileExists(atPath: image.fileURL.path))
        #expect(!service.dialog(for: prepared).isEmpty)
        #expect(!service.dialog(for: prepared).contains("已直接设置"))
    }

    @Test("Concurrent original requests keep their owned files independent")
    func concurrentOriginalRequests() async throws {
        let (first, firstDirectory) = try makeImage(ownsTemporaryFile: true)
        let (second, secondDirectory) = try makeImage(ownsTemporaryFile: true)
        defer {
            try? FileManager.default.removeItem(at: firstDirectory)
            try? FileManager.default.removeItem(at: secondDirectory)
        }
        let service = DaybreakShortcutService(
            dataSource: SequentialSource(images: [first, second])
        )

        let outputURLs = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<2 {
                group.addTask {
                    try await service.prepare(
                        target: .randomCached,
                        output: .original
                    ).export.fileURL
                }
            }
            var urls: [URL] = []
            for try await url in group {
                urls.append(url)
            }
            return urls
        }

        #expect(Set(outputURLs).count == 2)
        #expect(Set(outputURLs) == Set([first.fileURL, second.fileURL]))
        #expect(outputURLs.allSatisfy {
            FileManager.default.fileExists(atPath: $0.path)
        })
    }
    @Test("A thumbnail or preview fallback is never passed off as the original")
    func nonOriginalIsRejected() async throws {
        let (image, directory) = try makeImage(ownsTemporaryFile: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let degraded = DaybreakShortcutImage(
            wallpaperID: image.wallpaperID,
            fileURL: image.fileURL,
            mimeType: image.mimeType,
            fileExtension: image.fileExtension,
            sourceDate: image.sourceDate,
            market: image.market,
            title: image.title,
            sourceURL: image.sourceURL,
            isOriginal: false,
            ownsTemporaryFile: image.ownsTemporaryFile
        )
        let service = DaybreakShortcutService(dataSource: StubSource(image: degraded))

        do {
            _ = try await service.prepare(
                target: .today(market: .zhCN),
                output: .original,
                now: marketNoon("2026-11-25")
            )
            Issue.record("Expected originalUnavailable")
        } catch let error as DaybreakShortcutError {
            guard case .originalUnavailable = error else {
                Issue.record("Expected originalUnavailable, got \(error)")
                return
            }
        }

        #expect(!FileManager.default.fileExists(atPath: image.fileURL.path))
    }

    @Test("Today never falls back to an older cached date")
    func staleTodayIsRejected() async throws {
        let (image, directory) = try makeImage(ownsTemporaryFile: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stale = DaybreakShortcutImage(
            wallpaperID: image.wallpaperID,
            fileURL: image.fileURL,
            mimeType: image.mimeType,
            fileExtension: image.fileExtension,
            sourceDate: LocalDate(iso8601: "2026-11-24")!,
            market: .zhCN,
            title: image.title,
            sourceURL: image.sourceURL,
            isOriginal: true,
            ownsTemporaryFile: image.ownsTemporaryFile
        )
        let service = DaybreakShortcutService(dataSource: StubSource(image: stale))

        do {
            _ = try await service.prepare(
                target: .today(market: .zhCN),
                output: .original,
                now: marketNoon("2026-11-25")
            )
            Issue.record("Expected todayNotAvailable")
        } catch let error as DaybreakShortcutError {
            guard case .todayNotAvailable(let market, let date) = error else {
                Issue.record("Expected todayNotAvailable, got \(error)")
                return
            }
            #expect(market == .zhCN)
            #expect(date == LocalDate(iso8601: "2026-11-25"))
        }

        #expect(!FileManager.default.fileExists(atPath: image.fileURL.path))
    }

    @Test("An empty file is rejected instead of being handed to Shortcuts")
    func emptyFileIsRejected() async throws {
        let (image, directory) = try makeImage(ownsTemporaryFile: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: image.fileURL)
        let service = DaybreakShortcutService(dataSource: StubSource(image: image))

        await #expect(throws: DaybreakShortcutError.self) {
            try await service.prepare(
                target: .today(market: .zhCN),
                output: .original,
                now: marketNoon("2026-11-25")
            )
        }
        #expect(!FileManager.default.fileExists(atPath: image.fileURL.path))
    }

    @Test("Domain errors pass through unchanged")
    func domainErrorPassesThrough() async throws {
        let (image, directory) = try makeImage()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = DaybreakShortcutService(
            dataSource: StubSource(image: image, failure: .domain(.noFavorites))
        )

        do {
            _ = try await service.prepare(target: .favorite, output: .original)
            Issue.record("Expected noFavorites")
        } catch let error as DaybreakShortcutError {
            #expect(error == .noFavorites)
        }
    }

    @Test("Unknown errors are reported as repository failures, not fake images")
    func unknownErrorIsWrapped() async throws {
        let (image, directory) = try makeImage()
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = DaybreakShortcutService(
            dataSource: StubSource(image: image, failure: .unknown)
        )

        do {
            _ = try await service.prepare(target: .randomCached, output: .original)
            Issue.record("Expected storeUnavailable")
        } catch let error as DaybreakShortcutError {
            guard case .storeUnavailable = error else {
                Issue.record("Expected storeUnavailable, got \(error)")
                return
            }
        }
    }
}

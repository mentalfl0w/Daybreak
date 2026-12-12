# Daybreak data and story contract

This contract keeps dates, markets, provenance, offline behavior and recap statistics truthful.

## Sources

- `BingImageArchiveProvider` reads Bing `HPImageArchive.aspx` for recent image metadata, dates, markets, copyright and image URLs.
- `BingHomepageStoryProvider` may read the Bing homepage model for title, headline, description, quick fact, copyright and backstage URL.
- These endpoints are unofficial integration points. The app must tolerate missing history, missing markets, malformed responses, rate limits and redirects.

## Story policy

Store the original source field, source URL, source locale, fetch time, content hash and availability. A missing description is `storyUnavailable`; the app must never invent a story. Quick facts remain labelled as quick facts.

## Identity and joins

An image identity is separate from an occurrence. The same image can occur on multiple dates and in multiple markets. Join image and story records only when normalized date and market evidence agree. A one-day mismatch remains unmatched until a later reconciliation; it must not be silently attached.

Store the image date, market, fetch time and device time zone as separate values. Do not use the device time zone to rewrite the source date.

## Cache behavior

Metadata, thumbnails, original images and story text have independent cache lifetimes. A cached story remains readable when its original image is unavailable. Protected or user-favorited originals are excluded from automatic eviction. Concurrent requests for one asset resolve to one validated file.

Reject HTML, invalid content types, invalid image dimensions, blocked hosts and broken redirects. Keep the last valid asset when a replacement download fails.

The optional mobile widgets provide five separate configurations: Today, Favorites, Monthly Recap, Annual Recap and On This Day. They read one versioned, read-only aggregate snapshot from the optional App Group container. The host projects it from one local `RepositorySnapshot`; it is not a second repository or sync format. Today retains its exact source occurrence, image, market and source date. Its quick fact appears only when an available story is strictly matched to the exact source, market, date and image, or corroborated by the exact occurrence metadata URL; source wording and locale are retained, and a missing quick fact is shown as unavailable rather than replaced with a title, description or credit. The widget displays a locale-aware region name while keeping the exact market identifier for joins and deep links. Favorites come from locally saved IDs and recorded occurrences; an entry with no occurrence stays undated. Monthly and Annual Recap carry local observed-day coverage and counts, and list only observed dates or months. Missing records are never presented as source zeros. Monthly Recap carries up to five distinct representative occurrences from the current month and preserves each source date and market. The maximum Annual Recap sample carries up to five distinct locally cached images across observed months; its month grid reports observed days, not unique images. On This Day carries a bounded, deduplicated photo timeline with at most one image per earlier year. Its full matching-year and coverage counts continue to use all local matches, independent of the visible photo sample. Captions retain the source-local date and exact market. The host copies image data only from a local thumbnail or original and never fetches network content. Extra-large layouts show photos only when local image data is available; missing assets do not become placeholder photos. Smaller families keep their existing layout. Image assets are written before the aggregate JSON is atomically replaced. Schema v6 accepts v1 Today-only and v2/v3/v4/v5 aggregate snapshots; older records without a quick fact decode it as unavailable, and earlier snapshots have no annual photo sample. The next host publication writes the current projection.
On This Day matches the exact source-local month, day, and market across earlier years. It counts February 29 only in leap years. An unknown observation start stays unknown. It is not zero or a full-period claim.

Without a provisioned App Group, the host app does not request that entitlement and remains usable. The widget reports that shared storage is unavailable. An explicit thumbnail-cache clear removes shared widget images while preserving available source metadata and recap counts.

The host republishes after local widget-relevant data or settings change and when it returns to the foreground. WidgetKit controls when the refreshed timeline is shown, and the operating system can purge this shared cache. The widget labels the cached source date and does not claim that cached content is current.

## Recap behavior

Recaps count local observation and archive records only. They do not infer that an unobserved date had no Bing content. A saved image is counted once as a favorite even when it appears in several occurrences. Coverage and observed range remain visible when the local sample is small.

## Compliance

Bing images and story text remain owned by their rights holders. The repository contains synthetic or licensed fixtures only. Local caching does not grant redistribution or commercial-use rights.

## References

- https://www.bing.com/HPImageArchive.aspx?format=js&idx=0&n=1&mkt=en-US
- https://github.com/wefashe/bing-image
- https://github.com/DIYgod/RSSHub/blob/master/lib/routes/bing/daily-wallpaper.ts

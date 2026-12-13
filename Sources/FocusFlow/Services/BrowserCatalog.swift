import AppKit
import Foundation
import Synchronization

/// Which apps are web browsers. One answer for the tracker, the coach and analytics.
///
/// Before 9 Dec 2026 every check was a fixed list of bundle ids. The user moved to Cra
/// (`dk.kildahl.cra`) on about 20 Nov; no list knew it, so 15 h of X in 14 days was logged as
/// "an app" and never reached the coach. Now an app is a browser when it is on the known list,
/// its bundle id looks like one, or macOS says it opens both http and https links (that is
/// what makes an app a browser), so the next new browser is caught without a code change.
enum BrowserCatalog {
    /// Bundle ids, lowercased.
    static let knownBundleIdentifiers: Set<String> = [
        "com.apple.safari",
        "com.apple.safaritechnologypreview",
        "com.google.chrome",
        "com.google.chrome.beta",
        "com.google.chrome.dev",
        "com.google.chrome.canary",
        "org.chromium.chromium",
        "company.thebrowser.browser",
        "company.thebrowser.dia",
        "dk.kildahl.cra",
        "com.ardia.browser",
        "org.mozilla.firefox",
        "org.mozilla.firefoxdeveloperedition",
        "org.mozilla.nightly",
        "com.microsoft.edgemac",
        "com.operasoftware.opera",
        "com.operasoftware.operagx",
        "com.brave.browser",
        "com.brave.browser.beta",
        "com.vivaldi.vivaldi",
        "app.zen-browser.zen",
        "com.kagi.kagimacos",
        "net.imput.helium",
        "ai.perplexity.comet",
        "com.sigmaos.sigmaos.macos",
        "org.torproject.torbrowser",
    ]

    /// Substrings of bundle ids that only browsers use.
    static let bundleNeedles = ["safari", "chrome", "chromium", "firefox", "brave", "thebrowser", "opera",
                                "orion", "vivaldi", "zen-browser", "browser", "edgemac"]

    /// Apps that open http/https links but are not browsers (they would hide their own time).
    static let notBrowsers: Set<String> = ["com.focusflow.app"]

    /// Display names some callers pass instead of a bundle id ("Arc" in usage rows).
    static let knownNames: Set<String> = ["safari", "chrome", "google chrome", "arc", "dia", "cra", "firefox", "edge",
                                          "microsoft edge", "brave", "brave browser", "opera", "vivaldi", "orion", "zen", "helium", "comet"]

    /// Firefox and its forks have no AppleScript tab URL: they need the window title instead.
    static let unscriptableNeedles = ["firefox", "mozilla", "zen-browser", "torbrowser"]

    static func isScriptable(_ bundleIdentifier: String) -> Bool {
        let id = bundleIdentifier.lowercased()
        return !unscriptableNeedles.contains { id.contains($0) }
    }

    static func isBrowser(_ bundleIdentifier: String?) -> Bool {
        guard let raw = bundleIdentifier, !raw.isEmpty else { return false }
        let id = raw.lowercased()
        guard !id.hasPrefix("domain:"), !notBrowsers.contains(id) else { return false }
        if !id.contains(".") { return knownNames.contains(id) }
        if knownBundleIdentifiers.contains(id) { return true }
        if bundleNeedles.contains(where: { id.contains($0) }) { return true }
        return systemHandlers().contains(id)
    }

    // MARK: Apps macOS lists as http + https handlers

    private struct Cache: Sendable {
        var ids: Set<String> = []
        var loadedAt: Date = .distantPast
    }

    private static let cache = Mutex(Cache())
    static let refreshInterval: TimeInterval = 60 * 60

    /// Tests set this to a fixed list; nil reads Launch Services.
    nonisolated(unsafe) static var handlerProvider: (() -> Set<String>)?

    static func systemHandlers(now: Date = Date()) -> Set<String> {
        if let handlerProvider { return handlerProvider() }
        if let fresh = cache.withLock({ now.timeIntervalSince($0.loadedAt) < refreshInterval ? $0.ids : nil }) {
            return fresh
        }
        let ids = loadSystemHandlers()
        cache.withLock { $0 = Cache(ids: ids, loadedAt: now) }
        return ids
    }

    private static func loadSystemHandlers() -> Set<String> {
        guard let http = URL(string: "http://example.com"), let https = URL(string: "https://example.com") else { return [] }
        func ids(_ url: URL) -> Set<String> {
            Set(NSWorkspace.shared.urlsForApplications(toOpen: url).compactMap {
                Bundle(url: $0)?.bundleIdentifier?.lowercased()
            })
        }
        return ids(http).intersection(ids(https)).subtracting(notBrowsers)
    }
}

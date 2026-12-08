import Testing
@testable import TokieTracking

@Suite struct PrivateWindowDetectorTests {
    let chrome = BrowserExtractor.browser(for: "com.google.Chrome")!
    let safari = BrowserExtractor.browser(for: "com.apple.Safari")!
    let firefox = BrowserExtractor.browser(for: "org.mozilla.firefox")!

    @Test func chromiumMissingSignalsAreFailClosed() {
        #expect(PrivateWindowDetector.isPrivate(browser: chrome, tab: nil, axTitle: "x", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: chrome, tab: .init(url: "u", title: "t", isPrivate: nil), axTitle: "t", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: chrome, tab: .init(url: "u", title: "t", isPrivate: true), axTitle: "t", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: chrome, tab: .init(url: "u", title: "t", isPrivate: false), axTitle: "t", failClosed: true) == false)
    }

    @Test func safariCrossCheck() {
        #expect(PrivateWindowDetector.isPrivate(browser: safari, tab: .init(url: "u", title: "Docs", isPrivate: nil), axTitle: "Docs", failClosed: true) == false)
        #expect(PrivateWindowDetector.isPrivate(browser: safari, tab: .init(url: "u", title: "Docs", isPrivate: nil), axTitle: "Secret", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: safari, tab: nil, axTitle: "Secret", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: safari, tab: .init(url: "u", title: "Docs", isPrivate: nil), axTitle: nil, failClosed: true))
    }

    @Test func firefoxTitleSuffix() {
        #expect(PrivateWindowDetector.isPrivate(browser: firefox, tab: nil, axTitle: "Page — Mozilla Firefox Private Browsing", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: firefox, tab: nil, axTitle: "Page — Mozilla Firefox", failClosed: true) == false)
        #expect(PrivateWindowDetector.isPrivate(browser: firefox, tab: nil, axTitle: nil, failClosed: true))
    }

    @Test func electronTitleParsing() {
        #expect(TitleParser.inferredPath(appBundle: "com.microsoft.VSCode", title: "● rules.json — tokie — Visual Studio Code") == "tokie/rules.json")
        #expect(TitleParser.inferredPath(appBundle: "com.apple.dt.Xcode", title: "a — b") == nil)
    }
}


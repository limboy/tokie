import Testing
@testable import TokieTracking

@Suite struct PrivateWindowDetectorTests {
    let chrome = BrowserExtractor.browser(for: "com.google.Chrome")!
    let safari = BrowserExtractor.browser(for: "com.apple.Safari")!
    let firefox = BrowserExtractor.browser(for: "org.mozilla.firefox")!
    let ladybird = BrowserExtractor.browser(for: "org.ladybird.Ladybird")!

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

    @Test func ladybirdTitleSuffix() {
        #expect(PrivateWindowDetector.isPrivate(browser: ladybird, tab: nil, axTitle: "Page - Ladybird Alpha (Private)", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: ladybird, tab: nil, axTitle: "Page - Ladybird (Private)", failClosed: true))
        #expect(PrivateWindowDetector.isPrivate(browser: ladybird, tab: nil, axTitle: "Page - Ladybird Alpha", failClosed: true) == false)
        #expect(PrivateWindowDetector.isPrivate(browser: ladybird, tab: nil, axTitle: "Foo (Private) - Ladybird Alpha", failClosed: true) == false)
        #expect(PrivateWindowDetector.isPrivate(browser: ladybird, tab: nil, axTitle: nil, failClosed: true))
    }

    @Test func addressBarValidation() {
        #expect(AXExtractor.isAddressValue("https://github.com/org/repo"))
        #expect(AXExtractor.isAddressValue("reddit.com/r/swift"))
        #expect(AXExtractor.isAddressValue("https://127.0.0.1:8080/app"))
        #expect(AXExtractor.isAddressValue("  example.org  "))
        #expect(AXExtractor.isAddressValue("12.34") == false)
        #expect(AXExtractor.isAddressValue("user@example.com") == false)
        #expect(AXExtractor.isAddressValue("/Users/me/file.txt") == false)
        #expect(AXExtractor.isAddressValue("~/Documents") == false)
        #expect(AXExtractor.isAddressValue("hello world.com") == false)
        #expect(AXExtractor.isAddressValue("") == false)
    }

    @Test func electronTitleParsing() {
        #expect(TitleParser.inferredPath(appBundle: "com.microsoft.VSCode", title: "● rules.json — tokie — Visual Studio Code") == "tokie/rules.json")
        #expect(TitleParser.inferredPath(appBundle: "com.apple.dt.Xcode", title: "a — b") == nil)
    }
}


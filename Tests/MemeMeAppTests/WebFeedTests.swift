import Foundation
@testable import MemeMeApp
import MemeMeCore
import XCTest

/// KLIPY and GIPHY for a whole `AppModel`: each search answers eight results named after its kind ("gifs 0"…), every
/// picture is one of the test's own drawings, and anything else (Imgflip's list) fails.
final class WebServicesStub: URLProtocol {
    private static let lock = NSLock()
    private static var searched: [String] = []
    /// Refuses searches for KLIPY's memes (429).
    private static var refusesMemes = false

    static var configuration: URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WebServicesStub.self]
        return configuration
    }

    static func refuseMemes() {
        lock.lock()
        defer { lock.unlock() }
        refusesMemes = true
    }

    private static func status(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return refusesMemes && url.host == "api.klipy.com" && url.pathComponents.contains("static-memes") ? 429 : 200
    }

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        searched = []
        refusesMemes = false
    }

    /// The searches made: "api.klipy.com gifs", "api.giphy.com gifs".
    static var searches: [String] {
        lock.lock()
        defer { lock.unlock() }
        return searched
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let body = WebServicesStub.reply(to: url),
              let response = HTTPURLResponse(url: url, statusCode: WebServicesStub.status(for: url), httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func reply(to url: URL) -> Data? {
        let parts = url.pathComponents
        switch url.host {
        case "api.klipy.com"?:
            let kind = parts.count > 4 ? parts[4] : ""
            note("api.klipy.com \(kind)")
            let entries = (0..<8).map { index -> String in
                let base = "https://static.klipy.com/\(kind)/\(index)"
                let still = kind == "static-memes" ? "" : #""gif": {"url": "\#(base).gif"}, "jpg": {"url": "\#(base).jpg"}, "#
                return #"{"id": "\#(kind)-\#(index)", "title": "\#(kind) \#(index)", "file": {"md": {\#(still)"png": {"url": "\#(base).png"}, "webp": {"url": "\#(base).webp"}}}}"#
            }
            return Data(#"{"result": true, "data": {"data": [\#(entries.joined(separator: ","))]}}"#.utf8)
        case "api.giphy.com"?:
            note("api.giphy.com \(parts.count > 2 ? parts[2] : "")")
            return Data(WebStubURLProtocol.searchJSON(ids: (0..<8).map { "giphy\($0)" }).utf8)
        case "static.klipy.com"?, "media0.giphy.com"?, "media1.giphy.com"?, "media2.giphy.com"?, "media3.giphy.com"?, "media4.giphy.com"?:
            let seed = Int(url.deletingPathExtension().lastPathComponent) ?? 0
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            defer { try? FileManager.default.removeItem(at: file) }
            guard let image = try? TestImages.shapes(width: 320, height: 240, seed: seed) else { return nil }
            try? TestImages.writePNG(image, to: file)
            return try? Data(contentsOf: file)
        default:
            return nil
        }
    }

    private static func note(_ search: String) {
        lock.lock()
        defer { lock.unlock() }
        searched.append(search)
    }
}

/// Which service's results show where: KLIPY's by default, and neither's among anything else.
final class WebFeedTests: XCTestCase {
    @MainActor
    static func makeModel(in sandbox: TestSandbox, giphyKey: String? = "giphy-key", klipyKey: String? = "klipy-key",
                          service: GIFService? = nil) throws -> AppModel {
        WebServicesStub.reset()
        let store = try LibraryStore(rootURL: sandbox.url.appendingPathComponent("Library", isDirectory: true))
        var settings = store.settings
        settings.webDiscoverEnabled = true
        settings.hasCompletedFirstRun = true
        settings.libraryOfferAccepted = true
        settings.giphyAPIKey = giphyKey
        settings.klipyAPIKey = klipyKey
        settings.gifService = service
        store.settings = settings
        for index in 0..<7 {
            let url = sandbox.file("mine \(index).png")
            try TestImages.writePNG(TestImages.shapes(seed: index), to: url)
            _ = store.add(LibraryItem(fileURL: url, displayName: "Mine \(index)", kind: .mine, tier: .meme, source: "Downloads",
                                      addedAt: Date(), fileModifiedAt: Date(), contentHash: "hash-\(index)"))
        }
        let model = AppModel(store: store, webCacheRoot: sandbox.url.appendingPathComponent("WebCache", isDirectory: true),
                             webConfiguration: WebServicesStub.configuration)
        model.requestsCameraAccessOnShow = false
        return model
    }

    @MainActor
    private func settled(_ model: AppModel) async {
        _ = await waitUntil(timeout: 10) {
            !model.shownFeeds.isEmpty && model.shownFeeds.allSatisfy { model.feedState($0)?.isLoading == false }
        }
    }

    @MainActor
    func testKLIPYsResultsShowInViewsOfTheirOwnAndNeverInAll() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try WebFeedTests.makeModel(in: sandbox)
        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertEqual(model.gifService, .klipy, "KLIPY with both keys and nothing picked")
        XCTAssertEqual(Array(model.menuSources.prefix(5)), [.all, .klipyGIFs, .klipyStickers, .klipyMemes, .classicMemes])
        XCTAssertTrue(model.shownFeeds.isEmpty)
        XCTAssertEqual(model.layout.picks.count, 7, "yours")
        XCTAssertTrue(model.layout.picks.allSatisfy { $0.webService == nil })

        for (source, kind) in [(PickerSource.klipyGIFs, "gifs"), (.klipyStickers, "stickers"), (.klipyMemes, "static-memes")] {
            model.selectSource(source)
            XCTAssertTrue(model.layout.isLoading)
            await settled(model)
            XCTAssertEqual(model.layout.picks.map(\.title), (0..<8).map { "\(kind) \($0)" }, "in KLIPY's order, nothing else")
            XCTAssertTrue(model.layout.showsKlipy, "with its credit")
            XCTAssertEqual(model.searchPlaceholder, "Search KLIPY")
        }
        XCTAssertEqual(model.copyLabel, "Copy Image", "a KLIPY meme is a still picture")
        XCTAssertEqual(WebServicesStub.searches, ["api.klipy.com gifs", "api.klipy.com stickers", "api.klipy.com static-memes"],
                       "one search for each view, none for All")

        XCTAssertEqual(Array(model.feeds.keys), [.klipyMemes], "a view's results go when it is left")

        model.selectSource(.classicMemes)
        XCTAssertTrue(model.feeds.isEmpty)
        XCTAssertFalse(model.layout.picks.contains { $0.isFromKlipy })
    }

    @MainActor
    func testGIPHYsGIFsShowOnlyByThemselves() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try WebFeedTests.makeModel(in: sandbox, service: .giphy)
        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertEqual(model.gifService, .giphy)
        XCTAssertTrue(model.menuSources.contains(.klipyMemes), "only KLIPY has memes")
        XCTAssertTrue(model.shownFeeds.isEmpty, "none in All")

        model.selectSource(.giphyGIFs)
        await settled(model)
        XCTAssertEqual(model.layout.picks.count, 8)
        XCTAssertTrue(model.layout.picks.allSatisfy(\.isFromGiphy))
        XCTAssertEqual(WebServicesStub.searches, ["api.giphy.com gifs"])
    }

    @MainActor
    func testAServicesStatusCoversEachKindItSearches() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try WebFeedTests.makeModel(in: sandbox)
        WebServicesStub.refuseMemes()
        XCTAssertEqual(model.webStatus(of: .klipy), .ready)
        _ = await model.klipyMemes.gifs(for: .trending)
        XCTAssertEqual(model.webStatus(of: .klipy), .limitReached, "the memes' limit shows in the menu too")
        XCTAssertEqual(model.webStatus(of: .giphy), .ready)
    }

    @MainActor
    func testAKLIPYMemeIsPreparedAsAPNG() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try WebFeedTests.makeModel(in: sandbox)
        let found = await model.klipyMemes.gifs(for: .trending)
        let meme = try XCTUnwrap(found?.first)
        let prepared = await model.klipyMemes.prepareForCopy(meme)
        XCTAssertEqual(try XCTUnwrap(prepared).pathExtension, "png")
    }
}

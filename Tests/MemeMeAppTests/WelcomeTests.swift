import AppKit
@testable import MemeMeApp
import MemeMeCore
import SwiftUI
import XCTest

/// A model over an empty library, off the network and never asking for the camera.
@MainActor
private func makeApp(in sandbox: TestSandbox) throws -> AppModel {
    let store = try LibraryStore(rootURL: sandbox.url.appendingPathComponent("Library", isDirectory: true))
    var settings = store.settings
    settings.webDiscoverEnabled = false
    store.settings = settings
    let app = AppModel(store: store, webCacheRoot: sandbox.url.appendingPathComponent("WebCache", isDirectory: true))
    app.requestsCameraAccessOnShow = false
    return app
}

final class WelcomeModelTests: XCTestCase {
    @MainActor
    func testTheShortcutOnTheLastStepFinishesTheFirstRun() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let app = try makeApp(in: sandbox)
        let welcome = WelcomeModel(app: app)
        var endings: [WelcomeModel.Ending] = []
        welcome.onEnd = { endings.append($0) }

        welcome.advance()
        XCTAssertEqual(welcome.step, .warmUp)
        welcome.goBack()
        XCTAssertEqual(welcome.step, .hello)
        for _ in 0..<3 { welcome.advance() }
        XCTAssertEqual(welcome.step, .shortcut)

        welcome.pressShortcut()
        XCTAssertTrue(welcome.shortcutPressed, "the keys go down first")
        XCTAssertEqual(endings, [])
        let ended = await waitUntil(timeout: 3) { !endings.isEmpty }
        XCTAssertTrue(ended)
        welcome.end(.closed)
        XCTAssertEqual(endings, [.finished], "it ends once")
        XCTAssertTrue(app.store.settings.hasCompletedFirstRun)
    }

    @MainActor
    func testLeavingEarlyKeepsTheSetupCard() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let app = try makeApp(in: sandbox)
        let welcome = WelcomeModel(app: app)
        var ending: WelcomeModel.Ending?
        welcome.onEnd = { ending = $0 }
        welcome.advance()
        welcome.pressShortcut()
        XCTAssertEqual(ending, .skipped)
        XCTAssertFalse(app.store.settings.hasCompletedFirstRun)
    }

    @MainActor
    func testTheMascotCopiesAFaceAndTheWarmUpCatchesIt() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let welcome = WelcomeModel(app: try makeApp(in: sandbox))
        var smile = FaceFeatures.populationNeutral
        smile.smile = 0.75
        welcome.take(ExpressionSample(face: smile, timestamp: 0))
        XCTAssertEqual(welcome.copiedFace, .icon, "only during the warm-up")
        welcome.advance()
        for frame in 0...6 {
            welcome.take(ExpressionSample(face: smile, timestamp: Double(frame) / 10))
        }
        XCTAssertEqual(welcome.cameraState, .live)
        XCTAssertEqual(welcome.catches, 1)
        XCTAssertEqual(welcome.warmUp.words, ["happy"])
        XCTAssertGreaterThan(welcome.copiedFace.smile, 0.9)
    }
}

/// Pictures of the welcome window and the panel, to look at: not compared with anything. Only with
/// MEMEME_SNAPSHOT_DIR set (.github/workflows/ui-snapshots.yml). The blur behind the panel isn't in them: it is drawn
/// over a dark backdrop instead.
final class UISnapshotTests: XCTestCase {
    private var directory: URL?

    override func setUpWithError() throws {
        guard let path = ProcessInfo.processInfo.environment["MEMEME_SNAPSHOT_DIR"], !path.isEmpty else {
            throw XCTSkip("MEMEME_SNAPSHOT_DIR is not set")
        }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url
    }

    @MainActor
    private func snap(_ view: some View, size: CGSize, name: String, settle: TimeInterval = 1.2,
                      then change: (() -> Void)? = nil) async throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 40, y: 40), size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        if let change {
            try await Task.sleep(nanoseconds: 300_000_000)
            change()
        }
        try await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        try png.write(to: XCTUnwrap(directory).appendingPathComponent("\(name).png"))
    }

    @MainActor
    func testWelcomeWindow() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let app = try makeApp(in: sandbox)
        func welcome(at steps: Int) -> WelcomeModel {
            let model = WelcomeModel(app: app)
            for _ in 0..<steps { model.advance() }
            return model
        }
        let size = WelcomeView.size
        try await snap(WelcomeView(model: welcome(at: 0)), size: size, name: "1-hello")
        try await snap(WelcomeView(model: welcome(at: 0)), size: size, name: "1-hello-shocked", settle: 3.2)

        let asking = welcome(at: 1)
        asking.cameraState = .ask
        try await snap(WelcomeView(model: asking), size: size, name: "2-warm-up-ask")
        let denied = welcome(at: 1)
        denied.cameraState = .denied
        try await snap(WelcomeView(model: denied), size: size, name: "2-warm-up-denied")

        let live = welcome(at: 1)
        var smile = FaceFeatures.populationNeutral
        smile.smile = 0.75
        for frame in 0...5 { live.take(ExpressionSample(face: smile, timestamp: Double(frame) / 10)) }
        var shocked = FaceFeatures.populationNeutral
        shocked.mouthOpenness = 0.7
        shocked.browRaise = 0.75
        shocked.eyeOpenness = 0.7
        for frame in 20...22 { live.take(ExpressionSample(face: shocked, timestamp: Double(frame) / 10)) }
        try await snap(WelcomeView(model: live), size: size, name: "2-warm-up-shocked")

        for frame in 23...30 { live.take(ExpressionSample(face: shocked, timestamp: Double(frame) / 10)) }
        try await snap(WelcomeView(model: live), size: size, name: "2-warm-up-your-pick")
        try await snap(WelcomeView(model: welcome(at: 2)), size: size, name: "3-memes")
        try await snap(WelcomeView(model: welcome(at: 3)), size: size, name: "4-shortcut")
        // The way there: the mascot moves into place on its key.
        let moving = welcome(at: 2)
        try await snap(WelcomeView(model: moving), size: size, name: "4-shortcut-arrived") { moving.advance() }
    }

    @MainActor
    func testMascotFaces() async throws {
        let moods: [Mood] = [.happy, .shocked, .screaming, .laughing, .smug, .smirk, .sideEye, .sad, .angry, .confused,
                             .unimpressed, .wink, .tongueOut, .duckFace, .eyeRoll, .scared]
        let sheet = LazyVGrid(columns: Array(repeating: GridItem(.fixed(180)), count: 4), spacing: 20) {
            ForEach(moods, id: \.self) { mood in
                VStack {
                    MascotView(face: MascotFace(mood)).frame(width: 150)
                    Text(verbatim: mood.label).foregroundColor(.black)
                }
            }
        }
        try await snap(sheet.background(Theme.stageTop), size: CGSize(width: 780, height: 620), name: "mascot-faces", settle: 0.3)
    }

    @MainActor
    func testPanel() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let app = try makeApp(in: sandbox)
        for index in 0..<11 {
            let url = sandbox.file("reaction \(index + 1).png")
            try TestImages.writePNG(TestImages.shapes(seed: index), to: url)
            _ = app.store.add(LibraryItem(fileURL: url, displayName: "Reaction \(index + 1)", kind: .mine, tier: .meme,
                                          source: "Downloads", addedAt: Date(), fileModifiedAt: Date(),
                                          contentHash: "hash-\(index)"))
        }
        app.panelWillShow(previousApp: nil)
        let size = CGSize(width: Theme.panelWidth, height: 520)
        let panel = PanelView(model: app).background(Color(white: 0.16))
        try await snap(panel, size: size, name: "panel-home")
        try await snap(panel, size: size, name: "panel-command-held") { app.commandKeyChanged(isDown: true) }
        app.commandKeyChanged(isDown: false)
        try await snap(panel, size: size, name: "panel-no-match") {
            app.selectSource(.onMyMac)
            app.queryText = "zorblax"
        }
        app.panelDidHide()
    }

    /// All and GIFs with KLIPY's results in (`WebServicesStub`), scrolled nowhere: tall enough to show the sections.
    @MainActor
    func testPanelWithKLIPY() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let app = try WebFeedTests.makeModel(in: sandbox)
        app.panelWillShow(previousApp: nil)
        let size = CGSize(width: Theme.panelWidth, height: 520)
        let panel = PanelView(model: app).background(Color(white: 0.16))
        try await snap(panel, size: size, name: "panel-klipy-home", settle: 2)
        try await snap(PickerGrid(model: app).background(Color(white: 0.16)), size: CGSize(width: Theme.panelWidth, height: 1200),
                       name: "panel-klipy-home-tall", settle: 2)
        app.selectSource(.klipyGIFs)
        try await snap(panel, size: size, name: "panel-klipy-gifs", settle: 2)
        app.panelDidHide()
    }
}

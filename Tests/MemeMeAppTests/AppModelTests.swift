import Foundation
@testable import MemeMeApp
import MemeMeCore
import XCTest

/// A stand-in for the on-device model: names from a table, each pose asked about once (its answer, nil too, kept like
/// `PoseNamer` keeps it). Unavailable unless a test says so, so no test asks the Mac's model.
@MainActor
private final class StubPoseNamer: PoseNaming {
    var isAvailable = false
    var names: [String: String] = [:]
    private(set) var questions = 0
    private(set) var prewarms = 0
    private var answers: [String: String?] = [:]

    func cachedName(for description: PoseDescription) -> String?? {
        answers[description.key]
    }

    func prewarm() {
        prewarms += 1
    }

    func name(_ description: PoseDescription) async -> String? {
        if let answer = answers[description.key] {
            return answer
        }
        questions += 1
        let answer = isAvailable ? names[description.key] : nil
        answers[description.key] = .some(answer)
        return answer
    }
}

/// AppModel can be built headless: its init only creates the camera controller (an AVCaptureSession that is not
/// started), the indexer, web discovery and the friend service. Web discovery is switched off in these stores and
/// its cache lives in the test's temporary folder, so no network and no web cache on this Mac take part.
///
/// `panelWillShow` would ask for camera access 0.6 s after opening when access is undecided (activating the app for
/// the system prompt); `requestsCameraAccessOnShow = false` turns that off, so the checks don't depend on timing.
///
/// A described pose's search (`runExpressionSearch` asking the namer, the web rows waiting for its words) can't be
/// driven from here: it starts from a held query, which the tracker only takes from frames while the camera is live,
/// and the panel only goes live with a camera and camera access (CI has neither). What it decides is checked through
/// `AppModel.describedWords` with a stand-in namer, and its pieces (`WebQuery.described`, `pickTemplates`) in
/// MemeTemplatesTests and WebDiscoverTests.
final class AppModelTests: XCTestCase {
    /// How long a test waits for the panel to react (the text search is debounced by 80 ms).
    private static let openPanelBudget: TimeInterval = 2

    /// Whole-second UTC dates in the middle of their months.
    private static let january20 = Date(timeIntervalSince1970: 1_768_903_200)    // 2026-01-20T10:00:00Z
    private static let february10 = Date(timeIntervalSince1970: 1_770_710_400)   // 2026-02-10T08:00:00Z
    private static let march15 = Date(timeIntervalSince1970: 1_773_576_000)      // 2026-03-15T12:00:00Z

    /// `poseNamer`: nil = a stand-in without a model (`StubPoseNamer`).
    @MainActor
    /// `writesFiles`: gives each item without a file a stand-in one (where its folder exists), as the panel forgets
    /// items whose file is gone.
    private func makeModel(in sandbox: TestSandbox, items: [LibraryItem], people: [Person] = [],
                           poseNamer: (any PoseNaming)? = nil, writesFiles: Bool = true) throws -> AppModel {
        if writesFiles {
            for item in items where !FileManager.default.fileExists(atPath: item.fileURL.path) {
                guard FileManager.default.fileExists(atPath: item.fileURL.deletingLastPathComponent().path) else { continue }
                try Data([0x89, 0x50, 0x4E, 0x47]).write(to: item.fileURL)
            }
        }
        let store = try LibraryStore(rootURL: sandbox.url.appendingPathComponent("Library", isDirectory: true))
        var settings = store.settings
        settings.webDiscoverEnabled = false
        settings.hasCompletedFirstRun = true
        settings.libraryOfferAccepted = true
        store.settings = settings
        for item in items {
            let added = store.add(item)
            XCTAssertTrue(added, "duplicate fixture \(item.displayName)")
        }
        for person in people {
            store.upsert(person)
        }
        let namer: any PoseNaming
        if let poseNamer {
            namer = poseNamer
        } else {
            namer = StubPoseNamer()
        }
        let model = AppModel(store: store, webCacheRoot: sandbox.url.appendingPathComponent("WebCache", isDirectory: true),
                             poseNamer: namer, emojiMaker: StubEmojiMaker())
        model.requestsCameraAccessOnShow = false
        return model
    }

    /// "Zorblax" matches the March meme by name and the January maybe-tier image by its OCR text; the dog matches nothing.
    private func fixtures(in sandbox: TestSandbox) -> (march: LibraryItem, january: LibraryItem, unrelated: LibraryItem) {
        let march = LibraryItem(
            fileURL: sandbox.file("zorblax shocked.png"),
            displayName: "Zorblax shocked",
            kind: .mine,
            tier: .meme,
            source: "Downloads",
            addedAt: AppModelTests.march15,
            fileModifiedAt: AppModelTests.march15,
            contentHash: "hash-march"
        )
        let january = LibraryItem(
            fileURL: sandbox.file("IMG_0001.png"),
            displayName: "IMG_0001",
            kind: .mine,
            tier: .maybe,
            source: "Desktop",
            addedAt: AppModelTests.january20,
            fileModifiedAt: AppModelTests.january20,
            contentHash: "hash-january",
            text: "when the zorblax arrives"
        )
        let unrelated = LibraryItem(
            fileURL: sandbox.file("calm dog.png"),
            displayName: "Calm dog",
            kind: .mine,
            tier: .meme,
            source: "Downloads",
            addedAt: AppModelTests.february10,
            fileModifiedAt: AppModelTests.february10,
            contentHash: "hash-dog"
        )
        return (march: march, january: january, unrelated: unrelated)
    }

    @MainActor
    func testLaunchForgetsGIPHYPicksEarlierVersionsSaved() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let pick = LibraryItem(
            fileURL: sandbox.url.appendingPathComponent("Library/Sent/abc-still.gif"),
            displayName: "Shocked",
            kind: .web,
            source: "GIPHY",
            contentHash: "giphy:abc",
            isAnimated: true
        )
        let model = try makeModel(in: sandbox, items: [items.march, pick])

        XCTAssertEqual(model.store.items.map { $0.id }, [items.march.id], "saved GIPHY picks are removed when the app starts")
        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertEqual(model.results.map { $0.item.id }, [items.march.id])
        XCTAssertFalse(model.hasGiphy, "Web Discover is off in these tests")
        XCTAssertFalse(model.hasKlipy)
        XCTAssertTrue(model.shownFeeds.isEmpty)
        XCTAssertEqual(model.focusedPick, .meme(items.march))
    }

    @MainActor
    func testTypingSearchesByWordsGroupedByMonth() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let model = try makeModel(in: sandbox, items: [items.march, items.january, items.unrelated])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.queryText = "zorblax"
        let reachedText = await waitUntil(timeout: AppModelTests.openPanelBudget) { model.mode == .text }
        let mode = model.mode
        let results = model.results
        let hint = model.hint
        let focusedIndex = model.focusedIndex
        let naming = model.naming

        XCTAssertTrue(reachedText, "Typing should switch to text mode after the 80 ms debounce (mode is \(mode))")
        XCTAssertEqual(results.map { $0.item.id }, [items.march.id, items.january.id],
                       "Own matches grouped by month, newest month first; maybe-tier items are found by typing")
        XCTAssertEqual(results.map { $0.section }, ["March 2026", "January 2026"])
        XCTAssertFalse(results.contains { $0.item.id == items.unrelated.id })
        XCTAssertEqual(hint.title, "Searching by words")
        XCTAssertEqual(hint.subtitle, "The camera waits while you type.")
        XCTAssertEqual(focusedIndex, 0)
        XCTAssertNil(naming)
    }

    @MainActor
    func testEscapeClearsTheTextFirstAndClosesSecond() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let model = try makeModel(in: sandbox, items: [items.march, items.january, items.unrelated])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.queryText = "zorblax"
        _ = await waitUntil(timeout: AppModelTests.openPanelBudget) { model.mode == .text }

        let first = model.handleEscape()
        let textAfterFirst = model.queryText
        let modeAfterFirst = model.mode
        let resultsAfterFirst = model.results
        let hintAfterFirst = model.hint
        let second = model.handleEscape()

        XCTAssertTrue(first, "The first Esc clears the typed text and keeps the panel open")
        XCTAssertEqual(textAfterFirst, "")
        XCTAssertNotEqual(modeAfterFirst, .text)
        XCTAssertNotEqual(hintAfterFirst.title, "Searching by words")
        // Back to the recent grid: own meme-tier items, no text sections.
        XCTAssertEqual(Set(resultsAfterFirst.map { $0.item.id }), [items.march.id, items.unrelated.id])
        XCTAssertTrue(resultsAfterFirst.allSatisfy { $0.section == nil })
        XCTAssertFalse(second, "With nothing left to clear, Esc closes the panel")
    }

    @MainActor
    func testTypedUnknownNameAsksAboutUnnamedFaces() async throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let person = Person(name: nil, embeddings: [[1, 0, 0]])
        let sticker = LibraryItem(
            fileURL: sandbox.file("sticker-1.png"),
            displayName: "New face — happy",
            kind: .friend,
            tier: .meme,
            source: "Friend sticker",
            sourceDetail: "IMG_2207.HEIC",
            addedAt: AppModelTests.march15,
            contentHash: "hash-sticker",
            isSticker: true,
            personID: person.id
        )
        let model = try makeModel(in: sandbox, items: [sticker], people: [person])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.queryText = "sam"
        let asked = await waitUntil(timeout: AppModelTests.openPanelBudget) { model.naming != nil }
        let naming = model.naming
        let results = model.results

        XCTAssertTrue(asked, "A typed name that matches nothing should ask “Is one of these Sam?”")
        XCTAssertEqual(naming?.name, "Sam")
        XCTAssertEqual(naming?.candidates.map { $0.personID }, [person.id])
        XCTAssertEqual(naming?.candidates.first?.stickerCount, 1)
        XCTAssertEqual(naming?.candidates.first?.sample?.id, sticker.id)
        XCTAssertTrue(results.isEmpty)
    }

    @MainActor
    func testThePoseNamerWarmsOnlyOnceTheCameraIsLive() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let namer = StubPoseNamer()
        namer.isAvailable = true
        let model = try makeModel(in: sandbox, items: [], poseNamer: namer)

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        let mode = model.mode
        let readout = model.readout

        XCTAssertNotEqual(mode, .live, "the camera goes live with its first frame, never while the panel opens")
        XCTAssertEqual(namer.prewarms, 0, "the model loads once the camera reads you")
        XCTAssertEqual(namer.questions, 0, "nothing is held, so nothing is asked")
        XCTAssertNil(readout)
    }

    @MainActor
    func testADescribedPoseIsSearchedByTheModelsNameOnceItGaveOne() async {
        let namer = StubPoseNamer()
        let flexing = PoseDescription(
            facts: [
                "One arm: at head height, bent sharply, upper arm out to the side, forearm up, beside the head.",
                "The other arm hangs at the side.",
            ],
            phrase: "flexing"
        )

        var words = AppModel.describedWords(for: flexing, namer: namer)
        XCTAssertEqual(words.phrase, "flexing", "without the model, the rule's phrase")
        XCTAssertFalse(words.named)
        XCTAssertFalse(words.waits, "without the model nothing waits")

        namer.isAvailable = true
        words = AppModel.describedWords(for: flexing, namer: namer)
        XCTAssertEqual(words.phrase, "flexing", "the rule's phrase until the model answers")
        XCTAssertFalse(words.named)
        XCTAssertTrue(words.waits, "a pose the model was never asked about waits for its name")

        namer.names[flexing.key] = "gun show"
        let name = await namer.name(flexing)
        XCTAssertEqual(name, "gun show")
        words = AppModel.describedWords(for: flexing, namer: namer)
        XCTAssertEqual(words.phrase, "gun show", "its name is searched at once from then on")
        XCTAssertTrue(words.named)
        XCTAssertFalse(words.waits)
        XCTAssertEqual(namer.questions, 1, "and the model isn't asked again")

        let horns = PoseDescription(facts: ["One hand: index and little fingers straight, the others curled."],
                                    phrase: "rock on")
        let noName = await namer.name(horns)
        XCTAssertNil(noName)
        words = AppModel.describedWords(for: horns, namer: namer)
        XCTAssertEqual(words.phrase, "rock on", "no name keeps the rule's phrase")
        XCTAssertFalse(words.named)
        XCTAssertFalse(words.waits, "and doesn't wait again")

        XCTAssertFalse(MoodReadout(word: "rock on", source: .pose).named, "the rule's phrase shows no sparkles")
        XCTAssertTrue(MoodReadout(word: "gun show", source: .faceAndPose, named: true).named)
    }

    @MainActor
    func testSourcesShowTheirOwnAndThePanelOpensOnSearchInAllSources() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let sticker = LibraryItem(
            fileURL: sandbox.file("maya.png"),
            displayName: "Maya — happy",
            kind: .friend,
            tier: .meme,
            source: "Friend sticker",
            addedAt: AppModelTests.march15,
            contentHash: "hash-maya",
            isSticker: true
        )
        let model = try makeModel(in: sandbox, items: [items.march, items.unrelated, sticker])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertEqual(model.source, .all, "the panel opens on All")
        XCTAssertEqual(model.mode, .idle, "and on search: the camera waits for ⌘F")
        XCTAssertFalse(model.faceSearchOn)
        XCTAssertFalse(model.showsFaceColumn)
        XCTAssertEqual(model.gridColumns, 5)
        XCTAssertEqual(Set(model.results.map { $0.item.id }), [items.march.id, items.unrelated.id, sticker.id],
                       "All mixes every kind of your things")

        model.cycleSource(by: 5)
        XCTAssertEqual(model.source, .myStickers)
        XCTAssertEqual(model.results.map { $0.item.id }, [sticker.id])
        XCTAssertEqual(model.focusedPick, .meme(sticker), "the focus goes to the source's first tile")
        XCTAssertEqual(model.layout.pick(at: 0), .meme(sticker))
        XCTAssertNil(model.layout.pick(at: 1))
        XCTAssertEqual(model.copyLabel, "Copy Sticker")

        model.selectSource(.onMyMac)
        XCTAssertEqual(Set(model.results.map { $0.item.id }), [items.march.id, items.unrelated.id],
                       "My Memes shows your images, not stickers")

        model.selectSource(.favorites)
        XCTAssertTrue(model.results.isEmpty, "no favorites yet")
        model.cycleSource(by: -1)
        XCTAssertEqual(model.source, .classicMemes, "Shift-Tab goes back along the menu")
        model.selectSource(.all)
        model.cycleSource(by: -1)
        XCTAssertEqual(model.source, model.menuSources.last, "and wraps around")

        model.selectSource(.giphyGIFs)
        XCTAssertTrue(model.results.isEmpty, "GIPHY GIFs shows none of yours")
        model.panelDidHide()
        model.panelWillShow(previousApp: nil)
        XCTAssertEqual(model.source, .all, "and the panel opens on All again")
    }

    /// KLIPY's terms: its results aren't combined with others'.
    func testSectionsKeepAServicesResultsInRowsOfTheirOwn() throws {
        func gif(_ id: String) throws -> Pick {
            let url = try XCTUnwrap(URL(string: "https://static.klipy.com/\(id).png"))
            return .feed(WebGIF(id: id, title: id, stillURL: url, previewURL: nil, fullURL: url, width: 1, height: 1,
                                pageURL: nil, provider: "KLIPY"), .klipyMemes)
        }
        func own(_ name: String) -> Pick {
            .meme(LibraryItem(fileURL: URL(fileURLWithPath: "/tmp/\(name).png"), displayName: name, kind: .mine,
                              source: "Downloads", contentHash: name))
        }
        let yours = [own("a"), own("b")]
        let klipy = try [gif("k1"), gif("k2"), gif("k3"), gif("k4")]
        let rest = [own("c")]
        let layout = PickerLayout(sectioned: [SectionPicks(picks: yours),
                                              SectionPicks(title: "From KLIPY", service: .klipy, picks: klipy),
                                              SectionPicks(title: "More", picks: rest)],
                                  columns: 3, message: nil, title: "Recent")
        XCTAssertEqual(layout.rows.counts, [2, 3, 1, 1], "each section starts a row")
        XCTAssertNil(layout.section(startingAt: 0), "the first is under the grid's own title")
        XCTAssertEqual(layout.section(startingAt: 1)?.service, .klipy)
        XCTAssertEqual(layout.section(startingAt: 3)?.title, "More")
        XCTAssertEqual(klipy.first?.copyNoun, "Image", "a KLIPY meme is a still picture")

        let loading = PickerLayout(sectioned: [SectionPicks(picks: yours),
                                               SectionPicks(title: "From KLIPY", service: .klipy, picks: [], isLoading: true)],
                                   columns: 3, message: nil, title: "Recent")
        XCTAssertTrue(loading.isLoading)
        XCTAssertEqual(loading.section(startingAt: 1)?.title, "From KLIPY", "its placeholders are under its title")
    }

    @MainActor
    func testTheMenusListSourcesAndActions() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let model = try makeModel(in: sandbox, items: [items.march, items.unrelated])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.toggleMenu(.sources)
        XCTAssertEqual(model.menu, .sources)
        XCTAssertEqual(Array(model.menuRows.map(\.title).prefix(7)),
                       ["All", "GIFs", "Stickers", "Memes", "Favorites", "My Stickers", "My Memes"],
                       "kinds, not services")
        XCTAssertEqual(model.menuRows.map(\.id), model.menuSources.map(\.rawValue))
        XCTAssertEqual(model.menuRows.first?.isChecked, true, "All is checked")
        XCTAssertEqual(model.menuRows.filter(\.startsGroup).count, 2, "a line between each group")
        model.menuQuery = "my m"
        XCTAssertEqual(model.menuRows.map(\.title), ["My Memes"])
        model.performMenuRow()
        XCTAssertNil(model.menu, "picking a source closes the menu")
        XCTAssertEqual(model.source, .onMyMac)

        XCTAssertNotNil(model.focusedPick)
        model.toggleMenu(.actions)
        XCTAssertEqual(model.menu, .actions)
        XCTAssertEqual(model.actions.joined().first, .copy)
        XCTAssertTrue(model.actions.joined().contains(.showInFinder), "your own files show in Finder")
        XCTAssertFalse(model.actions.joined().contains(.copyLink), "they have no link")
        XCTAssertTrue(model.handleEscape(), "Esc closes the menu first")
        XCTAssertNil(model.menu)
    }

    @MainActor
    func testAStickerCanBeDeletedFromTheCollection() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        let stickers = try sandbox.directory("Library/Stickers")
        let fileURL = stickers.appendingPathComponent("sticker-clip.png", isDirectory: false)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileURL)
        let sticker = LibraryItem(
            fileURL: fileURL,
            displayName: "Me — shocked",
            kind: .mine,
            tier: .meme,
            source: "Camera",
            addedAt: AppModelTests.march15,
            contentHash: "hash-clip",
            isSticker: true
        )
        let model = try makeModel(in: sandbox, items: [items.march, sticker])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertFalse(model.canDeleteSticker(.meme(items.march)), "a picture is not a sticker")
        model.selectSource(.myStickers)
        XCTAssertEqual(model.focusedPick, .meme(sticker))
        XCTAssertTrue(model.canDeleteSticker(.meme(sticker)))
        XCTAssertEqual(model.actions.last, [.delete], "⌘K offers Delete Sticker last")
        model.toggleSaved(.meme(sticker))
        XCTAssertTrue(model.isSaved(.meme(sticker)))

        model.removeSticker(id: sticker.id)
        XCTAssertTrue(model.results.isEmpty, "its tile goes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path), "and its file")
        XCTAssertFalse(model.savedIDs.contains(sticker.id), "and it leaves Favorites")
        XCTAssertFalse(model.canDeleteSticker(.meme(sticker)))
    }

    @MainActor
    func testAPictureOfYoursCanBeDeletedToTheTrash() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: items.march.fileURL)
        let model = try makeModel(in: sandbox, items: [items.march, items.unrelated])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertTrue(model.canDeleteImage(.meme(items.march)))
        XCTAssertTrue(model.canDelete(.meme(items.march)))
        var packed = items.march
        packed.kind = .pack
        XCTAssertFalse(model.canDeleteImage(.meme(packed)), "only your own")
        model.selectSource(.onMyMac)
        XCTAssertNotNil(model.focusedPick)
        XCTAssertEqual(model.actions.last, [.delete], "⌘K offers Delete Image last")
        model.toggleSaved(.meme(items.march))

        try model.removeImage(id: items.march.id)
        XCTAssertFalse(model.results.contains { $0.item.id == items.march.id }, "its tile goes")
        XCTAssertFalse(FileManager.default.fileExists(atPath: items.march.fileURL.path), "its file goes to the Trash")
        XCTAssertFalse(model.savedIDs.contains(items.march.id), "and it leaves Favorites")
        XCTAssertFalse(model.canDelete(.meme(items.march)))
    }

    /// A recent or favorite whose file was moved or deleted outside MemeMe is forgotten, not left as a blank tile;
    /// one on a disk that isn't connected, or evicted by iCloud, is kept.
    @MainActor
    func testAPictureWhoseFileIsGoneIsForgotten() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let items = fixtures(in: sandbox)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: items.march.fileURL)
        // items.unrelated has no file in a folder that exists: moved or deleted.
        var offDisk = items.january
        offDisk.fileURL = URL(fileURLWithPath: "/Volumes/Not Plugged In/Memes/IMG_0001.png")
        let evicted = LibraryItem(
            fileURL: sandbox.file("Screenshot evicted.png"),
            displayName: "Screenshot evicted",
            kind: .mine,
            tier: .meme,
            source: "Desktop",
            addedAt: AppModelTests.march15,
            fileModifiedAt: AppModelTests.march15,
            contentHash: "hash-evicted"
        )
        try Data().write(to: sandbox.file(".Screenshot evicted.png.icloud"))
        let model = try makeModel(in: sandbox, items: [items.march, items.unrelated, offDisk, evicted],
                                  writesFiles: false)

        // Opening the panel: Recent fills with the newest, none of them sent or starred.
        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertFalse(model.results.contains { $0.item.id == items.unrelated.id }, "no blank tile in Recent")
        XCTAssertTrue(model.results.contains { $0.item.id == items.march.id })
        XCTAssertNil(model.store.item(id: items.unrelated.id), "a moved or deleted file is forgotten")
        XCTAssertNotNil(model.store.item(id: items.march.id), "one that is there stays")
        XCTAssertNotNil(model.store.item(id: offDisk.id), "one on a disk that isn't connected stays")
        XCTAssertNotNil(model.store.item(id: evicted.id), "one iCloud evicted stays")
    }

    /// When the file can't go to the Trash, nothing is forgotten: the next scan would otherwise find it again.
    @MainActor
    func testAPictureThatCantBeTrashedIsKept() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let locked = try sandbox.directory("Locked")
        let fileURL = locked.appendingPathComponent("stuck.png", isDirectory: false)
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileURL)
        let picture = LibraryItem(
            fileURL: fileURL,
            displayName: "Stuck",
            kind: .mine,
            tier: .meme,
            source: "Locked",
            addedAt: AppModelTests.march15,
            fileModifiedAt: AppModelTests.march15,
            contentHash: "hash-stuck"
        )
        let model = try makeModel(in: sandbox, items: [picture])
        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.toggleSaved(.meme(picture))

        // A folder the file can't be moved out of.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        XCTAssertThrowsError(try model.removeImage(id: picture.id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "the file stays")
        XCTAssertNotNil(model.store.item(id: picture.id), "and MemeMe keeps it")
        XCTAssertTrue(model.savedIDs.contains(picture.id), "still a favorite")
        XCTAssertTrue(model.canDelete(.meme(picture)))
    }

    /// My Stickers with groups: chips (All, each group, Ungrouped), a row per group then Ungrouped, each from its own
    /// row, so the arrow keys and ⌘1–⌘9 skip where a row ends early; a chip shows one group; ⌘K files a sticker.
    @MainActor
    func testMyStickersShowsARowPerGroupThenUngrouped() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let folder = try sandbox.directory("Library/Stickers")
        func sticker(_ name: String, day: Double) throws -> LibraryItem {
            let fileURL = folder.appendingPathComponent("sticker-\(name).png", isDirectory: false)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileURL)
            return LibraryItem(fileURL: fileURL, displayName: name, kind: .mine, tier: .meme, source: "Camera",
                               addedAt: AppModelTests.march15.addingTimeInterval(day * 86_400),
                               contentHash: "hash-\(name)", isSticker: true)
        }
        let a = try sticker("a", day: 0)
        let b = try sticker("b", day: 1)
        let c = try sticker("c", day: 2)
        let d = try sticker("d", day: 3)
        let model = try makeModel(in: sandbox, items: [a, b, c, d])
        var recents = model.store.recents
        let reactions = try XCTUnwrap(recents.addGroup(named: "Reactions"))
        let work = try XCTUnwrap(recents.addGroup(named: "Work"))
        recents.setSticker(a.id, inGroup: reactions.id, true)
        recents.setSticker(b.id, inGroup: reactions.id, true)
        recents.setSticker(a.id, inGroup: work.id, true)
        model.store.recents = recents

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        model.selectSource(.myStickers)
        XCTAssertEqual(model.groupChips.map(\.title), ["All", "Reactions", "Work", "Ungrouped"])
        XCTAssertEqual(model.groupChips.map(\.count), [nil, 2, 1, 2])

        let layout = model.layout
        XCTAssertEqual(layout.sections.map(\.title), ["Reactions", "Work", "Ungrouped"])
        XCTAssertEqual(layout.sections.map(\.total), [2, 1, 2])
        XCTAssertEqual(layout.rows.counts, [2, 1, 2], "each group starts on its own row")
        XCTAssertEqual(layout.pick(at: 0), .meme(b), "a group's latest filed first")
        XCTAssertEqual(layout.pick(at: 1), .meme(a))
        XCTAssertNil(layout.pick(at: 2), "the row ends early")
        XCTAssertEqual(layout.pick(at: 5), .meme(a), "a sticker in two groups shows in both")
        XCTAssertEqual(layout.pick(at: 10), .meme(d), "Ungrouped, newest first")
        XCTAssertEqual(layout.pick(at: 11), .meme(c))
        XCTAssertEqual(layout.slot(ofTile: 2), 5, "⌘3 is the third tile, past the gap")
        XCTAssertEqual(model.focusedPick, .meme(b))
        model.moveFocus(dx: 0, dy: 1)
        XCTAssertEqual(model.focusedPick, .meme(a), "down goes to the next group's row")

        model.selectGroupFilter(.group(reactions.id))
        XCTAssertTrue(model.layout.sections.isEmpty, "one group: a plain grid")
        XCTAssertEqual(model.layout.title, "Reactions")
        XCTAssertEqual(Set(model.results.map { $0.item.id }), [a.id, b.id])
        model.selectGroupFilter(.ungrouped)
        XCTAssertEqual(Set(model.results.map { $0.item.id }), [c.id, d.id])
        model.selectGroupFilter(.all)

        model.hover(index: 10)
        XCTAssertEqual(model.focusedPick, .meme(d))
        model.toggleMenu(.actions)
        let groupRows = model.menuRows.filter { $0.id.hasPrefix(AppModel.groupRowPrefix) }
        XCTAssertEqual(groupRows.map(\.title), ["Reactions", "Work"], "⌘K lists the groups")
        XCTAssertEqual(groupRows.first?.heading, "Groups")
        XCTAssertEqual(groupRows.map(\.isChecked), [false, false])
        XCTAssertTrue(model.menuRows.contains { $0.id == AppModel.newGroupRowID })
        let workRow = try XCTUnwrap(model.menuRows.firstIndex { $0.id == AppModel.groupRowPrefix + work.id.uuidString })
        model.performMenuRow(at: workRow)
        XCTAssertEqual(model.store.recents.group(id: work.id)?.stickerIDs, [d.id, a.id], "filed first")
        XCTAssertEqual(model.layout.sections.map(\.total), [2, 2, 1])
        XCTAssertEqual(model.focusedPick, .meme(d), "the focus stays on it")

        model.selectSource(.all)
        model.selectSource(.myStickers)
        XCTAssertEqual(model.groupFilter, .all, "the source opens on All")

        model.removeSticker(id: d.id)
        XCTAssertEqual(model.store.recents.group(id: work.id)?.stickerIDs, [a.id], "a deleted sticker leaves its groups")
    }

    /// My Stickers offers groups it can see (here: three clips read as "shocked"), and a saved search is a live group
    /// that fills itself with what its words match and takes no filing.
    @MainActor
    func testMyStickersSuggestsGroupsAndKeepsLiveGroups() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let folder = try sandbox.directory("Library/Stickers")
        func sticker(_ name: String, day: Double, labels: [String] = []) throws -> LibraryItem {
            let fileURL = folder.appendingPathComponent("sticker-\(UUID().uuidString).png", isDirectory: false)
            try Data([0x89, 0x50, 0x4E, 0x47]).write(to: fileURL)
            return LibraryItem(fileURL: fileURL, displayName: name, kind: .mine, tier: .meme, source: "Camera",
                               addedAt: AppModelTests.march15.addingTimeInterval(day * 86_400),
                               contentHash: "hash-\(name)-\(day)", isSticker: true, labels: labels)
        }
        let shocked = try (0..<3).map { try sticker("You — shocked", day: Double($0)) }
        let cat = try sticker("Judging Cat", day: 5, labels: ["cat"])
        let loaf = try sticker("Loaf", day: 6, labels: ["cat"])
        let model = try makeModel(in: sandbox, items: shocked + [cat, loaf])

        model.panelWillShow(previousApp: nil)
        defer {
            model.panelDidHide()
            model.saveNow()
        }
        XCTAssertTrue(model.groupSuggestions.isEmpty, "only over My Stickers")
        model.selectSource(.myStickers)
        let suggestion = try XCTUnwrap(model.groupSuggestions.first)
        XCTAssertEqual(suggestion.name, "Shocked")
        XCTAssertEqual(Set(suggestion.stickerIDs), Set(shocked.map(\.id)))
        model.dismissSuggestion(suggestion)
        XCTAssertTrue(model.groupSuggestions.isEmpty, "Not Now hides it")
        XCTAssertNil(model.savableSearch, "nothing is searched")

        var recents = model.store.recents
        let cats = try XCTUnwrap(recents.addLiveGroup(named: "Cats", query: "cat"))
        let work = try XCTUnwrap(recents.addGroup(named: "Work"))
        model.store.recents = recents
        model.panelDidHide()
        model.panelWillShow(previousApp: nil)
        model.selectSource(.myStickers)
        XCTAssertEqual(model.groupChips.map(\.title), ["All", "Cats", "Work", "Ungrouped"])
        XCTAssertEqual(model.groupChips.map(\.isLive), [false, true, false, false])
        XCTAssertEqual(model.groupChips.map(\.count), [nil, 2, 0, 3], "the live group counts what its words match")
        XCTAssertEqual(model.layout.sections.map(\.title), ["Cats", "Ungrouped"])
        XCTAssertEqual(model.layout.pick(at: 0), .meme(loaf), "newest first")

        model.selectGroupFilter(.group(cats.id))
        XCTAssertEqual(Set(model.results.map { $0.item.id }), [cat.id, loaf.id])
        model.hover(index: 0)
        model.toggleMenu(.actions)
        let groupRows = model.menuRows.filter { $0.id.hasPrefix(AppModel.groupRowPrefix) }
        XCTAssertEqual(groupRows.map(\.title), ["Work"], "nothing is filed in a live group from ⌘K")
        model.closeMenu()
        model.toggleGroup(cats.id, forSticker: shocked[0].id)
        XCTAssertEqual(model.store.recents.group(id: cats.id)?.stickerIDs, [], "or anywhere else")
        XCTAssertNotNil(work)
    }

    @MainActor
    func testEscapeWithNothingToClearCloses() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try makeModel(in: sandbox, items: [])

        XCTAssertFalse(model.handleEscape(), "With nothing to clear, Esc closes the panel")
    }

    // MARK: - Change Shortcut…

    @MainActor
    func testChangingTheShortcutKeepsItOnlyOnceRegistered() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try makeModel(in: sandbox, items: [])
        let pick = HotKeyShortcut(keyCode: 40, modifiers: HotKeyShortcut.control | HotKeyShortcut.option)   // ⌃⌥K
        var asked: [HotKeyShortcut] = []
        var registers = false
        model.onChangeHotKey = { role, shortcut in
            XCTAssertEqual(role, .panel)
            asked.append(shortcut)
            return registers
        }
        model.setHotKey(.standard, available: true)

        // Taken by another app: nothing changes.
        XCTAssertFalse(model.changeHotKey(to: pick))
        XCTAssertEqual(model.hotKey, .standard)
        XCTAssertEqual(model.store.settings.hotKey, .standard)
        XCTAssertFalse(model.store.settings.hotKeyChosen)

        // The screen cut's keys are never registered for the panel.
        XCTAssertFalse(model.changeHotKey(to: .screenCut))
        XCTAssertEqual(asked, [pick])

        registers = true
        XCTAssertTrue(model.changeHotKey(to: pick))
        XCTAssertEqual(model.hotKey, pick)
        XCTAssertTrue(model.hotKeyAvailable)
        XCTAssertEqual(model.store.settings.hotKey, pick)
        XCTAssertTrue(model.store.settings.hotKeyChosen)
    }

    @MainActor
    func testChangingTheScreenCutShortcut() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try makeModel(in: sandbox, items: [])
        let pick = HotKeyShortcut(keyCode: 7, modifiers: HotKeyShortcut.control | HotKeyShortcut.option)   // ⌃⌥X
        var asked: [HotKeyRole] = []
        model.onChangeHotKey = { role, _ in
            asked.append(role)
            return true
        }
        model.setHotKey(.standard, available: true, for: .panel)
        model.setHotKey(.screenCut, available: false, for: .screenCut)

        // ⌥M is the panel's.
        XCTAssertFalse(model.changeHotKey(.screenCut, to: .standard))
        XCTAssertTrue(model.changeHotKey(.screenCut, to: pick))
        XCTAssertEqual(asked, [.screenCut])
        XCTAssertEqual(model.screenCutHotKey, pick)
        XCTAssertTrue(model.screenCutHotKeyAvailable)
        XCTAssertEqual(model.store.settings.screenCutHotKey, pick)
        XCTAssertEqual(model.hotKey, .standard)
        XCTAssertFalse(model.store.settings.hotKeyChosen)

        // With the screen cut moved, the panel can have ⌥S.
        XCTAssertTrue(model.changeHotKey(.panel, to: .screenCut))
        XCTAssertEqual(model.hotKey, .screenCut)
    }

    @MainActor
    func testResumingTheHotKeysReportsWhichCameBack() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.remove() }
        let model = try makeModel(in: sandbox, items: [])
        var calls: [Bool] = []
        model.onSuspendHotKeys = { suspended in
            calls.append(suspended)
            return [.screenCut]
        }
        model.setHotKey(.standard, available: true, for: .panel)
        model.setHotKey(.screenCut, available: false, for: .screenCut)
        model.suspendHotKeys(true)
        XCTAssertTrue(model.hotKeyAvailable)
        XCTAssertFalse(model.screenCutHotKeyAvailable)
        model.suspendHotKeys(false)
        XCTAssertFalse(model.hotKeyAvailable)
        XCTAssertTrue(model.screenCutHotKeyAvailable)
        XCTAssertEqual(calls, [true, false])
    }
}

import Foundation

/// User preferences and small bits of app state, persisted as settings.json.
public struct AppSettings: Codable, Equatable, Sendable {
    public var hotKeyKeyCode: UInt32 = 46               // kVK_ANSI_M
    public var hotKeyModifiers: UInt32 = 2048           // Carbon optionKey (⌥M)
    /// Set once a shortcut was picked with Change Shortcut…, so a picked ⌃⌘M isn't taken for the old default.
    public var hotKeyChosen: Bool = false
    public var screenCutKeyCode: UInt32 = 1             // kVK_ANSI_S
    public var screenCutModifiers: UInt32 = 2048        // Carbon optionKey (⌥S)
    public var openAtLogin: Bool = true
    public var stickerPolicy: StickerPolicy = .automatic
    public var groupFaces: Bool? = nil                  // nil = not asked yet
    public var watchedFolders: [String] = []            // standardized paths
    public var collectingPausedUntil: Date? = nil
    public var webDiscoverEnabled: Bool = true
    public var giphyAPIKey: String? = nil               // overrides Info.plist GiphyAPIKey
    public var klipyAPIKey: String? = nil               // overrides Info.plist KlipyAPIKey
    /// Where the GIFs and Stickers sources come from (menu-bar icon → GIFs From); nil = GIPHY, or KLIPY when only it
    /// has a key (`GIFService.resolved`).
    public var gifService: GIFService? = nil
    public var hasCompletedFirstRun: Bool = false
    public var libraryOfferDismissals: Int = 0
    public var libraryOfferAccepted: Bool = false
    public var baseline: RestingBaseline = RestingBaseline()
    public var skippedUpdateBuild: Int? = nil           // the build whose panel line got "Not now"
    /// Which ranker a held face uses: the emotion model (default) or the face-geometry ranker.
    /// No menu item; `defaults write com.mememe.app MatchingModel classic` (or `emotion`) sets it at the next launch.
    public var matchingModel: MatchingModel = .emotion

    /// The shortcut before ⌥M (⌃⌘M: Carbon controlKey | cmdKey). A saved ⌃⌘M that nobody picked (`hotKeyChosen`
    /// false: from before Change Shortcut…) is the old default and moves to the new one.
    static let legacyHotKeyModifiers: UInt32 = 4352

    public init() {}

    /// The panel's shortcut, from `hotKeyKeyCode` and `hotKeyModifiers`.
    public var hotKey: HotKeyShortcut {
        get { HotKeyShortcut(keyCode: hotKeyKeyCode, modifiers: hotKeyModifiers) }
        set {
            hotKeyKeyCode = newValue.keyCode
            hotKeyModifiers = newValue.modifiers
        }
    }

    /// The screen cut's shortcut, from `screenCutKeyCode` and `screenCutModifiers`.
    public var screenCutHotKey: HotKeyShortcut {
        get { HotKeyShortcut(keyCode: screenCutKeyCode, modifiers: screenCutModifiers) }
        set {
            screenCutKeyCode = newValue.keyCode
            screenCutModifiers = newValue.modifiers
        }
    }

    public func shortcut(for role: HotKeyRole) -> HotKeyShortcut {
        switch role {
        case .panel: return hotKey
        case .screenCut: return screenCutHotKey
        }
    }

    /// Keeps a shortcut picked with Change Shortcut… (for the panel, also `hotKeyChosen`).
    public mutating func setShortcut(_ shortcut: HotKeyShortcut, for role: HotKeyRole) {
        switch role {
        case .panel:
            hotKey = shortcut
            hotKeyChosen = true
        case .screenCut:
            screenCutHotKey = shortcut
        }
    }

    // MARK: Codable (every key optional; missing or malformed keys keep their defaults)

    private enum CodingKeys: String, CodingKey {
        case hotKeyKeyCode, hotKeyModifiers, hotKeyChosen, screenCutKeyCode, screenCutModifiers, openAtLogin, stickerPolicy, groupFaces, watchedFolders, collectingPausedUntil
        case webDiscoverEnabled, giphyAPIKey, klipyAPIKey, gifService, hasCompletedFirstRun, libraryOfferDismissals, libraryOfferAccepted, baseline
        case skippedUpdateBuild, matchingModel
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        hotKeyKeyCode = container.decodeLenient(UInt32.self, forKey: .hotKeyKeyCode, default: defaults.hotKeyKeyCode)
        hotKeyModifiers = container.decodeLenient(UInt32.self, forKey: .hotKeyModifiers, default: defaults.hotKeyModifiers)
        hotKeyChosen = container.decodeLenient(Bool.self, forKey: .hotKeyChosen, default: defaults.hotKeyChosen)
        if !hotKeyChosen && hotKeyKeyCode == defaults.hotKeyKeyCode && hotKeyModifiers == AppSettings.legacyHotKeyModifiers {
            hotKeyModifiers = defaults.hotKeyModifiers
        }
        screenCutKeyCode = container.decodeLenient(UInt32.self, forKey: .screenCutKeyCode, default: defaults.screenCutKeyCode)
        screenCutModifiers = container.decodeLenient(UInt32.self, forKey: .screenCutModifiers, default: defaults.screenCutModifiers)
        openAtLogin = container.decodeLenient(Bool.self, forKey: .openAtLogin, default: defaults.openAtLogin)
        stickerPolicy = container.decodeLenient(StickerPolicy.self, forKey: .stickerPolicy, default: defaults.stickerPolicy)
        groupFaces = container.decodeLenientIfPresent(Bool.self, forKey: .groupFaces)
        watchedFolders = container.decodeLenient([String].self, forKey: .watchedFolders, default: defaults.watchedFolders)
        collectingPausedUntil = container.decodeLenientIfPresent(Date.self, forKey: .collectingPausedUntil)
        webDiscoverEnabled = container.decodeLenient(Bool.self, forKey: .webDiscoverEnabled, default: defaults.webDiscoverEnabled)
        giphyAPIKey = container.decodeLenientIfPresent(String.self, forKey: .giphyAPIKey)
        klipyAPIKey = container.decodeLenientIfPresent(String.self, forKey: .klipyAPIKey)
        gifService = container.decodeLenientIfPresent(GIFService.self, forKey: .gifService)
        hasCompletedFirstRun = container.decodeLenient(Bool.self, forKey: .hasCompletedFirstRun, default: defaults.hasCompletedFirstRun)
        libraryOfferDismissals = container.decodeLenient(Int.self, forKey: .libraryOfferDismissals, default: defaults.libraryOfferDismissals)
        libraryOfferAccepted = container.decodeLenient(Bool.self, forKey: .libraryOfferAccepted, default: defaults.libraryOfferAccepted)
        baseline = container.decodeLenient(RestingBaseline.self, forKey: .baseline, default: defaults.baseline)
        skippedUpdateBuild = container.decodeLenientIfPresent(Int.self, forKey: .skippedUpdateBuild)
        matchingModel = container.decodeLenient(MatchingModel.self, forKey: .matchingModel, default: defaults.matchingModel)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hotKeyKeyCode, forKey: .hotKeyKeyCode)
        try container.encode(hotKeyModifiers, forKey: .hotKeyModifiers)
        try container.encode(hotKeyChosen, forKey: .hotKeyChosen)
        try container.encode(screenCutKeyCode, forKey: .screenCutKeyCode)
        try container.encode(screenCutModifiers, forKey: .screenCutModifiers)
        try container.encode(openAtLogin, forKey: .openAtLogin)
        try container.encode(stickerPolicy, forKey: .stickerPolicy)
        try container.encodeIfPresent(groupFaces, forKey: .groupFaces)
        try container.encode(watchedFolders, forKey: .watchedFolders)
        try container.encodeIfPresent(collectingPausedUntil, forKey: .collectingPausedUntil)
        try container.encode(webDiscoverEnabled, forKey: .webDiscoverEnabled)
        try container.encodeIfPresent(giphyAPIKey, forKey: .giphyAPIKey)
        try container.encodeIfPresent(klipyAPIKey, forKey: .klipyAPIKey)
        try container.encodeIfPresent(gifService, forKey: .gifService)
        try container.encode(hasCompletedFirstRun, forKey: .hasCompletedFirstRun)
        try container.encode(libraryOfferDismissals, forKey: .libraryOfferDismissals)
        try container.encode(libraryOfferAccepted, forKey: .libraryOfferAccepted)
        try container.encode(baseline, forKey: .baseline)
        try container.encodeIfPresent(skippedUpdateBuild, forKey: .skippedUpdateBuild)
        try container.encode(matchingModel, forKey: .matchingModel)
    }
}

import Foundation

/// Where the panel's results come from: the source menu beside the search field. All mixes everything and is what
/// the panel opens on; the others show one place each: GIFs or stickers from the web (GIPHY's or KLIPY's, by the
/// `GIFService` setting), the classic memes, your favorites, your stickers, what MemeMe found on this Mac, or the
/// emoji you made. The menu lists `menu(gifService:showsEmoji:)`, not every case.
public enum PickerSource: String, CaseIterable, Sendable {
    case all, favorites, onMyMac, myStickers, emoji, giphyGIFs, giphyStickers, klipyGIFs, klipyStickers, classicMemes

    /// The `source` of an emoji made with Image Playground (Make emoji): a sticker of yours, shown in Emoji too.
    public static let madeEmojiSource = "Made"

    /// What the menu and the source button call it: by kind (GIFs, Stickers, Memes), not by the service behind it;
    /// the GIF service is a setting (`GIFService`).
    public var title: String {
        switch self {
        case .all: return "All"
        case .favorites: return "Favorites"
        case .onMyMac: return "My Memes"
        case .myStickers: return "My Stickers"
        case .emoji: return "My Emoji"
        case .giphyGIFs, .klipyGIFs: return "GIFs"
        case .giphyStickers, .klipyStickers: return "Stickers"
        case .classicMemes: return "Memes"
        }
    }

    /// The menu's groups, separated by a line: everything; the web's (GIFs, stickers, the classic memes); yours.
    public var group: Int {
        switch self {
        case .all: return 0
        case .giphyGIFs, .giphyStickers, .klipyGIFs, .klipyStickers, .classicMemes: return 1
        case .favorites, .onMyMac, .myStickers, .emoji: return 2
        }
    }

    /// The sources the menu lists, in order: All; GIFs, Stickers and Memes (GIFs and stickers from `gifService`);
    /// Favorites, My Stickers, My Memes, and My Emoji when `showsEmoji`.
    public static func menu(gifService: GIFService, showsEmoji: Bool) -> [PickerSource] {
        var sources: [PickerSource] = [.all, .giphyGIFs, .giphyStickers, .classicMemes, .favorites, .myStickers, .onMyMac]
        if showsEmoji { sources.append(.emoji) }
        return sources.map { $0.from(gifService) }
    }

    /// The same kind from `service`: GIPHY GIFs and KLIPY GIFs swap, and so do their stickers; the rest are themselves.
    public func from(_ service: GIFService) -> PickerSource {
        switch (self, service) {
        case (.klipyGIFs, .giphy): return .giphyGIFs
        case (.giphyGIFs, .klipy): return .klipyGIFs
        case (.klipyStickers, .giphy): return .giphyStickers
        case (.giphyStickers, .klipy): return .klipyStickers
        default: return self
        }
    }

    /// The source `offset` places along `sources` (the menu's), wrapping around (Tab and Shift-Tab). A source the
    /// list doesn't have counts from its first.
    public func cycled(by offset: Int, in sources: [PickerSource]) -> PickerSource {
        guard !sources.isEmpty else { return self }
        let index = sources.firstIndex(of: self) ?? 0
        let count = sources.count
        return sources[((index + offset) % count + count) % count]
    }

    /// Whether the source shows your things of `kind`: every kind in All Sources and Favorites (which shows only what
    /// you starred); On My Mac your images and GIFs; My Stickers your stickers and your friends'; Emoji stickers (only
    /// the ones you made: `shows(item:)`); none on the web's.
    public func shows(_ kind: TileKind) -> Bool {
        switch self {
        case .all, .favorites: return true
        case .onMyMac: return kind != .sticker
        case .myStickers, .emoji: return kind == .sticker
        case .giphyGIFs, .giphyStickers, .klipyGIFs, .klipyStickers, .classicMemes: return false
        }
    }

    /// Whether the source shows `item`, one of your things: its kind (`shows(_:)`), and in Emoji only the emoji you
    /// made with Make emoji.
    public func shows(item: LibraryItem) -> Bool {
        guard shows(TileKind(item)) else { return false }
        return self != .emoji || item.source == PickerSource.madeEmojiSource
    }

    /// Shows any of your own things.
    public var showsOwn: Bool {
        switch self {
        case .all, .favorites, .onMyMac, .myStickers, .emoji: return true
        case .giphyGIFs, .giphyStickers, .klipyGIFs, .klipyStickers, .classicMemes: return false
        }
    }

    /// One of GIPHY's: its glyph is GIPHY's letter.
    public var isGiphy: Bool { self == .giphyGIFs || self == .giphyStickers }

    /// One of KLIPY's: its glyph is KLIPY's letter.
    public var isKlipy: Bool { self == .klipyGIFs || self == .klipyStickers }

    /// The letter a web service's source shows instead of a symbol: "G" for GIPHY's, "K" for KLIPY's.
    public var letter: String? {
        if isGiphy { return "G" }
        if isKlipy { return "K" }
        return nil
    }

    public var showsGiphyGIFs: Bool { self == .all || self == .giphyGIFs }
    public var showsGiphyStickers: Bool { self == .giphyStickers }
    public var showsTemplates: Bool { self == .all || self == .classicMemes }
}

/// Where the GIFs and Stickers sources come from: GIPHY or KLIPY. A setting, so the menu names kinds, not services.
public enum GIFService: String, Codable, CaseIterable, Sendable {
    case giphy, klipy

    /// The service the GIFs and Stickers sources use: the one picked (`preferred`) while it has a key, else GIPHY
    /// with a key, else KLIPY with a key, else GIPHY (whose sources then say to set a key).
    public static func resolved(preferred: GIFService?, giphyHasKey: Bool, klipyHasKey: Bool) -> GIFService {
        func hasKey(_ service: GIFService) -> Bool { service == .giphy ? giphyHasKey : klipyHasKey }
        if let preferred, hasKey(preferred) { return preferred }
        if giphyHasKey { return .giphy }
        if klipyHasKey { return .klipy }
        return .giphy
    }
}

/// What one of your things is, for the sources: a sticker (cut out), a GIF (animated) or a meme (a still image).
public enum TileKind: Equatable, Sendable {
    case sticker, gif, meme

    public init(_ item: LibraryItem) {
        if item.isSticker {
            self = .sticker
        } else if item.isAnimated {
            self = .gif
        } else {
            self = .meme
        }
    }
}

/// All Sources' first row: your things mixed with the classic memes.
public enum ForYouMix {
    public enum Pick: Equatable, Sendable {
        /// An index into your ranked things.
        case own(Int)
        /// An index into the classic memes, in their order.
        case template(Int)
    }

    /// `slots` tiles from your things (`own`: their kinds, best match first) and the classic memes (`templates` of
    /// them). Your best match comes first and the rest keep their rank, but a sticker and a meme are among them when
    /// your things have one (the lowest-ranked of a kind shown twice makes room); the last slot is a classic meme
    /// when your things would fill the row; classic memes fill what your things don't.
    public static func row(own: [TileKind], templates: Int, slots: Int) -> [Pick] {
        guard slots > 0 else { return [] }
        // Your best match always leads, so a lone slot is never a classic meme's.
        let reserved = templates > 0 && slots > 1 && own.count >= slots ? 1 : 0
        var chosen = Array(0..<min(own.count, slots - reserved))
        for wanted in [TileKind.sticker, .meme] {
            guard !chosen.contains(where: { own[$0] == wanted }),
                  let candidate = own.indices.first(where: { own[$0] == wanted && !chosen.contains($0) }),
                  let victim = chosen.indices.dropFirst().reversed().first(where: { position in
                      let kind = own[chosen[position]]
                      return chosen.filter { own[$0] == kind }.count > 1
                  }) else { continue }
            chosen[victim] = candidate
            chosen.sort()
        }
        let fill = min(max(0, slots - chosen.count), max(0, templates))
        return chosen.map { Pick.own($0) } + (0..<fill).map { Pick.template($0) }
    }
}

/// All Sources on open: your recent picks mixed with what's trending on GIPHY and Imgflip's most popular classic
/// memes, so the home page is never only yours. The three take turns (yours, a GIF, a classic meme, yours…), each in
/// its own order, your most recent first; when one runs out the others keep taking turns.
public enum HomeMix {
    public enum Pick: Equatable, Sendable {
        /// An index into your recent things.
        case own(Int)
        /// An index into GIPHY's trending GIFs.
        case gif(Int)
        /// An index into the popular classic memes.
        case template(Int)
    }

    public static func picks(own: Int, gifs: Int, templates: Int) -> [Pick] {
        let counts = [max(0, own), max(0, gifs), max(0, templates)]
        var next = [0, 0, 0]
        var picks: [Pick] = []
        picks.reserveCapacity(counts.reduce(0, +))
        while next != counts {
            for lane in 0..<3 where next[lane] < counts[lane] {
                let index = next[lane]
                next[lane] += 1
                switch lane {
                case 0: picks.append(.own(index))
                case 1: picks.append(.gif(index))
                default: picks.append(.template(index))
                }
            }
        }
        return picks
    }
}

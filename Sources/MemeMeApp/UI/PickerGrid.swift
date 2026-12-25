import AppKit
import MemeMeCore
import SwiftUI

/// The grid under the search field (`AppModel.layout`): a title over it ("Recent", "Matching your face · shocked"),
/// then every pick, 5 to a row (4 beside the camera's column), each with its name and where it is from under it. It
/// scrolls; the arrow keys move the focus and the grid follows it. GIPHY's credit sits beside the title while GIPHY's
/// GIFs or stickers show. With nothing to show, it says why.
struct PickerGrid: View {
    @ObservedObject var model: AppModel

    /// "Look in Documents…" was clicked: gone at once, before the indexer reports the folder.
    @State private var documentsAdded = false

    private let headerHeight: CGFloat = 24
    /// The panel's one gutter: the title and the tiles sit this far in from the grid's scroll view, whose edges clip, so
    /// the focus ring, its glow and the hover lift always fit.
    private let gutter: CGFloat = Theme.gridPadding
    private let titleHeight: CGFloat = 16
    private let titleSpacing: CGFloat = 8

    init(model: AppModel) {
        _model = ObservedObject(wrappedValue: model)
    }

    var body: some View {
        let layout = model.layout
        let width = gridWidth
        // The tiles sit a gutter in from the scroll view's edges, which clip: the ring, its glow and the hover lift fit.
        let size = tileSize(width: width - 2 * gutter, columns: layout.columns)
        VStack(alignment: .leading, spacing: 0) {
            if model.source == .myStickers {
                StickerGroupBar(model: model)
            }
            // My Stickers' rows per group carry their own titles.
            if !layout.title.isEmpty {
                header(layout)
            }
            // The Emoji section's options for the words typed, over your emoji until one is kept.
            if let words = model.emojiCandidateWords {
                EmojiOptionsStrip(model: model, words: words,
                                  tileSize: tileSize(width: width - 2 * gutter - 16, columns: layout.columns))
                    .padding(.horizontal, gutter - 8)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
            }
            if layout.picks.isEmpty && !layout.isLoading {
                emptyState(layout)
            } else {
                grid(layout, size: size)
            }
        }
        .frame(width: width, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: layout.title.isEmpty ? "My Stickers" : layout.title))
    }

    /// The grid's width, gutters included: the panel's, less the camera's column while it shows.
    private var gridWidth: CGFloat {
        model.showsFaceColumn ? Theme.panelWidth - Theme.faceColumnWidth : Theme.panelWidth
    }

    private func tileSize(width: CGFloat, columns: Int) -> CGFloat {
        let count = CGFloat(max(1, columns))
        return floor((width - (count - 1) * Theme.gridSpacing) / count)
    }

    // MARK: Header

    private func header(_ layout: PickerLayout) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: layout.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.mutedText)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let words = model.makingEmoji {
                MakeEmojiLabel(title: "Making “\(words)”…", isBusy: true)
                    .accessibilityElement(children: .combine)
            } else if let words = model.emojiOffer {
                Button {
                    model.makeEmoji()
                } label: {
                    MakeEmojiLabel(title: "Make “\(words)”", isBusy: false)
                }
                .buttonStyle(.plain)
                .help("Make a sticker of “\(words)” with Image Playground, on this Mac. It is saved to My Stickers and copied.")
            }
            if model.savableSearch != nil {
                Button {
                    model.saveSearchAsGroup()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Theme.accent)
                        Text("Save as Group")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.glassFillStrong))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Keep this search as a group that fills itself with the stickers it matches")
            }
            if showsLookInDocuments {
                Button("Look in Documents…") {
                    guard let url = documentsURL else { return }
                    documentsAdded = true
                    model.indexer.addWatchedFolders([url])
                }
                .buttonStyle(PanelLinkButtonStyle(fontSize: 11))
            } else if model.source.showsOwn && model.source != .emoji && !model.hasMemes && model.offersFindMyMemes {
                Button("Find my memes") {
                    model.findMyMemes()
                }
                .buttonStyle(PanelLinkButtonStyle(fontSize: 11))
                .help("Collect the memes in Downloads, Desktop and your screenshots")
            }
            // A section of the web's carries its own credit.
            if layout.sections.isEmpty {
                if layout.showsGiphy { PoweredByGiphyMark() }
                if layout.showsKlipy { PoweredByKlipyMark() }
            }
        }
        .padding(.horizontal, gutter)
        .frame(height: headerHeight)
    }

    private var documentsURL: URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.standardizedFileURL
    }

    private var showsLookInDocuments: Bool {
        guard model.mode == .text, model.source.showsOwn, model.source != .emoji, !documentsAdded, model.results.count < Theme.columns,
              let url = documentsURL else { return false }
        return !model.indexer.isWatching(url)
    }

    // MARK: Grid

    private func grid(_ layout: PickerLayout, size: CGFloat) -> some View {
        let columns = layout.columns
        let filledRows = layout.rows.counts.count
        // While more is on its way, placeholders finish the last row (the loading section's, if any) and add one more.
        let rowCount = layout.isLoading ? filledRows + 1 : filledRows
        // While ⌘ is held: the slots ⌘1–⌘9 pick, in order.
        let numbered = model.showsTileNumbers ? (0..<9).compactMap { layout.slot(ofTile: $0) } : []
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                // Lazy: only the rows in view (two and a peek) are built and load their pictures; the rest as they
                // scroll in. Rows keep their ids, so scrolling to the focused row still works.
                // Each row carries half the row spacing above and below it: the room the focus ring and the hover
                // lift need past a tile's edge. Scrolling to the focused row then brings that room into view too, so
                // the ring is never clipped at the top or bottom.
                LazyVStack(alignment: .leading, spacing: 0) {
                    // My Stickers' All, nothing searched: the groups MemeMe offers to make, above the rows.
                    let suggestions = model.groupSuggestions
                    if !suggestions.isEmpty {
                        GroupSuggestionsRow(model: model, suggestions: suggestions)
                            .padding(.vertical, Theme.gridRowSpacing / 2)
                    }
                    ForEach(0..<rowCount, id: \.self) { row in
                        VStack(alignment: .leading, spacing: 8) {
                            if let section = layout.section(startingAt: row) {
                                sectionHeader(section)
                                    .padding(.top, row == 0 ? 0 : 6)
                            }
                            HStack(alignment: .top, spacing: Theme.gridSpacing) {
                                ForEach(0..<columns, id: \.self) { column in
                                    cell(row * columns + column, layout: layout, size: size, numbered: numbered)
                                }
                            }
                        }
                        .padding(.vertical, Theme.gridRowSpacing / 2)
                        .id(row)
                    }
                }
                .padding(.horizontal, gutter)
            }
            // The islands float over the grid's bottom: the results run on under them to the panel's edge, and the
            // last row (or the focused one) scrolls clear of them.
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: Theme.bottomBarHeight)
            }
            .onChange(of: model.focusedIndex) { _, focused in
                guard focused >= 0 else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(focused / max(1, columns))
                }
            }
            .onChange(of: layout.title) { _, _ in
                proxy.scrollTo(0, anchor: .top)
            }
        }
    }

    /// Over a section: a group's name in My Stickers, how many it has, and See all ›; or "From KLIPY" and its credit.
    private func sectionHeader(_ section: PickerSection) -> some View {
        HStack(spacing: 6) {
            Text(verbatim: section.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Theme.softTitle)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            if section.filter != nil {
                Text(verbatim: "\(section.total)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Theme.mutedText)
            }
            Spacer(minLength: 8)
            if let filter = section.filter {
                Button {
                    model.selectGroupFilter(filter)
                } label: {
                    HStack(spacing: 3) {
                        Text("See all")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(PanelLinkButtonStyle(fontSize: 12, color: Theme.softTitle))
                .accessibilityLabel(Text(verbatim: "See all in \(section.title)"))
            }
            switch section.service {
            case .giphy?: PoweredByGiphyMark()
            case .klipy?: PoweredByKlipyMark()
            case nil: EmptyView()
            }
        }
        .frame(height: 20)
    }

    @ViewBuilder
    private func cell(_ slot: Int, layout: PickerLayout, size: CGFloat, numbered: [Int]) -> some View {
        if let pick = layout.pick(at: slot) {
            // The tile gets plain values, not the model to observe, so a keystroke or a camera frame redraws only
            // the tiles whose values changed. A hidden panel has no focused tile, so no GIF plays behind it.
            let isNew: Bool = {
                if case let .meme(item) = pick { return item.id == model.newStickerID }
                return false
            }()
            PickerTile(pick: pick, size: size, isFocused: model.isPanelVisible && model.focusedIndex == slot,
                       isNew: isNew, number: numbered.firstIndex(of: slot).map { $0 + 1 }, canSave: model.canSave(pick), isSaved: model.isSaved(pick), model: model)
                .onHover { inside in
                    if inside {
                        model.hover(index: slot)
                    }
                }
                .onTapGesture {
                    model.commit(index: slot)
                }
                .onDrag {
                    // The panel controller closes the panel when the drag is released outside it.
                    TileDragEvents.dragDidBegin?()
                    return model.dragItemProvider(index: slot) ?? NSItemProvider()
                }
                .contextMenu {
                    if case .meme = pick {
                        Button("More Like This") {
                            model.hover(index: slot)
                            model.moreLikeFocused()
                        }
                    }
                    if model.canSave(pick) {
                        Button(model.isSaved(pick) ? "Remove from Favorites" : "Add to Favorites") {
                            model.toggleSaved(pick)
                        }
                    }
                    if model.canGroup(pick), case let .meme(item) = pick {
                        Menu("Groups") {
                            ForEach(model.filableGroups) { group in
                                Toggle(isOn: Binding(get: { group.contains(item.id) },
                                                     set: { _ in model.toggleGroup(group.id, forSticker: item.id) })) {
                                    Text(verbatim: group.name)
                                }
                            }
                            if !model.filableGroups.isEmpty { Divider() }
                            Button("New Group…") { model.newGroup(filing: item.id) }
                        }
                    }
                    if AppModel.link(for: pick) != nil {
                        Button("Copy Link") {
                            model.hover(index: slot)
                            model.perform(.copyLink)
                        }
                        Button(pick.isFromGiphy ? "Open on GIPHY" : "Open in Browser") {
                            model.hover(index: slot)
                            model.perform(.openInBrowser)
                        }
                    }
                    if model.canDelete(pick) {
                        Divider()
                        Button("Delete \(pick.copyNoun)…", role: .destructive) {
                            model.delete(pick)
                        }
                    }
                }
                .accessibilityAction {
                    model.commit(index: slot)
                }
        } else if layout.isLoading, slot / max(1, layout.columns) >= (layout.sections.last?.firstRow ?? 0) {
            VStack(alignment: .leading, spacing: titleSpacing) {
                RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                    .fill(Theme.tileBackground)
                    .frame(width: size, height: size)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Theme.tileBackground)
                    .frame(width: size * 0.6, height: 8)
                    .frame(height: titleHeight)
            }
            .modifier(Breathing(delay: Double(slot % max(1, layout.columns)) * 0.12))
            .accessibilityHidden(true)
        } else {
            Color.clear
                .frame(width: size, height: size + titleSpacing + titleHeight)
                .accessibilityHidden(true)
        }
    }

    // MARK: Empty

    private func emptyState(_ layout: PickerLayout) -> some View {
        VStack(spacing: 10) {
            // Not over the emoji options, which leave no room for it.
            if model.emojiCandidateWords == nil {
                LivingMascot(face: model.emptyGridFace)
                    .frame(width: 92)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: model.emptyGridFace)
                    .padding(.bottom, 6)
            }
            if let message = layout.message, !message.isEmpty {
                Text(verbatim: message)
                    .font(.system(size: 13))
                    .foregroundColor(Theme.mutedText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.source.showsOwn && model.source != .emoji && !model.hasMemes && model.offersFindMyMemes {
                Button("Find my memes") {
                    model.findMyMemes()
                }
                .buttonStyle(PanelCapsuleButtonStyle(fontSize: 12, foreground: Theme.text))
            } else if let words = model.emojiOffer {
                Button("Make “\(words)” with Image Playground") {
                    model.makeEmoji()
                }
                .buttonStyle(PanelCapsuleButtonStyle(fontSize: 12, foreground: Theme.text))
            }
            if model.mode == .text && model.source != .all && model.source != .emoji {
                Button("Search all sources") {
                    model.selectSource(.all)
                }
                .buttonStyle(PanelCapsuleButtonStyle(fontSize: 12, foreground: Theme.text))
            }
            // The Emoji section's first visit: a few ideas, one click each to make.
            let starters = model.emojiStarters
            if !starters.isEmpty {
                HStack(spacing: 6) {
                    ForEach(starters, id: \.self) { words in
                        Button(words) {
                            model.makeStarterEmoji(words)
                        }
                        .buttonStyle(PanelCapsuleButtonStyle(fontSize: 12, foreground: Theme.text))
                        .help("Make “\(words)” with Image Playground")
                    }
                }
            }
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A placeholder tile while its result is on the way: it dims and comes back, a wave across the row. Still with Reduce
/// Motion.
private struct Breathing: ViewModifier {
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isDim = false

    func body(content: Content) -> some View {
        content
            .opacity(isDim ? 0.4 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true).delay(delay)) { isDim = true }
            }
    }
}

/// The Emoji section's four options for the words typed (`AppModel.emojiCandidates`), each as Image Playground makes
/// it, a spinner for each still on its way. A click keeps one (saved, copied, selected); Keep all keeps every one made;
/// Try again asks for four new ones; × or Esc drops them unsaved. Tinted in the signal color: nothing here is yours yet.
struct EmojiOptionsStrip: View {
    @ObservedObject var model: AppModel
    let words: String
    let tileSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.accent)
                Text(verbatim: "New for “\(words)”")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: model.emojiCandidates.isEmpty
                     ? "Made on this Mac" : "Made on this Mac · click one to keep it")
                    .font(.system(size: 11))
                    .foregroundColor(Theme.mutedText)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if model.emojiCandidates.count > 1 && model.emojiCandidatesPending == 0 {
                    Button("Keep all") { model.keepAllEmojiCandidates() }
                        .buttonStyle(PanelCapsuleButtonStyle(fontSize: 11, foreground: Theme.text))
                }
                if model.emojiCandidatesPending == 0 {
                    Button("Try again") { model.retryEmojiCandidates() }
                        .buttonStyle(PanelCapsuleButtonStyle(fontSize: 11, foreground: Theme.text))
                }
                Button {
                    model.discardEmojiCandidates()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Theme.mutedText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Drop these (Esc)")
                .accessibilityLabel("Drop these options")
            }
            .frame(height: 24)
            HStack(spacing: Theme.gridSpacing) {
                ForEach(model.emojiCandidates) { candidate in
                    Button {
                        model.keepEmojiCandidate(id: candidate.id)
                    } label: {
                        EmojiOptionImage(url: candidate.pngURL)
                            .frame(width: tileSize, height: tileSize)
                            .background(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                                .fill(Theme.tileBackground))
                            .overlay(RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                                .strokeBorder(Theme.tileEdge, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Keep this one: saved to Emoji and copied")
                    .accessibilityLabel(Text(verbatim: "Keep this “\(words)” emoji"))
                }
                ForEach(0..<model.emojiCandidatesPending, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: Theme.tileRadius, style: .continuous)
                        .fill(Theme.tileBackground.opacity(0.6))
                        .overlay(ProgressView().controlSize(.small))
                        .frame(width: tileSize, height: tileSize)
                        .accessibilityLabel("Making")
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Theme.accent.opacity(0.28), lineWidth: 1))
    }
}

/// One option's cut-out, loaded from its temporary file.
private struct EmojiOptionImage: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(10)
            } else {
                Color.clear
            }
        }
        .task(id: url) {
            image = NSImage(contentsOf: url)
        }
    }
}

/// Make emoji's button beside the grid's title ("✨ Make “apple pie”"), or, while Image Playground works, the same
/// capsule with a spinner ("Making “apple pie”…"). Styled like Save as Group.
struct MakeEmojiLabel: View {
    let title: String
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 5) {
            if isBusy {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 10, height: 10)
            } else {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.accent)
            }
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isBusy ? Theme.mutedText : Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 10)
        .frame(height: 24)
        .frame(maxWidth: 260)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.glassFillStrong))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// GIPHY's attribution beside the grid's title while GIPHY's GIFs show: "Powered by" and GIPHY's logo from the app's
/// resources (the word "GIPHY" if it's missing).
struct PoweredByGiphyMark: View {
    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            Text("Powered by")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Theme.mutedText)
            if let logo = PoweredByGiphyMark.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 12)
            } else {
                Text(verbatim: "GIPHY")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.text)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Powered by GIPHY")
    }

    /// Resources/GIPHY/GIPHYLogo.png: GIPHY's logo, white lettering on transparent, copied into the app by
    /// scripts/build-app.sh.
    static let logo: NSImage? = Bundle.main.image(forResource: "GIPHYLogo")
}

/// KLIPY's attribution beside the grid's title while KLIPY's GIFs or stickers show, as its terms ask: "Powered by
/// KLIPY", with KLIPY's logo from the app's resources (Resources/KLIPY/KLIPYLogo.png) when there is one.
struct PoweredByKlipyMark: View {
    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            Text("Powered by")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Theme.mutedText)
            if let logo = PoweredByKlipyMark.logo {
                Image(nsImage: logo)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(height: 12)
            } else {
                Text(verbatim: "KLIPY")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Theme.text)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Powered by KLIPY")
    }

    static let logo: NSImage? = Bundle.main.image(forResource: "KLIPYLogo")
}

// MARK: - Tiles

/// One result: its picture in a square (a sticker whole, cut out; a classic meme whole, letterboxed), its name under
/// it beside a small badge saying where it is from. The focused one has a 2 pt ring in the signal color 2 pt out and
/// plays when it is a GIF. One of your things you starred carries a star; pointing at one of yours shows ☆ in its
/// place, which stars it.
struct PickerTile: View {
    let pick: Pick
    let size: CGFloat
    let isFocused: Bool
    /// Clip me's sticker, just made: "NEW".
    let isNew: Bool
    /// ⌘ is held: the digit that picks it, 1–9.
    var number: Int?
    /// One of yours, so it can be starred; and whether it is.
    let canSave: Bool
    let isSaved: Bool
    /// For starring and the shared GIPHY and template stores. Not observed: the grid passes the values above.
    let model: AppModel

    @State private var isHovered = false

    private let cornerRadius: CGFloat = Theme.tileRadius

    init(pick: Pick, size: CGFloat, isFocused: Bool,
         isNew: Bool, number: Int? = nil, canSave: Bool, isSaved: Bool, model: AppModel) {
        self.pick = pick
        self.size = size
        self.isFocused = isFocused
        self.isNew = isNew
        self.number = number
        self.canSave = canSave
        self.isSaved = isSaved
        self.model = model
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            art
            HStack(spacing: 6) {
                TypeBadge(kind: TypeBadge.Kind(pick))
                Text(verbatim: pick.title.isEmpty ? "Untitled" : pick.title)
                    .font(.system(size: 12, weight: isFocused ? .semibold : .medium))
                    .foregroundColor(isFocused ? Color.white : Theme.softTitle)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(width: size, height: 16, alignment: .leading)
        }
        .onHover { inside in
            isHovered = inside
        }
        .contentShape(Rectangle())
        .help(Text(verbatim: helpText))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    private var art: some View {
        content
            .frame(width: size, height: size)
            .background(Theme.tileBackground)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(isHovered && !isFocused ? Theme.tileEdgeHover : Theme.tileEdge, lineWidth: 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(isHovered && !isFocused ? 0.3 : 0), radius: 12, x: 0, y: 10)
            .overlay(alignment: .topTrailing) { saveControl }
            .overlay(alignment: .topLeading) { newTag }
            .overlay(alignment: .bottomLeading) { numberTag }
            .overlay { ring }
            .offset(y: isHovered && !isFocused ? -2 : 0)
            .animation(.easeOut(duration: 0.14), value: isHovered)
    }

    @ViewBuilder
    private var content: some View {
        switch pick {
        // Each picture gets its own identity, so a slot whose result changed starts empty instead of showing the
        // previous result's picture until the new one decodes.
        case let .meme(item):
            OwnTileContent(item: item, isFocused: isFocused, size: size)
                .id(item.fileURL)
        case let .feed(gif, feed):
            WebTileContent(gif: gif, isFocused: isFocused, web: model.discover(for: feed), size: size,
                             isWhole: feed.kind != .gifs)
                .id(gif.stillURL)
        case let .template(template):
            TemplateTileContent(template: template, templates: model.templates, size: size)
                .id(template.url)
        }
    }

    /// Clip me's sticker, just made: "NEW" in the signal color.
    @ViewBuilder
    private var newTag: some View {
        if isNew {
            Text("NEW")
                .font(.system(size: 10, weight: .bold))
                .tracking(0.4)
                .foregroundColor(Theme.onAccent)
                .padding(.horizontal, 5)
                .frame(height: 16)
                .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Theme.accent))
                .padding(6)
                .allowsHitTesting(false)
        }
    }

    /// "⌘3" while ⌘ is held.
    private var numberTag: some View {
        ZStack {
            if let number {
                Text(verbatim: "⌘\(number)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.78)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.glassEdge, lineWidth: 1))
                    .padding(6)
                    .transition(.scale(scale: 0.7, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.12), value: number)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Pointing at one of yours: ☆ (★ once starred). Otherwise a starred one shows its star.
    @ViewBuilder
    private var saveControl: some View {
        if canSave {
            let saved = isSaved
            if isHovered {
                Button {
                    model.toggleSaved(pick)
                } label: {
                    Image(systemName: saved ? "star.fill" : "star")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Theme.background.opacity(0.72)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(6)
                .help(Text(verbatim: saved ? "Remove from Favorites (⌘S)" : "Add to Favorites (⌘S)"))
                .accessibilityHidden(true)
            } else if saved {
                Image(systemName: "star.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(Theme.badgeBackground))
                    .padding(6)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var ring: some View {
        if isFocused {
            // White, like the rest of the glass: a 2 pt ring hugging the tile and a faint 4 pt halo around it. Orange is
            // kept for the ↩ key that copies it.
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius + 4, style: .continuous)
                    .stroke(Theme.selectionHalo, lineWidth: 4)
                    .padding(-4)
                RoundedRectangle(cornerRadius: cornerRadius + 1, style: .continuous)
                    .stroke(Theme.selectionRing, lineWidth: 2)
                    .padding(-1)
            }
            .allowsHitTesting(false)
        }
    }

    /// The tooltip: its name and where it is from, which the type badge under the tile doesn't say.
    private var helpText: String {
        let name = pick.title.isEmpty ? "Untitled" : pick.title
        let source: String
        switch pick {
        case let .meme(item):
            switch item.kind {
            case .mine: source = item.isSticker ? "Your sticker" : "On your Mac"
            case .friend: source = "Friend sticker"
            case .pack: source = "From a pack"
            case .web: source = item.attribution ?? "Via GIPHY"
            }
        case let .feed(_, feed): source = "From \(feed.service.name)"
        case .template: source = "Classic meme from Imgflip"
        }
        return "\(name) · \(source)"
    }

    private var accessibilityText: String {
        let action = "Copy and go back to the chat."
        switch pick {
        case let .meme(item):
            let source: String
            switch item.kind {
            case .mine: source = item.isSticker ? "your sticker" : "on your Mac"
            case .friend: source = "friend sticker"
            case .pack: source = "from a pack"
            case .web: source = item.attribution ?? "via GIPHY"
            }
            let format = item.isAnimated ? ", GIF" : ""
            let saved = isSaved ? ", favorite" : ""
            return "\(item.displayName), \(source)\(format)\(saved). \(action)"
        case let .feed(gif, feed):
            let creator = gif.creator.map { " by \($0)" } ?? ""
            let noun: String
            switch feed.kind {
            case .gifs: noun = "GIF"
            case .stickers: noun = "sticker"
            case .memes: noun = "meme"
            }
            return "\(gif.title), \(noun)\(creator) from \(feed.service.name). \(action)"
        case let .template(template):
            return "\(template.name), classic meme from Imgflip. \(action)"
        }
    }
}

/// What a result is, beside its name: a glyph in the kind's color (sticker, GIF, classic meme, still picture), with no
/// chip behind it, so kinds tell apart at a glance without pulling the eye from the names. Where it is from stays in
/// the tooltip and VoiceOver.
struct TypeBadge: View {
    enum Kind: Equatable {
        case sticker, gif, meme, picture

        init(_ pick: Pick) {
            switch pick {
            case let .meme(item):
                if item.isSticker { self = .sticker } else { self = item.isAnimated ? .gif : .picture }
            case let .feed(_, feed):
                switch feed.kind {
                case .gifs: self = .gif
                case .stickers: self = .sticker
                case .memes: self = .meme
                }
            case .template: self = .meme
            }
        }

        var color: Color {
            switch self {
            case .sticker: return Theme.typeSticker
            case .gif: return Theme.typeGIF
            case .meme: return Theme.typeMeme
            case .picture: return Theme.typePicture
            }
        }
    }

    let kind: Kind

    var body: some View {
        glyph
            .foregroundColor(kind.color)
            .frame(width: 12, height: 14)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var glyph: some View {
        switch kind {
        case .sticker:
            PeeledSticker()
                .frame(width: 9, height: 9)
        case .gif:
            Image(systemName: "play.fill").font(.system(size: 9, weight: .semibold))
        case .meme:
            Image(systemName: "text.below.photo").font(.system(size: 9, weight: .semibold))
        case .picture:
            Image(systemName: "photo.fill").font(.system(size: 9, weight: .semibold))
        }
    }
}

/// A square with its bottom-right corner peeled up: the sticker glyph.
private struct PeeledSticker: View {
    var body: some View {
        ZStack {
            StickerBody().fill()
            StickerFlap().fill().opacity(0.45)
        }
    }

    private struct StickerBody: Shape {
        func path(in rect: CGRect) -> Path {
            let fold = rect.width * 0.42
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }

    private struct StickerFlap: Shape {
        func path(in rect: CGRect) -> Path {
            let fold = rect.width * 0.42
            var path = Path()
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}

/// One of your things: its thumbnail filling the tile (a sticker whole, cut out on the tile), playing while focused
/// when it is a GIF.
private struct OwnTileContent: View {
    let item: LibraryItem
    let isFocused: Bool
    let size: CGFloat

    @State private var thumbnail: NSImage? = nil
    @State private var animation: NSImage? = nil

    var body: some View {
        let still = thumbnail ?? ThumbnailCache.shared.cached(item.fileURL)
        ZStack {
            if let still {
                if item.isSticker {
                    Image(nsImage: still)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(8)
                } else {
                    Image(nsImage: still)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            if isFocused, let animation {
                // Display-only, so the tile keeps its tap and drag gestures.
                AnimatedImageView(image: animation)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .task(id: item.fileURL) { @MainActor in
            await loadThumbnail()
        }
        .task(id: "\(item.id.uuidString)|\(isFocused)") { @MainActor in
            await loadAnimation()
        }
    }

    @MainActor
    private func loadThumbnail() async {
        let url = item.fileURL
        if let cached = ThumbnailCache.shared.cached(url) {
            thumbnail = cached
            return
        }
        let loaded = await ThumbnailCache.shared.thumbnail(for: url, maxPixel: 320)
        if !Task.isCancelled {
            thumbnail = loaded
        }
    }

    /// Only the focused tile animates; a short delay skips tiles the pointer merely passes over. The file (up to
    /// 25 MB) is read off the main thread, so arrowing through big GIFs doesn't stall typing.
    @MainActor
    private func loadAnimation() async {
        guard isFocused, item.isAnimated else {
            animation = nil
            return
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
        guard !Task.isCancelled else { return }
        let url = item.fileURL
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
        guard !Task.isCancelled, let data, let image = NSImage(data: data) else { return }
        animation = image
    }
}

/// A GIF or sticker from GIPHY: its small still, playing its preview while focused. A sticker shows whole.
private struct WebTileContent: View {
    let gif: WebGIF
    let isFocused: Bool
    let web: WebDiscover
    let size: CGFloat
    /// Stickers and memes show whole; a GIF fills its tile.
    let isWhole: Bool

    @State private var still: NSImage? = nil
    @State private var animation: NSImage? = nil

    var body: some View {
        let image = still ?? web.cachedStill(for: gif)
        ZStack {
            if let image {
                if isWhole {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .padding(web.kind == .stickers ? 8 : 0)
                } else {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                }
            }
            if isFocused, let animation {
                // Display-only, so the tile keeps its tap and drag gestures.
                AnimatedImageView(image: animation)
                    .padding(isWhole ? 8 : 0)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size, height: size)
        .clipped()
        .task(id: gif.stillURL) { @MainActor in
            if web.cachedStill(for: gif) == nil {
                let loaded = await web.still(for: gif)
                if !Task.isCancelled {
                    still = loaded
                }
            }
        }
        .task(id: isFocused) { @MainActor in
            // Only the focused tile animates; a short delay skips tiles the pointer merely passes over.
            guard isFocused else {
                animation = nil
                return
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            let loaded = await web.preview(for: gif)
            if !Task.isCancelled {
                animation = loaded
            }
        }
    }
}

/// A classic meme, whole (letterboxed on the tile), so a four-panel meme still reads as one.
private struct TemplateTileContent: View {
    let template: MemeTemplate
    let templates: MemeTemplates
    let size: CGFloat

    @State private var image: NSImage? = nil

    var body: some View {
        let shown = image ?? templates.cachedImage(for: template)
        ZStack {
            if let shown {
                Image(nsImage: shown)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .task(id: template.url) { @MainActor in
            if templates.cachedImage(for: template) == nil {
                let loaded = await templates.image(for: template)
                if !Task.isCancelled {
                    image = loaded
                }
            }
        }
    }
}

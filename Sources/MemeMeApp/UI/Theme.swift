import SwiftUI

/// Notch Black (docs/DESIGN.md › Design system): the drawer's colors and metrics. One black surface that matches the
/// notch, one signal color for "this one" and "done", the Mac's own type.
enum Theme {
    /// The panel: a search field over the grid, islands along its bottom (floating under the menu bar).
    static let panelWidth: CGFloat = 760
    static let panelRadius: CGFloat = 16
    static let searchBarHeight: CGFloat = 56
    static let bottomBarHeight: CGFloat = 60
    /// Buttons in the bottom islands (the islands are 3 pt more on each side: 36 pt tall).
    static let islandButtonHeight: CGFloat = 30
    /// The grid's area (and the camera's column beside it): two rows and a peek at the third.
    static let contentHeight: CGFloat = 392
    /// The camera's column, 16 in from the panel's edge.
    static let faceColumnWidth: CGFloat = 212
    static let faceMirrorSize: CGFloat = 168
    /// The panel's one gutter (every edge 16 pt in: the search bar, the grid's title and tiles, the islands) and the
    /// grid's spacing.
    static let gridPadding: CGFloat = 16
    static let gridSpacing: CGFloat = 12
    static let gridRowSpacing: CGFloat = 16
    /// The HUD's drawer still hangs from the notch: its shoulders and bottom corners.
    static let shoulder: CGFloat = 12
    static let panelCornerRadius: CGFloat = 24

    // MARK: Notch Black

    /// Every panel: the same black as the notch.
    static let ground: Color = rgb(0x000000)
    /// Fields and empty tiles.
    static let raised: Color = rgb(0x1C1C1E)
    /// Tokens, the active tab, hairlines.
    static let raised2: Color = rgb(0x2C2C2E)
    /// Keycaps, outlines, dashed wells.
    static let line: Color = rgb(0x3A3A3C)
    static let text: Color = rgb(0xF5F5F7)
    /// Everything else: 6.4:1 on black.
    static let text2: Color = rgb(0x8E8E93)
    /// This one, or done (the focus ring, the ↩ chip, the Copied check). Nothing else.
    static let signal: Color = rgb(0xFF9A5C)
    /// What a result is, the glyph beside its name under the tile: sticker, GIF, classic meme, still picture. Only there.
    static let typeSticker: Color = rgb(0xFFD35C)
    static let typeGIF: Color = rgb(0x7CC4FF)
    static let typeMeme: Color = rgb(0xC9A2FF)
    static let typePicture: Color = rgb(0x8FE3A8)
    /// Where the panel isn't glass (the face column's button rims): close to the glass's tint.
    static let panelBackground: Color = rgb(0x1E1E22)

    // MARK: Frosted glass (the panel, its islands and menus, the screen cut's card)

    /// Over the panel's blur: a dark tint, so white text stays readable over any wallpaper.
    static let glassTint: Color = rgb(0x1E1E22, opacity: 0.62)
    /// Over a menu's blur.
    static let menuTint: Color = rgb(0x28282E, opacity: 0.7)
    /// An island's smoked tint over the results (near-black 60 %), its fill while on (dark, warmed by the signal
    /// color), and its edge.
    static let islandTint: Color = rgb(0x0E0E10, opacity: 0.60)
    static let islandOnTint: Color = rgb(0x2A1A10, opacity: 0.78)
    static let islandEdge: Color = Color.white.opacity(0.10)
    /// Every glass surface's 1 px edge, and the brighter line along its top.
    static let glassEdge: Color = Color.white.opacity(0.14)
    static let glassHighlight: Color = Color.white.opacity(0.22)
    /// Buttons and fields on glass (the source button, tokens), and while open or pressed.
    static let glassFill: Color = Color.white.opacity(0.08)
    static let glassFillStrong: Color = Color.white.opacity(0.14)
    /// Keycaps on glass.
    static let keyFill: Color = Color.white.opacity(0.10)
    /// Hairlines inside the panel and its menus.
    static let hairline: Color = Color.white.opacity(0.10)
    /// A tile before its picture loads (white 6 % on glass), and placeholders.
    static let tileBackground: Color = Color.white.opacity(0.06)
    static let tileRadius: CGFloat = 14
    /// A result's name under its tile, unless it is the focused one.
    static let softTitle: Color = rgb(0xAEAEB2)
    /// The selected tile: a white ring hugging it and a faint halo around that (orange stays on the ↩ key).
    static let selectionRing: Color = Color.white.opacity(0.95)
    static let selectionHalo: Color = Color.white.opacity(0.12)
    /// A tile's edge, at rest and pointed at.
    static let tileEdge: Color = Color.white.opacity(0.12)
    static let tileEdgeHover: Color = Color.white.opacity(0.32)

    // MARK: The mascot (the app icon's M) and the welcome window's stage, in the icon's colors

    static let mascotInk: Color = rgb(0x171B2E)
    static let stageTop: Color = rgb(0xFFAE72)
    static let stageBottom: Color = rgb(0xEC6431)

    // MARK: The names the views use, on Notch Black

    static let background: Color = ground
    static let surface: Color = raised
    static let border: Color = line
    static let mutedText: Color = text2
    static let accent: Color = signal
    /// Was a second highlight; Notch Black keeps one, so it is plain text white.
    static let amber: Color = text
    /// "Done" is the signal color too.
    static let green: Color = signal

    /// Tiles per row; 4 beside the camera's column.
    static let columns: Int = 5
    static let faceColumns: Int = 4
    /// Your things shown at most for a search: six rows.
    static let resultLimit: Int = 30

    // Secondary tones used by the panel, popover and HUD.
    static let separator: Color = raised2
    static let chipBorder: Color = line
    static let keycapBorder: Color = line
    static let softText: Color = text2
    static let placeholderText: Color = text2
    static let link: Color = text
    static let onAccent: Color = ground
    static let onGreen: Color = ground
    static let mirrorBackground: Color = raised
    static let warning: Color = rgb(0xFF8A80)
    static let badgeBackground: Color = rgb(0x000000, opacity: 0.62)
    static let hudBackground: Color = ground
    static let checkerLight: Color = raised2
    static let checkerDark: Color = raised

    private static func rgb(_ hex: UInt32, opacity: Double = 1) -> Color {
        let redComponent = Double((hex >> 16) & 0xFF) / 255
        let greenComponent = Double((hex >> 8) & 0xFF) / 255
        let blueComponent = Double(hex & 0xFF) / 255
        return Color(.sRGB, red: redComponent, green: greenComponent, blue: blueComponent, opacity: opacity)
    }
}

// MARK: - Shared panel controls

/// Tells its content whether the pointer is over it: a button style can't keep that itself.
struct Hovering<Content: View>: View {
    @ViewBuilder let content: (Bool) -> Content
    @State private var isHovered = false

    var body: some View {
        content(isHovered)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

/// Small outlined capsule ("Clear", "Keep it", "More like this", "+ your face ×").
struct PanelCapsuleButtonStyle: ButtonStyle {
    var fontSize: CGFloat = 12
    var foreground: Color = Theme.text

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            capsule(configuration, isHovered: isHovered)
        }
    }

    private func capsule(_ configuration: Configuration, isHovered: Bool) -> some View {
        configuration.label
            .font(.system(size: fontSize))
            .foregroundColor(foreground)
            .lineLimit(1)
            .padding(.horizontal, fontSize < 12 ? 8 : 10)
            .padding(.vertical, fontSize < 12 ? 3 : 4)
            .background(
                Capsule().fill(configuration.isPressed ? Theme.glassFillStrong : (isHovered ? Theme.glassFill : Color.clear))
            )
            .overlay(
                Capsule().strokeBorder(Theme.chipBorder, lineWidth: 1)
            )
            .contentShape(Capsule())
            .fixedSize()
    }
}

/// Accent-filled primary button ("Find my memes", "Yes, group them").
struct PanelFilledButtonStyle: ButtonStyle {
    var fontSize: CGFloat = 13
    var cornerRadius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            filled(configuration)
                .brightness(isHovered && !configuration.isPressed ? 0.05 : 0)
        }
    }

    private func filled(_ configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(Theme.onAccent)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, fontSize < 13 ? 6 : 8)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Theme.accent.opacity(configuration.isPressed ? 0.8 : 1))
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .fixedSize()
    }
}

/// Text-only link button ("Undo", "Not now", "Keep as photo only").
struct PanelLinkButtonStyle: ButtonStyle {
    var fontSize: CGFloat = 12
    var color: Color = Theme.link

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            link(configuration)
                .underline(isHovered)
        }
    }

    private func link(_ configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize))
            .foregroundColor(color.opacity(configuration.isPressed ? 0.7 : 1))
            .lineLimit(1)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
            .fixedSize()
    }
}

/// Keycaps: ⌥ M unless given other keys.
struct KeycapRow: View {
    var keys: [String] = ["⌥", "M"]
    var color: Color = Theme.mutedText
    var fontSize: CGFloat = 11
    /// Filled caps with brighter text (used on the setup card).
    var filled: Bool = false
    var spokenName: String = "Option M"

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundColor(filled ? Theme.text : color)
                    .padding(.horizontal, filled ? 6 : 5)
                    .padding(.vertical, filled ? 2 : 1)
                    .background(
                        RoundedRectangle(cornerRadius: filled ? 5 : 4, style: .continuous)
                            .fill(filled ? Theme.background : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: filled ? 5 : 4, style: .continuous)
                            .strokeBorder(filled ? Theme.keycapBorder : color, lineWidth: 1)
                    )
            }
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenName)
    }
}

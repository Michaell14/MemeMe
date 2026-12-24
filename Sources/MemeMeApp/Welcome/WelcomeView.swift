import MemeMeCore
import SwiftUI

/// The welcome window: the app icon opened up. An orange stage on top, where the icon's M lives through every step
/// (it says hello, copies your face, looks for your memes, then sits on its own key), and the words and buttons on
/// black under it.
struct WelcomeView: View {
    @ObservedObject var model: WelcomeModel

    static let size = CGSize(width: 760, height: 556)
    static let stageHeight: CGFloat = 316

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            WelcomeStage(model: model)
                .frame(height: WelcomeView.stageHeight)
            VStack(alignment: .leading, spacing: 0) {
                // Each step's words come in from the side it lies on.
                ZStack(alignment: .topLeading) {
                    words
                        .id(model.step)
                        .transition(slide)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                WelcomeFooter(model: model)
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 22)
        }
        .frame(width: WelcomeView.size.width, height: WelcomeView.size.height)
        .background(Theme.ground)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.82), value: model.step)
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea()
    }

    private var slide: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let way: CGFloat = model.isGoingBack ? -1 : 1
        return .asymmetric(insertion: .offset(x: 36 * way).combined(with: .opacity),
                           removal: .offset(x: -36 * way).combined(with: .opacity))
    }

    @ViewBuilder
    private var words: some View {
        switch model.step {
        case .hello:
            WelcomeWords(title: "Say it with your face.",
                         text: "Make a face, strike a pose or type a few words, and MemeMe finds the reaction that fits. "
                             + "Then you’re right back in your chat.")
        case .warmUp:
            WarmUpWords(model: model)
        case .memes:
            MemesWords(model: model, indexer: model.app.indexer)
        case .shortcut:
            ShortcutWords(model: model, app: model.app)
        }
    }
}

// MARK: - Words

/// A step's title and the line under it.
private struct WelcomeWords: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title)
                .font(.system(size: 28, weight: .bold))
                .foregroundColor(Theme.text)
                .contentTransition(.opacity)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: text)
                .font(.system(size: 14))
                .foregroundColor(Theme.softTitle)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 520, alignment: .leading)
        }
    }
}

private struct WarmUpWords: View {
    @ObservedObject var model: WelcomeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WelcomeWords(title: title, text: text)
            if model.cameraState == .live || model.cameraState == .starting {
                HStack(spacing: 8) {
                    ForEach(FaceWarmUp.Challenge.allCases, id: \.rawValue) { challenge in
                        FaceChip(title: chipTitle(challenge), isCaught: challenge.rawValue < model.warmUp.words.count,
                                 isNext: challenge == model.warmUp.challenge)
                    }
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.65), value: model.warmUp.words)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.cameraState)
    }

    private func chipTitle(_ challenge: FaceWarmUp.Challenge) -> String {
        if challenge.rawValue < model.warmUp.words.count { return model.warmUp.words[challenge.rawValue] }
        switch challenge {
        case .smile: return "happy"
        case .shocked: return "shocked"
        case .surprise: return "your pick"
        }
    }

    private var title: String {
        switch model.cameraState {
        case .ask, .asking: return "Let’s warm up."
        case .denied: return "The camera is off for MemeMe."
        case .missing: return "No camera right now."
        case .starting: return "Starting the camera…"
        case .live:
            switch model.warmUp.challenge {
            case .smile: return "Give it a smile."
            case .shocked: return "Now look shocked."
            case .surprise: return "Last one: surprise me."
            case nil: return "You’re a natural."
            }
        }
    }

    private var text: String {
        switch model.cameraState {
        case .ask, .asking:
            return "MemeMe needs your camera to read your face, and only uses it while you search with it. "
                + "Every frame is read on this Mac, then thrown away."
        case .denied:
            return "Turn it on in System Settings, or carry on: typing finds everything too."
        case .missing:
            return "That’s fine: typing finds everything too. Connect one later and press ⌘F in MemeMe."
        case .starting:
            return "Every frame is read on this Mac, then thrown away."
        case .live:
            switch model.warmUp.challenge {
            case .smile: return "Hold it until the ring fills. There’s no button to press."
            case .shocked: return "Mouth open, eyebrows up. Hold it."
            case .surprise: return "Tongue out, a wink, a flex, an angry stare…"
            case nil: return "In MemeMe, ⌘F turns the camera on. Hold a face and the matching reactions appear."
            }
        }
    }
}

/// One face of the warm-up: its word, a check once caught.
private struct FaceChip: View {
    let title: String
    let isCaught: Bool
    let isNext: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isCaught ? "checkmark" : "face.smiling")
                .font(.system(size: 11, weight: .bold))
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
        }
        .foregroundColor(isCaught ? Theme.onAccent : (isNext ? Theme.text : Theme.mutedText))
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(isCaught ? Theme.accent : Theme.glassFill))
        .overlay(Capsule().strokeBorder(isNext ? Color.white.opacity(0.55) : (isCaught ? .clear : Theme.glassEdge), lineWidth: 1))
        .scaleEffect(isCaught ? 1.04 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: isCaught ? "\(title), caught" : title))
    }
}

private struct MemesWords: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var indexer: LibraryIndexer

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            WelcomeWords(title: title, text: text)
            Toggle(isOn: $model.opensAtLogin) {
                Text("Open MemeMe at login, so the shortcut always works")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.text)
            }
            .toggleStyle(.checkbox)
            .tint(Theme.accent)
        }
    }

    private var title: String {
        guard model.isCollecting else { return "Bring your own memes." }
        if indexer.isIndexing { return "Finding your memes…" }
        let count = indexer.pendingSummary?.addedIDs.count ?? 0
        switch count {
        case 0: return "Your folders are in."
        case 1: return "Found 1 meme."
        default: return "Found \(count.formatted()) memes."
        }
    }

    private var text: String {
        guard model.isCollecting else {
            return "MemeMe can look for memes in Downloads, Desktop and your screenshots. Nothing is moved or uploaded, "
                + "and personal photos are left out. macOS asks about each folder."
        }
        if indexer.isIndexing {
            return "\(indexer.progressCount.formatted()) so far. You can go on, it finishes in the background."
        }
        return "New ones show up in MemeMe by themselves. Change the folders any time from the icon in the menu bar."
    }
}

private struct ShortcutWords: View {
    @ObservedObject var model: WelcomeModel
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WelcomeWords(title: app.hotKeyAvailable ? "Now press \(app.hotKey.label)." : "Pick your shortcut.", text: text)
            Button("Change shortcut…") {
                app.requestShortcutChange()
            }
            .buttonStyle(PanelLinkButtonStyle(fontSize: 13, color: app.hotKeyAvailable ? Theme.softTitle : Theme.text))
            .padding(.leading, -4)
        }
    }

    private var text: String {
        app.hotKeyAvailable
            ? "It opens MemeMe over any app. Pick a reaction, it’s copied, and ⌘V drops it in your chat. "
                + "MemeMe never sends anything for you."
            : "Another app has \(app.hotKey.label). Choose other keys and they’ll open MemeMe over any app."
    }
}

// MARK: - Footer

/// Where you are, and the way on: Back and Skip quiet, one main button (↩).
private struct WelcomeFooter: View {
    @ObservedObject var model: WelcomeModel

    var body: some View {
        HStack(spacing: 10) {
            dots
            Spacer(minLength: 8)
            if model.step == .hello {
                Button("Skip") { model.skip() }
                    .buttonStyle(WelcomeButtonStyle(isMain: false))
            } else {
                Button("Back") { model.goBack() }
                    .buttonStyle(WelcomeButtonStyle(isMain: false))
            }
            if let other = secondary {
                Button(other.title, action: other.action)
                    .buttonStyle(WelcomeButtonStyle(isMain: false))
            }
            Button(action: main.action) {
                HStack(spacing: 8) {
                    Text(verbatim: main.title)
                    Text(verbatim: "↩").opacity(0.6)
                }
            }
            .buttonStyle(WelcomeButtonStyle(isMain: main.isMain))
            .keyboardShortcut(.defaultAction)
            .disabled(model.cameraState == .asking && model.step == .warmUp)
            .accessibilityLabel(Text(verbatim: main.title))
        }
        .frame(height: 36)
    }

    private struct Action {
        let title: String
        var isMain = true
        let action: () -> Void
    }

    private var main: Action {
        switch model.step {
        case .hello:
            return Action(title: "Get started") { model.advance() }
        case .warmUp:
            switch model.cameraState {
            case .ask, .asking: return Action(title: "Turn on camera") { model.turnOnCamera() }
            // Not the main thing to do until the faces are made.
            case .starting, .live: return Action(title: "Continue", isMain: model.warmUp.isDone) { model.advance() }
            case .denied, .missing: return Action(title: "Continue") { model.advance() }
            }
        case .memes:
            if model.isCollecting { return Action(title: "Continue") { model.advance() } }
            return Action(title: "Find my memes") { model.findMemes() }
        case .shortcut:
            return Action(title: "Open MemeMe") { model.pressShortcut() }
        }
    }

    private var secondary: Action? {
        switch model.step {
        case .warmUp:
            switch model.cameraState {
            case .ask, .asking: return Action(title: "Not now") { model.advance() }
            case .denied: return Action(title: "Open Settings") { model.openCameraSettings() }
            default: return nil
            }
        case .memes: return model.isCollecting ? nil : Action(title: "Not now") { model.advance() }
        default: return nil
        }
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(WelcomeModel.Step.allCases, id: \.rawValue) { step in
                Capsule()
                    .fill(step == model.step ? Theme.text : Theme.line)
                    .frame(width: step == model.step ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "Step \(model.step.rawValue + 1) of \(WelcomeModel.Step.allCases.count)"))
    }
}

/// The window's buttons: the main one filled in the signal color, the others quiet.
private struct WelcomeButtonStyle: ButtonStyle {
    let isMain: Bool

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            WelcomeButtonLabel(configuration: configuration, isMain: isMain, isHovered: isHovered)
        }
    }

    private struct WelcomeButtonLabel: View {
        let configuration: ButtonStyleConfiguration
        let isMain: Bool
        let isHovered: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(isMain ? Theme.onAccent : Theme.text)
                .lineLimit(1)
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fill))
                .contentShape(Rectangle())
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .opacity(isEnabled ? 1 : 0.5)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .fixedSize()
        }

        private var fill: Color {
            if isMain { return isHovered ? Theme.stageTop : Theme.accent }
            return isHovered ? Theme.raised2 : Theme.raised
        }
    }
}

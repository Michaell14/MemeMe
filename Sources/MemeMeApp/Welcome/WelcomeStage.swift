import MemeMeCore
import SwiftUI

/// The orange stage. The mascot is one view through every step: it moves and grows into its next place.
struct WelcomeStage: View {
    @ObservedObject var model: WelcomeModel
    /// Its shortcut shows on the last step's keys.
    @ObservedObject private var app: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the pointer is from the stage's middle, −1...1 each way: the mascot looks there.
    @State private var pointer: CGPoint = .zero
    /// Which mood it acts out while it says hello; 0 is its own face.
    @State private var actIndex = 0
    @State private var hop: CGFloat = 0
    @State private var hasArrived = false

    private static let acts: [Mood] = [.happy, .shocked, .smug, .laughing, .wink, .confused, .tongueOut]
    private static let width = WelcomeView.size.width
    private static let height = WelcomeView.stageHeight
    private static let mirrorSize: CGFloat = 196

    init(model: WelcomeModel) {
        _model = ObservedObject(wrappedValue: model)
        _app = ObservedObject(wrappedValue: model.app)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.stageTop, Theme.stageBottom], startPoint: .top, endPoint: .bottom)
            if model.step == .hello {
                saidWord
                    .position(x: Self.width / 2 + 182, y: 62)
                    .transition(pop)
            }
            if model.step == .warmUp {
                mirror
                    .position(x: Self.width / 2 - 132, y: Self.height / 2 + 6)
                    .transition(pop)
            }
            if model.step == .shortcut {
                keys
                    .transition(pop)
            }
            PopLines(trigger: model.catches)
                .frame(width: 330, height: 270)
                .position(mascotPlace)
            mascot
            if model.step == .memes {
                FolderCards(indexer: model.app.indexer, isCollecting: model.isCollecting)
                    .position(x: Self.width / 2, y: Self.height - 64)
                    .transition(reduceMotion ? .opacity : .offset(y: 140).combined(with: .opacity))
            }
        }
        .frame(width: Self.width, height: Self.height)
        .clipped()
        .onContinuousHover { phase in
            switch phase {
            case let .active(place):
                pointer = CGPoint(x: min(1, max(-1, (place.x / Self.width - 0.5) * 2)),
                                  y: min(1, max(-1, (place.y / Self.height - 0.5) * 2)))
            case .ended:
                pointer = .zero
            }
        }
        .task(id: model.step) {
            await sayHello()
        }
        .onChange(of: model.catches) { _, _ in
            jump()
        }
        .onAppear {
            guard !reduceMotion else {
                hasArrived = true
                return
            }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.58).delay(0.12)) { hasArrived = true }
        }
    }

    private var pop: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity)
    }

    // MARK: The mascot

    private var mascot: some View {
        LivingMascot(face: face, floats: model.step != .shortcut)
            .animation(.spring(response: 0.3, dampingFraction: 0.68), value: face)
            .frame(width: mascotWidth)
            .shadow(color: Color.black.opacity(0.16), radius: 14, x: 0, y: 10)
            .scaleEffect(hasArrived ? 1 : 0.3, anchor: .bottom)
            .scaleEffect(x: 1 - hop * 0.05, y: 1 + hop * 0.08, anchor: .bottom)
            .offset(y: -hop * 20)
            .opacity(hasArrived ? 1 : 0)
            .position(mascotPlace)
            .offset(y: isOnKey && model.shortcutPressed ? 7 : 0)
            .animation(.spring(response: 0.16, dampingFraction: 0.7), value: model.shortcutPressed)
    }

    private var face: MascotFace {
        switch model.step {
        case .hello:
            var face = MascotFace(Self.acts[actIndex])
            // It keeps an eye on the pointer, except while the act looks somewhere itself.
            if face.gazeX == 0 && face.gazeY == 0 { face = looking(face) }
            return face
        case .warmUp:
            guard model.cameraState == .live else { return looking(.icon) }
            return model.warmUp.isDone ? MascotFace(.laughing) : model.copiedFace
        case .memes:
            var face = MascotFace.icon
            face.gazeY = 1
            face.gazeX = pointer.x * 0.8
            return face
        case .shortcut:
            return model.shortcutPressed ? MascotFace(.laughing) : looking(.icon)
        }
    }

    private func looking(_ face: MascotFace) -> MascotFace {
        var face = face
        face.gazeX = pointer.x
        face.gazeY = pointer.y
        return face
    }

    private var mascotWidth: CGFloat {
        switch model.step {
        case .hello: return 266
        case .warmUp: return 216
        case .memes: return 186
        case .shortcut: return isOnKey ? 92 : 128
        }
    }

    private var mascotPlace: CGPoint {
        let middle = Self.width / 2
        switch model.step {
        case .hello: return CGPoint(x: middle, y: Self.height / 2 + 18)
        case .warmUp: return CGPoint(x: middle + 132, y: Self.height / 2 + 6)
        case .memes: return CGPoint(x: middle, y: 124)
        case .shortcut:
            guard isOnKey else { return CGPoint(x: middle, y: 82) }
            let row = keyRow
            return CGPoint(x: row.lastMiddle, y: Self.height / 2 + 4)
        }
    }

    private func jump() {
        guard !reduceMotion else { return }
        withAnimation(.spring(response: 0.18, dampingFraction: 0.6)) { hop = 1 }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 160_000_000)
            withAnimation(.spring(response: 0.4, dampingFraction: 0.45)) { hop = 0 }
        }
    }

    /// Hello: one mood after another, each with its word, as the search would read it.
    private func sayHello() async {
        guard model.step == .hello else { return }
        actIndex = 0
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 2_100_000_000)
            guard !Task.isCancelled else { return }
            actIndex = (actIndex + 1) % Self.acts.count
        }
    }

    /// The word for the face it makes, in the token the search field uses.
    private var saidWord: some View {
        let word = Self.acts[actIndex].label
        return HStack(spacing: 7) {
            Image(systemName: "face.smiling")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.accent)
            Text(verbatim: word)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(Theme.text)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background(Capsule().fill(Theme.mascotInk))
        .fixedSize()
        .id(word)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
        // One place for every word: it grows to the right of the mascot.
        .frame(width: 180, alignment: .leading)
        .animation(.spring(response: 0.32, dampingFraction: 0.66), value: actIndex)
        .accessibilityHidden(true)
    }

    // MARK: Warm-up: the mirror

    private var mirror: some View {
        ZStack {
            Circle().fill(Theme.mascotInk)
            if model.cameraState == .live || model.cameraState == .starting {
                CameraPreviewView(session: app.camera.session)
                    .opacity(model.cameraState == .live ? 1 : 0)
                    .allowsHitTesting(false)
            }
            if model.cameraState != .live {
                Image(systemName: model.cameraState == .denied || model.cameraState == .missing ? "video.slash.fill" : "camera.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundColor(Color.white.opacity(0.9))
                    .opacity(model.cameraState == .starting ? 0.4 : 1)
            }
        }
        .frame(width: Self.mirrorSize, height: Self.mirrorSize)
        .clipShape(Circle())
        .overlay { Circle().stroke(Color.white.opacity(0.35), lineWidth: 6).padding(-6) }
        .overlay {
            Circle()
                .trim(from: 0, to: model.warmUp.isDone ? 1 : CGFloat(model.warmUp.progress))
                .stroke(Color.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(-6)
                .opacity(model.warmUp.isDone || model.warmUp.progress > 0.02 ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: model.warmUp.progress)
        }
        .animation(.easeOut(duration: 0.25), value: model.cameraState)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.cameraState == .live ? "Your live camera, mirrored" : "The camera is off")
    }

    // MARK: Shortcut: the keys

    private static let keySize: CGFloat = 132
    private static let keySpacing: CGFloat = 18

    /// ⌥M as it comes: the M key is the mascot's own.
    private var isOnKey: Bool { app.hotKey.keycaps.last == "M" }

    private var keyRow: (size: CGFloat, lastMiddle: CGFloat) {
        let count = CGFloat(max(1, app.hotKey.keycaps.count))
        let size = isOnKey ? min(Self.keySize, (Self.width - 80 - (count - 1) * Self.keySpacing) / count) : 104
        let total = count * size + (count - 1) * Self.keySpacing
        return (size, Self.width / 2 + total / 2 - size / 2)
    }

    private var keys: some View {
        let caps = app.hotKey.keycaps
        let size = keyRow.size
        return HStack(spacing: Self.keySpacing) {
            ForEach(Array(caps.enumerated()), id: \.offset) { index, cap in
                BigKey(label: isOnKey && index == caps.count - 1 ? nil : cap, size: size, isDown: model.shortcutPressed)
            }
        }
        .position(x: Self.width / 2, y: isOnKey ? Self.height / 2 + 6 : Self.height - 92)
        .opacity(app.hotKeyAvailable ? 1 : 0.45)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: app.hotKey.accessibilityName))
    }
}

/// A key the size of a hand: it goes down when the shortcut is pressed.
private struct BigKey: View {
    /// nil: the mascot sits on it.
    let label: String?
    let size: CGFloat
    let isDown: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
        ZStack {
            // The key's side, which its top sinks into.
            shape.fill(Color.black)
                .shadow(color: Color.black.opacity(0.22), radius: 16, x: 0, y: 14)
                .offset(y: 9)
            shape.fill(Theme.mascotInk)
                .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                .overlay {
                    if let label {
                        Text(verbatim: label)
                            .font(.system(size: size * (label.count > 2 ? 0.26 : 0.46), weight: .medium))
                            .foregroundColor(.white)
                    }
                }
                .offset(y: isDown ? 7 : 0)
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.16, dampingFraction: 0.7), value: isDown)
    }
}

/// The folders MemeMe looks in, as three cards in front of the mascot; while it looks, they hop in turn.
private struct FolderCards: View {
    @ObservedObject var indexer: LibraryIndexer
    let isCollecting: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let folders: [(symbol: String, name: String)] = [
        ("arrow.down.circle.fill", "Downloads"), ("menubar.dock.rectangle", "Desktop"), ("camera.viewfinder", "Screenshots"),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !indexer.isIndexing || reduceMotion)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(spacing: 14) {
                ForEach(Array(Self.folders.enumerated()), id: \.offset) { index, folder in
                    card(symbol: folder.symbol, name: folder.name)
                        .rotationEffect(.degrees(Double(index - 1) * 3))
                        .offset(y: (index == 1 ? -6 : 0) - lift(index, at: time))
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Downloads, Desktop and Screenshots")
    }

    private func lift(_ index: Int, at time: TimeInterval) -> CGFloat {
        guard indexer.isIndexing, !reduceMotion else { return 0 }
        return CGFloat(max(0, sin(time * 5 - Double(index) * 1.1))) * 10
    }

    private func card(symbol: String, name: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: isCollecting && !indexer.isIndexing ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundColor(Theme.stageBottom)
                .frame(height: 30)
            Text(verbatim: name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Theme.mascotInk)
        }
        .frame(width: 136, height: 98)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white)
                .shadow(color: Color.black.opacity(0.18), radius: 12, x: 0, y: 8)
        }
    }
}

/// The comic-book lines that burst out around the mascot when a face is caught.
private struct PopLines: View {
    let trigger: Int

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// 0: in, 1: out and gone.
    @State private var progress: Double = 1

    var body: some View {
        Burst(progress: progress)
            .stroke(Color.white, style: StrokeStyle(lineWidth: 7, lineCap: .round))
            .opacity(progress < 1 ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: trigger) { _, _ in
                guard !reduceMotion else { return }
                progress = 0
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 20_000_000)
                    withAnimation(.easeOut(duration: 0.55)) { progress = 1 }
                }
            }
    }

    private struct Burst: Shape {
        var progress: Double
        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        func path(in rect: CGRect) -> Path {
            var path = Path()
            // Each line's tail catches up with its head, so it shrinks away instead of fading.
            let head = 0.74 + 0.26 * progress
            let tail = 0.74 + 0.26 * progress * progress
            guard head - tail > 0.004 else { return path }
            for index in 0..<12 {
                let angle = Double(index) / 12 * 2 * .pi + .pi / 12
                func point(_ reach: Double) -> CGPoint {
                    CGPoint(x: rect.midX + cos(angle) * reach * rect.width / 2, y: rect.midY + sin(angle) * reach * rect.height / 2)
                }
                path.move(to: point(tail))
                path.addLine(to: point(head))
            }
            return path
        }
    }
}

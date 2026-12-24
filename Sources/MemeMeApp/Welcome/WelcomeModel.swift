import AppKit
import AVFoundation
import Combine
import MemeMeCore

/// The welcome window's state: which step shows, the camera for the warm-up, and the face the mascot makes.
@MainActor
final class WelcomeModel: ObservableObject {
    enum Step: Int, CaseIterable { case hello, warmUp, memes, shortcut }

    /// The warm-up's camera. `ask`: nothing on yet, a button turns it on; `missing`: none connected, or it never sent
    /// a picture.
    enum CameraState: Equatable { case ask, asking, starting, live, denied, missing }

    /// How the window closed. `finished`: ⌥M (or the button) on the last step; `skipped`: earlier. Both open the panel.
    enum Ending: Equatable { case finished, skipped, closed }

    let app: AppModel
    /// The window controller's: close the window, and open the panel unless it was just `closed`.
    var onEnd: ((Ending) -> Void)?

    @Published private(set) var step: Step = .hello
    /// Which way the steps move, for their transition.
    @Published private(set) var isGoingBack = false
    @Published var cameraState: CameraState = .ask
    @Published var warmUp = FaceWarmUp()
    /// The mascot copying you, steadied.
    @Published var copiedFace: MascotFace = .icon
    /// Up by one with each face caught: the ring flashes and the mascot hops.
    @Published private(set) var catches = 0
    /// The shortcut was pressed on the last step: its keys go down, then the panel opens.
    @Published private(set) var shortcutPressed = false

    private var baseline: RestingBaseline
    private var cameraTimeout: Task<Void, Never>?
    private var pressTask: Task<Void, Never>?
    private var hasEnded = false

    private static let cameraPatience: UInt64 = 8_000_000_000
    private static let pressPause: UInt64 = 420_000_000

    init(app: AppModel) {
        self.app = app
        baseline = app.baseline
    }

    // MARK: Steps

    func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else {
            pressShortcut()
            return
        }
        isGoingBack = false
        go(to: next)
    }

    func goBack() {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        isGoingBack = true
        go(to: previous)
    }

    private func go(to next: Step) {
        if step == .warmUp { stopCamera() }
        step = next
        if next == .warmUp { enterWarmUp() }
    }

    func skip() {
        end(.skipped)
    }

    /// ⌥M while the window is open, or the last step's button. On the last step the keys go down first; earlier, who
    /// presses it knows it already.
    func pressShortcut() {
        guard step == .shortcut else {
            end(.skipped)
            return
        }
        guard !shortcutPressed else { return }
        shortcutPressed = true
        pressTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: WelcomeModel.pressPause)
            guard !Task.isCancelled else { return }
            self?.end(.finished)
        }
    }

    func end(_ ending: Ending) {
        guard !hasEnded else { return }
        hasEnded = true
        pressTask?.cancel()
        stopCamera()
        if ending == .finished { app.completeFirstRun() }
        onEnd?(ending)
    }

    // MARK: Warm-up

    private func enterWarmUp() {
        if warmUp.isDone { warmUp = FaceWarmUp() }
        copiedFace = .icon
        refreshCamera()
    }

    /// Allowed already and free: it starts by itself. Else a button asks first, so neither macOS's question nor the
    /// camera's light comes out of nowhere.
    func refreshCamera() {
        guard step == .warmUp, cameraState != .asking, cameraState != .live, cameraState != .starting else { return }
        app.camera.refreshAuthorization()
        guard let device = app.camera.usableDevice else {
            cameraState = .missing
            return
        }
        switch app.camera.authorization {
        case .authorized:
            if device.isInUseByAnotherApplication { cameraState = .ask } else { startCamera() }
        case .notDetermined:
            cameraState = .ask
        default:
            cameraState = .denied
        }
    }

    func turnOnCamera() {
        guard step == .warmUp, cameraState == .ask else { return }
        guard app.camera.authorization == .notDetermined else {
            startCamera()
            return
        }
        cameraState = .asking
        Task { [weak self] in
            guard let self else { return }
            let granted = await self.app.camera.requestAccess()
            // They may have gone on, or closed the window, while macOS asked.
            guard self.cameraState == .asking else { return }
            guard self.step == .warmUp, !self.hasEnded else {
                self.cameraState = .ask
                return
            }
            if granted { self.startCamera() } else { self.cameraState = .denied }
        }
    }

    func openCameraSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        _ = NSWorkspace.shared.open(url)
    }

    private func startCamera() {
        cameraState = .starting
        app.onWelcomeSample = { [weak self] sample in
            self?.take(sample)
        }
        app.camera.start()
        cameraTimeout?.cancel()
        cameraTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: WelcomeModel.cameraPatience)
            guard let self, !Task.isCancelled, self.cameraState == .starting else { return }
            self.stopCamera()
            self.cameraState = .missing
        }
    }

    /// Lets go of the camera (the next step, the window hidden or closed), keeping what it learned of the resting face.
    func stopCamera() {
        cameraTimeout?.cancel()
        cameraTimeout = nil
        guard app.onWelcomeSample != nil else { return }
        app.onWelcomeSample = nil
        app.camera.stop()
        if app.baseline != baseline { app.baseline = baseline }
        if cameraState == .live || cameraState == .starting { cameraState = .ask }
    }

    /// A camera frame: the mascot copies it, and it counts toward the face asked for.
    func take(_ sample: ExpressionSample) {
        guard step == .warmUp, !hasEnded else { return }
        if cameraState != .live { cameraState = .live }
        if let face = sample.face {
            if warmUp.isRest(sample, baseline: baseline) { baseline.observe(face, shape: sample.shape) }
            let target = MascotFace(copying: face, shape: sample.shape, baseline: baseline)
            copiedFace = copiedFace.blended(toward: target, amount: 0.6)
        }
        if warmUp.ingest(sample, baseline: baseline) {
            catches += 1
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
    }

    // MARK: Your memes

    var isCollecting: Bool { !app.store.settings.watchedFolders.isEmpty }

    func findMemes() {
        guard !isCollecting else { return }
        app.findMyMemes()
        objectWillChange.send()
    }

    var opensAtLogin: Bool {
        get { app.store.settings.openAtLogin }
        set {
            guard newValue != opensAtLogin else { return }
            app.toggleOpenAtLogin()
            objectWillChange.send()
        }
    }
}

import AppKit
import SwiftUI

/// Shows the welcome window: by itself on the first launch, and again from the menu-bar icon's Welcome Tour…
@MainActor
final class WelcomeWindowController: NSObject, NSWindowDelegate {
    private let app: AppModel
    /// Called once the window is gone.
    var onEnd: ((WelcomeModel.Ending) -> Void)?

    private var window: NSWindow?
    private var model: WelcomeModel?

    init(app: AppModel) {
        self.app = app
    }

    var isOpen: Bool { window != nil }

    func show() {
        if window == nil { open() }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The panel's shortcut was pressed while the window is open.
    func pressShortcut() {
        // On the last step it may sit behind other windows: its keys going down should be seen.
        window?.orderFrontRegardless()
        model?.pressShortcut()
    }

    /// The panel opens some other way (the menu, opening the app again): the tour gives way.
    func dismiss() {
        model?.end(.closed)
    }

    private func open() {
        let model = WelcomeModel(app: app)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: WelcomeView.size),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: true
        )
        window.title = "Welcome to MemeMe"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.contentView = NSHostingView(rootView: WelcomeView(model: model))
        window.setContentSize(WelcomeView.size)
        window.center()
        window.delegate = self
        model.onEnd = { [weak self] ending in
            self?.close(ending)
        }
        self.window = window
        self.model = model
    }

    private func close(_ ending: WelcomeModel.Ending) {
        guard let window else { return }
        self.window = nil
        model = nil
        window.delegate = nil
        window.close()
        onEnd?(ending)
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        model?.end(.closed)
    }

    /// Back from System Settings, or from another app's call: the camera may be allowed (or free) now.
    func windowDidBecomeKey(_ notification: Notification) {
        model?.refreshCamera()
    }

    /// The camera never runs behind other windows.
    func windowDidChangeOcclusionState(_ notification: Notification) {
        guard let window, !window.occlusionState.contains(.visible) else { return }
        model?.stopCamera()
    }
}

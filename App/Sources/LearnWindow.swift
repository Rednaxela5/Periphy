import AppKit
import PeriphyCore
import SwiftUI

/// Opens the tutorial window, one at a time. Closing it ends the recording.
@MainActor
final class LearnWindow: NSObject, NSWindowDelegate {
    private let app: AppModel
    private var window: NSWindow?
    private var model: LearnModel?

    init(app: AppModel) {
        self.app = app
    }

    func show(_ receiver: UnknownReceiver) {
        // A tutorial that is already running is not thrown away.
        if window == nil {
            let model = LearnModel(receiver: receiver, app: app)
            let view = LearnView(model: model) { [weak self] in self?.window?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Learn This Device"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.model = model
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model?.stop()
        model = nil
        window = nil
    }
}

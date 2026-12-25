import AppKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Kept here because `NSApplication` does not retain its delegate.
    private static let shared = AppDelegate()

    private let model = AppModel.standard()
    private var statusItem: StatusItemController?

    static func main() {
        NSApplication.shared.delegate = shared
        NSApplication.shared.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = StatusItemController(model: model)
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }
}

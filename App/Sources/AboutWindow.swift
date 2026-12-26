import AppKit
import SwiftUI

/// Opens the About window, and the notices of other projects from there.
@MainActor
final class AboutWindow {
    private lazy var about = window("About Periphy", AboutView { [weak self] in self?.showNotices() })
    private lazy var notices = window("Acknowledgements", NoticesView())

    func show() { show(about) }
    private func showNotices() { show(notices) }

    private func show(_ window: NSWindow) {
        if !window.isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func window(_ title: String, _ view: some View) -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = title
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        return window
    }
}

private struct AboutView: View {
    let showNotices: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Periphy").font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("Version \(AppVersion.app) (\(AppVersion.build))").foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("Shows the battery level of your wireless devices.")
            HStack(spacing: 20) {
                Link("GitHub", destination: Project.page)
                Link("Donate", destination: Project.donations)
                Button("Acknowledgements", action: showNotices).buttonStyle(.link)
            }
            VStack(spacing: 4) {
                Text("Free and open source under the MIT License.")
                Text("Not affiliated with any device maker.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .padding(28)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct NoticesView: View {
    private let text = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "The notices are missing from this copy of Periphy."

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 640, height: 480)
    }
}

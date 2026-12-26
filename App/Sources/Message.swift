import AppKit
import SwiftUI

/// A question or a piece of news, with the logo and the text centered.
/// `NSAlert` puts both on the left since macOS 26, and there is no setting for it.
@MainActor
enum Message {
    /// Waits for an answer and returns the index of the pressed button. The first one is the default.
    /// Escape presses the last button if there is a way to say no, and the only one otherwise.
    @discardableResult
    static func show(_ title: String, _ text: String, buttons: [String] = ["OK"], escapeWorks: Bool = true) -> Int {
        let panel = MessagePanel(contentRect: .zero, styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        let view = NSHostingView(rootView: MessageView(title: title, text: text, buttons: buttons) {
            NSApp.stopModal(withCode: NSApplication.ModalResponse($0))
        })
        // Measured outside the window, where the hidden title bar does not count.
        let size = view.fittingSize
        view.sizingOptions = []
        panel.contentView = view
        panel.setContentSize(size)
        panel.escapeAnswer = escapeWorks ? buttons.count - 1 : nil
        // Not visible, but VoiceOver reads it.
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            panel.standardWindowButton(button)?.isHidden = true
        }
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        let answer = NSApp.runModal(for: panel)
        panel.close()
        return answer.rawValue
    }
}

private final class MessagePanel: NSPanel {
    var escapeAnswer: Int?

    override func cancelOperation(_ sender: Any?) {
        guard let escapeAnswer else { return NSSound.beep() }
        NSApp.stopModal(withCode: NSApplication.ModalResponse(escapeAnswer))
    }
}

private struct MessageView: View {
    let title: String
    let text: String
    let buttons: [String]
    let answer: (Int) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 12)
            Text(text)
                .font(.callout)
                .padding(.top, 6)
            // The default is on the right, as in other Mac dialogs.
            HStack(spacing: 8) {
                ForEach(buttons.indices.reversed(), id: \.self) { index in
                    if index == 0 {
                        button(index).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    } else {
                        button(index).buttonStyle(.bordered)
                    }
                }
            }
            .controlSize(.large)
            .padding(.top, 20)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 280)
        .ignoresSafeArea()
    }

    private func button(_ index: Int) -> some View {
        Button { answer(index) } label: { Text(buttons[index]).frame(maxWidth: .infinity) }
    }
}

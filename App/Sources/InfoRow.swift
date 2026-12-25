import AppKit

/// A menu row that only shows text, with text levels like the macOS battery menu.
/// It uses its own view because macOS dims the text of normal rows without an action.
@MainActor
final class InfoRow: NSMenuItem {
    enum Style {
        case heading, primary, detail
    }

    let style: Style

    private let label = NSTextField(labelWithString: "")

    /// Lines the text up with the normal rows, which moved in macOS 26.
    private static let inset: CGFloat = {
        if #available(macOS 26, *) { return 16 }
        return 14
    }()

    init(_ style: Style) {
        self.style = style
        super.init(title: "", action: nil, keyEquivalent: "")
        let size = NSFont.menuFont(ofSize: 0).pointSize
        switch style {
        case .heading:
            label.font = .systemFont(ofSize: size, weight: .semibold)
            label.textColor = .labelColor
        case .primary:
            label.font = .menuFont(ofSize: 0)
            label.textColor = .labelColor
        case .detail:
            label.font = .menuFont(ofSize: size - 1)
            label.textColor = .secondaryLabelColor
        }
        let row = NSView()
        row.autoresizingMask = .width
        row.addSubview(label)
        view = row
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("not used")
    }

    func show(_ text: String) {
        guard text != title else { return }
        title = text
        label.stringValue = text
        label.sizeToFit()
        let height = label.frame.height + 6
        // A label draws its text 2 points inside its frame.
        label.setFrameOrigin(NSPoint(x: Self.inset - 2, y: 3))
        view?.setFrameSize(NSSize(width: label.frame.width - 4 + Self.inset * 2, height: height))
    }
}

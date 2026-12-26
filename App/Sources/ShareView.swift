import AppKit
import PeriphyCore
import SwiftUI

/// Shows everything that would be shared, and opens the browser or mail app. Periphy itself sends nothing.
struct ShareView: View {
    let profile: Profile
    /// The official profiles, to see whether the device is known already.
    let published: [Profile]
    let open: (URL) -> Void
    let close: () -> Void

    @State private var name: String
    @State private var brand: String
    @State private var notes = ""
    /// What the person has to do next, after something was opened.
    @State private var message: String?

    init(profile: Profile, published: [Profile], open: @escaping (URL) -> Void, close: @escaping () -> Void) {
        self.profile = profile
        self.published = published
        self.open = open
        self.close = close
        _name = State(initialValue: profile.name)
        _brand = State(initialValue: profile.brand)
    }

    private var share: ProfileShare? {
        try? ProfileShare(profile: profile, name: name, brand: brand, notes: notes, appVersion: AppVersion.app,
                          systemVersion: AppVersion.system, published: published)
    }

    var body: some View {
        let share = share
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(share?.published == nil ? "Share this device" : "This device is already supported")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(share?.published == nil
                        ? "Others with the same device can then see its battery without the tutorial."
                        : "There is a profile with the same IDs and name. You can confirm that it works for you.")
                    form
                    if let share { preview(share) } else { Text("Enter a name and a brand.").foregroundStyle(.secondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let message { Label(message, systemImage: "doc.on.clipboard").fixedSize(horizontal: false, vertical: true) }
                buttons(share)
            }
            .padding(16)
        }
        .frame(width: 540, height: 560)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(alignment: .leadingFirstTextBaseline) {
                GridRow {
                    Text("Name")
                    TextField("Name", text: $name, prompt: Text("Name on the device")).labelsHidden()
                }
                GridRow {
                    Text("Brand")
                    TextField("Brand", text: $brand, prompt: Text("Maker of the device")).labelsHidden()
                }
                GridRow {
                    Text("Notes")
                    TextField("Notes", text: $notes, prompt: Text("Optional"), axis: .vertical).lineLimit(1...4).labelsHidden()
                }
            }
            Text("What you share is public. Use the name of the product, not your own.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func preview(_ share: ProfileShare) -> some View {
        let fields = share.published == nil ? share.fields : share.confirmation
        VStack(alignment: .leading, spacing: 8) {
            Text("What will be shared").fontWeight(.medium)
            VStack(alignment: .leading, spacing: 4) {
                if share.published == nil {
                    ForEach(share.summary, id: \.self) { Text($0) }
                } else {
                    ForEach(fields, id: \.id) { Text("\($0.label): \($0.value)") }
                }
            }
            .textSelection(.enabled)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            if share.published == nil {
                DisclosureGroup("The exact text, and nothing else") {
                    Text(fields.map { "\($0.label):\n\($0.value)" }.joined(separator: "\n\n"))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 6)
                }
                if share.profile.connections.bluetooth != nil {
                    Text("The Bluetooth name comes from the device. If you gave it your own name, do not share it.")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func buttons(_ share: ProfileShare?) -> some View {
        HStack {
            Button(message == nil ? "Cancel" : "Done", action: close).keyboardShortcut(.cancelAction)
            Spacer()
            if let share, let link = share.confirmLink(repository: Project.repository) {
                Button("Confirm It Works") {
                    open(link.url)
                    message = "Your browser opened the form. Choose whether it works, then submit it there."
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("No GitHub Account? Email It") { use(try? share?.emailLink(to: Project.email), "Your mail app opened a message. Send it from there.") }
                    .disabled(share == nil)
                Button("Share with GitHub") {
                    use(try? share?.newDeviceLink(repository: Project.repository), "Your browser opened the form. Check it, then submit it there.")
                }
                .keyboardShortcut(.defaultAction)
                .disabled(share == nil)
            }
        }
    }

    private func use(_ link: ProfileShare.Link?, _ text: String) {
        guard let link else { return }
        if let clipboard = link.clipboard {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clipboard, forType: .string)
            message = "The profile is too long for the link, so it was copied. Paste it with Cmd+V where the text says so. " + text
        } else {
            message = text
        }
        open(link.url)
    }
}

/// Opens the share window, one per profile.
@MainActor
final class ShareWindow: NSObject, NSWindowDelegate {
    private let app: AppModel
    private var windows: [String: NSWindow] = [:]

    init(app: AppModel) {
        self.app = app
    }

    func show(_ profile: Profile) {
        // A window that is already open may hold notes, so it stays as it is.
        let window = windows[profile.id] ?? makeWindow(profile)
        windows[profile.id] = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow(_ profile: Profile) -> NSWindow {
        let id = profile.id
        let view = ShareView(profile: profile, published: app.officialProfiles, open: { NSWorkspace.shared.open($0) },
                             close: { [weak self] in self?.windows[id]?.close() })
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "Share a Device"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        windows = windows.filter { $0.value !== window }
    }
}

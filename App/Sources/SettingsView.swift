import PeriphyCore
import ServiceManagement
import SwiftUI

/// The tabs of the settings window. `SettingsWindow` puts them in its toolbar.
struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var notifications: NotificationService
    @ObservedObject var updater: AppUpdater
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLaunchAtLogin))
                if loginStatus == .requiresApproval {
                    row("macOS needs your OK in Login Items.") {
                        Button("Open Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                }
                if let loginError { Text(loginError).foregroundStyle(.secondary) }
            }
            Section("Menu Bar") {
                Picker("Show", selection: Binding(get: { model.settings.pinnedDeviceID }, set: { model.pin($0) })) {
                    Text("Automatic (lowest battery)").tag(String?.none)
                    ForEach(model.options) { Text($0.name).tag(String?.some($0.id)) }
                }
                Toggle("Show the percentage next to the ring",
                       isOn: Binding(get: { model.settings.showsText }, set: { model.setShowsText($0) }))
            }
            if updater.isAvailable {
                Section("Updates") {
                    Toggle("Check for app updates once a day", isOn: $updater.checksAutomatically)
                }
            }
            if notifications.isDenied {
                Section("Notifications") {
                    row("Notifications are off for Periphy.") {
                        Button("Open System Settings…") { notifications.openSystemSettings() }
                    }
                }
            }
            Section {
                row("Raw messages from dongles") {
                    Button("Open Report Log") { model.openReportLog() }.disabled(!model.hasReportLog)
                }
            }
        }
        .formStyle(.grouped)
        // As tall as its rows, so the window has no empty space.
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: SettingsWindow.width)
        .task { await refresh() }
        // The user may have changed something in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
    }

    /// `LabeledContent` lines up the texts, which leaves a button too high in its row.
    private func row(_ title: String, @ViewBuilder button: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            button()
        }
    }

    private func refresh() async {
        loginStatus = SMAppService.mainApp.status
        await notifications.update()
    }

    private func setLaunchAtLogin(_ on: Bool) {
        loginError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            loginError = "macOS could not change this: \(error.localizedDescription)"
        }
        loginStatus = SMAppService.mainApp.status
    }
}

struct DeviceSettings: View {
    @ObservedObject var model: AppModel
    let share: (Profile) -> Void

    var body: some View {
        Group {
            if model.options.isEmpty, model.ownProfiles.isEmpty {
                Text("Devices appear here once they have been connected.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    ForEach(model.options) { section(for: $0) }
                    if !model.ownProfiles.isEmpty {
                        Section("Your Profiles") {
                            ForEach(model.ownProfiles) { profile in
                                HStack {
                                    Text(profile.name)
                                    Spacer()
                                    Button("Share…") { share(profile) }
                                }
                            }
                        }
                    }
                }
                .formStyle(.grouped)
            }
        }
        // The list can be long, so this tab scrolls.
        .frame(width: SettingsWindow.width, height: 420)
    }

    private static func after(_ hours: Double) -> String {
        if hours < 1 { return "After \(Int((hours * 60).rounded())) minutes" }
        return "After \(hours.formatted()) \(hours == 1 ? "hour" : "hours")"
    }

    private func section(for device: DeviceOptions) -> some View {
        Section {
            TextField("Name", text: Binding(get: { device.customName }, set: { model.rename(device.id, to: $0) }),
                      prompt: Text(device.detectedName))
            if let threshold = device.lowBatteryThreshold {
                Picker("Low battery alert",
                       selection: Binding(get: { threshold }, set: { model.setLowBatteryThreshold(device.id, $0) })) {
                    ForEach(AppSettings.thresholdChoices(including: threshold), id: \.self) { Text("At \($0)%").tag($0) }
                }
            }
            if let hours = device.chargeReminderHours {
                Picker("Charge reminder",
                       selection: Binding(get: { hours }, set: { model.setChargeReminderHours(device.id, $0) })) {
                    ForEach(AppSettings.reminderChoices(including: hours), id: \.self) { Text(Self.after($0)).tag($0) }
                }
            }
            if let conflict = model.conflicts.first(where: { $0.id == device.id || $0.officialIDs.contains(device.id) }) {
                Picker("Profile", selection: Binding(
                    get: { model.settings.profileChoices[conflict.id] ?? .bundled },
                    set: { model.choose($0, for: conflict) }
                )) {
                    Text("Official").tag(ProfileSource.bundled)
                    Text("My own").tag(ProfileSource.user)
                }
            }
        } header: {
            Text(device.isConnected ? device.name : "\(device.name) (not connected)")
        }
    }
}

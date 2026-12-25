import PeriphyCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let notifications: NotificationService

    var body: some View {
        TabView {
            GeneralSettings(model: model, notifications: notifications)
                .tabItem { Label("General", systemImage: "gearshape") }
            DeviceSettings(model: model)
                .tabItem { Label("Devices", systemImage: "computermouse") }
        }
        .padding(.top, 10)
        .frame(width: 460, height: 420)
    }
}

private struct GeneralSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var notifications: NotificationService
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(get: { loginStatus == .enabled }, set: setLaunchAtLogin))
                if loginStatus == .requiresApproval {
                    LabeledContent("macOS needs your OK in Login Items.") {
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
            if notifications.isDenied {
                Section("Notifications") {
                    LabeledContent("Notifications are off for Periphy.") {
                        Button("Open System Settings…") { notifications.openSystemSettings() }
                    }
                }
            }
            Section {
                LabeledContent("Raw messages from dongles") {
                    Button("Open Report Log") { model.openReportLog() }.disabled(!model.hasReportLog)
                }
            }
        }
        .formStyle(.grouped)
        .task { await refresh() }
        // The user may have changed something in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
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

private struct DeviceSettings: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.options.isEmpty {
            Text("Devices appear here once they have been connected.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Form {
                ForEach(model.options) { section(for: $0) }
            }
            .formStyle(.grouped)
        }
    }

    private func section(for device: DeviceOptions) -> some View {
        Section {
            TextField("Name", text: Binding(get: { device.customName }, set: { model.rename(device.id, to: $0) }),
                      prompt: Text(device.detectedName))
            if let threshold = device.lowBatteryThreshold {
                LabeledContent("Low battery alert") {
                    Stepper("\(threshold)%",
                            value: Binding(get: { threshold }, set: { model.setLowBatteryThreshold(device.id, $0) }),
                            in: AppSettings.thresholds, step: 5)
                }
            }
            if let hours = device.chargeReminderHours {
                LabeledContent("Charge reminder after") {
                    Stepper("\(hours.formatted()) \(hours == 1 ? "hour" : "hours")",
                            value: Binding(get: { hours }, set: { model.setChargeReminderHours(device.id, $0) }),
                            in: AppSettings.reminderHours, step: 0.5)
                }
            }
        } header: {
            Text(device.isConnected ? device.name : "\(device.name) (not connected)")
        }
    }
}

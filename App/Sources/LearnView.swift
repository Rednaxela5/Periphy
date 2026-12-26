import AppKit
import PeriphyCore
import SwiftUI

struct LearnView: View {
    @ObservedObject var model: LearnModel
    let share: (Profile) -> Void
    let close: () -> Void

    @State private var asksToReplace = false
    @State private var rivalNames = ""

    var body: some View {
        VStack(spacing: 0) {
            header.padding([.horizontal, .top], 24).padding(.bottom, 16)
            content
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            buttons.padding(16)
        }
        .frame(width: 520, height: 460)
        .alert("Replace your profile?", isPresented: $asksToReplace) {
            Button("Replace") { model.save() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You already have a profile for this device: \(rivalNames). It will be moved to the Trash.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if model.screen != .saved, model.screen != .controller {
                ProgressView(value: Double(model.progress.step), total: Double(model.progress.total))
                    .accessibilityLabel("Step \(model.progress.step) of \(model.progress.total)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var title: String {
        let noun = model.type.noun
        switch model.screen {
        case .device: return "What are you connecting?"
        case .controller: return "Game controllers work differently"
        case .cable:
            if model.cable == nil { return "Plug it into this Mac with its cable" }
            return model.cableIsUnplugged ? "Found your \(noun)" : "Now unplug it"
        case .bluetooth: return "Switch to Bluetooth and connect it"
        case .level: return "What is the battery level now?"
        case .receiver: return "Switch to 2.4GHz"
        case .prompt(.move):
            switch model.type {
            case .keyboard: return "Press a few keys"
            case .headset: return "Change the volume a few times"
            case .mouse: return "Move the mouse and click"
            case .controller, .other: return "Use the device for a moment"
            }
        case .prompt(.turnOff): return "Turn the \(noun) off and leave it off"
        case .prompt(.turnOn): return "Turn the \(noun) on again"
        case .prompt(.plugIn): return "Plug the charger in"
        case .prompt(.unplug): return "Unplug the charger"
        case .prompt(.connect): return ""
        case .result: return model.analysis?.battery == nil ? "The battery level was not found" : "Here is what Periphy found"
        case .saved: return "Your \(noun) is ready"
        }
    }

    @ViewBuilder private var content: some View {
        switch model.screen {
        case .device: device
        case .controller:
            Text("""
                Periphy reads game controllers over Bluetooth, through macOS itself. Connect yours that way and it \
                appears in the menu.

                It never opens a controller's receiver, because that can also carry what you press.
                """)
        case .cable: cable
        case .bluetooth: bluetooth
        case .level: level
        case .receiver: receiver
        case .prompt(let step): prompt(step)
        case .result: ResultView(model: model)
        case .saved: saved
        }
    }

    // MARK: Screens

    private var device: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Periphy can listen to “\(model.receiver.name)” and work out how it reports the battery. This takes a few minutes.")
            Picker("Type", selection: $model.type) {
                Text("Mouse").tag(DeviceType.mouse)
                Text("Keyboard").tag(DeviceType.keyboard)
                Text("Headset").tag(DeviceType.headset)
                Text("Game controller").tag(DeviceType.controller)
                Text("Other").tag(DeviceType.other)
            }
            .fixedSize()
            VStack(alignment: .leading, spacing: 6) {
                Text("It can connect by")
                // The tutorial is about the receiver, so this mode is always there.
                Toggle("2.4GHz receiver", isOn: .constant(true)).disabled(true)
                Toggle("Bluetooth", isOn: $model.hasBluetooth)
                Toggle("Cable", isOn: $model.hasCable)
            }
            note("It works best with the battery between 10% and 90%. Many receivers say 100% while charging, and a battery that really is full looks the same.")
            note("Periphy only listens, and only to the receiver's own data channel. Keystrokes, clicks and movement are never opened.")
        }
    }

    @ViewBuilder private var cable: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let cable = model.cable {
                found("Found \(cable.product ?? "a device without a name")", detail: "ID \(hex(cable.vendorID)):\(hex(cable.productID))")
                if model.cableIsUnplugged {
                    Text("Unplugged. You can continue.")
                } else {
                    waiting("Waiting for you to unplug it")
                }
                Button("Not This Device") { model.rejectCable() }
            } else {
                Text("This tells Periphy the real name of your \(model.type.noun).")
                waiting("Waiting for the cable")
                note("Already plugged in? Unplug it and plug it in again.")
            }
        }
    }

    private var bluetooth: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Over Bluetooth Periphy can read the real battery level. It is needed to recognize the level in the receiver's messages.")
            if model.readings.isEmpty {
                waiting("Waiting for a Bluetooth device with a battery level. This can take 20 seconds.")
            } else {
                Picker("Device", selection: $model.bluetoothID) {
                    if model.selectedReading == nil { Text("Choose…").tag(String?.none) }
                    ForEach(model.readings, id: \.peripheralID) {
                        Text("\($0.name ?? "Unnamed device"), \($0.level)%").tag(String?.some($0.peripheralID))
                    }
                }
                .fixedSize()
                if let reading = model.selectedReading { found("Battery: \(reading.level)%") }
            }
            Button("It Shows No Level…") { model.enterLevelInstead() }
        }
    }

    private var level: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Look at the \(model.type.noun)'s light, or at the maker's app on another computer.")
            HStack {
                TextField("Level", text: $model.levelText, prompt: Text("60"))
                    .labelsHidden()
                    .accessibilityLabel("Battery level in percent")
                    .multilineTextAlignment(.trailing)
                    .frame(width: 60)
                Text("%")
            }
            .disabled(model.levelIsUnknown)
            Toggle("I don't know", isOn: $model.levelIsUnknown)
            if model.levelIsUnknown {
                note("Periphy can still try. You will be asked whether the level it finds looks right.")
            } else {
                note("It should be within 2% of the real level.")
            }
        }
    }

    private var receiver: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Use the switch or button on your \(model.type.noun), and leave the receiver plugged in. Five short steps follow. Keep a wall charger or power bank ready.")
            if model.isListening {
                found("Listening to \(model.receiver.name)", detail: count(model.messageCount))
            } else if model.couldNotOpen {
                warning("macOS did not let Periphy listen to this receiver. Another app may be using it. Periphy keeps trying.")
            } else {
                waiting("Waiting for the receiver. Is it plugged in?")
            }
            if model.cableIsOnThisMac { cableWarning }
        }
    }

    private func prompt(_ step: LearnStep) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(instructions(for: step))
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("\(model.secondsLeft)")
                    .font(.system(size: 44, weight: .semibold).monospacedDigit())
                    .accessibilityLabel("\(model.secondsLeft) seconds left")
                Text(count(model.stepCount)).foregroundStyle(.secondary)
            }
            if model.secondsLeft == 0, step != .turnOff {
                Text("Nothing arrived in this step. If you have done it, continue. Otherwise take more time.")
            }
            if step != .turnOff { Button("More Time") { model.moreTime() } }
            if !model.isListening { warning("The receiver is gone. Plug it back in.") }
            if model.cableIsOnThisMac { cableWarning }
        }
    }

    private func instructions(for step: LearnStep) -> String {
        let noun = model.type.noun
        switch step {
        case .connect: return ""
        case .move:
            return model.type == .keyboard ? "Any keys will do. Periphy cannot see which ones you press." : "Keep going until the time is up."
        case .turnOff:
            return "Periphy waits until the receiver notices and then goes on by itself. That can take over a minute. "
                + "If you continue sooner, everything else still works, but Periphy may not know when the \(noun) is asleep."
        case .turnOn: return "Then use it once, so it wakes up."
        case .plugIn:
            return "Use a wall charger or power bank, not this Mac. On this Mac's cable, many devices leave the 2.4GHz link."
                + (model.hasCable ? "" : " If it cannot charge, just continue.")
        case .unplug: return "Then use the \(noun) once, so it wakes up."
        }
    }

    private var cableWarning: some View {
        warning("Something was plugged into this Mac. If it is your \(model.type.noun), use a wall charger or power bank instead.")
    }

    private var saved: some View {
        VStack(alignment: .leading, spacing: 16) {
            found("\(model.name) is in the menu", detail: savedDetail)
            Text("The profile is unverified: nobody has checked it yet. If the level looks wrong, delete the file and restart Periphy.")
            Text("You can share it, so it works right away for others with the same \(model.type == .other ? "device" : model.type.noun).")
            Button("Show Profile in Finder") {
                if let file = model.savedFile { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
        }
    }

    private var savedDetail: String {
        guard let level = model.savedLevel, level.hasSuffix("%") else { return "Its level appears with the next message from the receiver." }
        return "It shows \(level)."
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack {
            if model.screen != .saved, model.screen != .controller { Button("Cancel", action: close).keyboardShortcut(.cancelAction) }
            Spacer()
            if model.canGoBack, model.screen != .result { Button("Back") { model.back() } }
            switch model.screen {
            case .controller:
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .saved:
                Button("Share…") {
                    if let profile = model.savedProfile { share(profile) }
                }
                Button("Done", action: close).keyboardShortcut(.defaultAction)
            case .result:
                Button("Try Again") { model.tryAgain() }
                Button("Save") {
                    let rivals = model.rivals()
                    rivalNames = rivals.map(\.name).joined(separator: ", ")
                    if rivals.isEmpty { model.save() } else { asksToReplace = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!model.canSave)
            default:
                Button("Continue") { model.next() }.keyboardShortcut(.defaultAction).disabled(!model.canContinue)
            }
        }
    }

    private func count(_ count: Int) -> String { count == 1 ? "1 message" : "\(count) messages" }

    private func hex(_ value: Int) -> String { String(format: "%04X", value) }
}

private struct ResultView: View {
    @ObservedObject var model: LearnModel

    /// The page is still short. It says what a contributor could do.
    private static let contributing = URL(string: "https://github.com/Rednaxela5/Periphy/blob/main/docs/CONTRIBUTING.md")!

    var body: some View {
        if let analysis = model.analysis {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if analysis.messageCount == 0 {
                        silent
                    } else {
                        findings(analysis)
                        if analysis.battery != nil { form(analysis) }
                        details(analysis)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 16)
            }
        }
    }

    @ViewBuilder private var silent: some View {
        missing("No messages arrived",
                detail: "This receiver only answers when it is asked. Version 1 of Periphy only listens and never sends anything, so it cannot learn this receiver.")
        Text("If your \(model.type.noun) was not in 2.4GHz mode, switch it and try again.")
        Link("How to help with receivers like this", destination: Self.contributing)
    }

    @ViewBuilder private func findings(_ analysis: LearnAnalysis) -> some View {
        if let battery = analysis.battery {
            found("Battery \(sure(battery.confidence))found (\(battery.place))", detail: battery.explanation)
        } else {
            missing("Battery not found", detail: model.reference == nil
                ? "Messages arrived, but none clearly holds a level. Try again with the level from the device's light or the maker's app."
                : "Messages arrived, but none holds the level you gave. Check the level and try again.")
            Link("How to help with receivers like this", destination: Self.contributing)
        }
        if let charging = analysis.charging {
            found("Charging \(sure(charging.confidence))found (byte \(charging.byte))", detail: charging.explanation)
        } else if analysis.chargingIsElsewhere {
            missing("Charging cannot be used", detail: "The receiver reports it in a different message than the level. Profiles cannot describe that yet.")
        } else {
            missing("Charging not found", detail: model.cable != nil && model.hasCable
                ? "Periphy will still notice charging from this Mac. To find it over the receiver, try again with a wall charger."
                : "Periphy can work without it. To find it, try again with a wall charger.")
        }
        if analysis.battery != nil, analysis.online == nil {
            missing("Sleep signal not found",
                    detail: "Periphy will not notice when the \(model.type.noun) is off or asleep. To find it, try again and leave it off for the whole step.")
        }
        ForEach(analysis.remarks, id: \.self) { note($0) }
    }

    private func sure(_ confidence: LearnAnalysis.Confidence) -> String { confidence == .strong ? "" : "probably " }

    @ViewBuilder private func form(_ analysis: LearnAnalysis) -> some View {
        Divider()
        if model.needsConfirmation, let level = analysis.battery?.level {
            Toggle("\(level)% looks right for my \(model.type.noun)", isOn: $model.levelLooksRight)
        }
        Grid(alignment: .leadingFirstTextBaseline) {
            GridRow {
                Text("Name")
                TextField("Name", text: $model.name, prompt: Text("Name on the device")).labelsHidden()
            }
            GridRow {
                Text("Brand")
                TextField("Brand", text: $model.brand, prompt: Text("Maker of the device")).labelsHidden()
            }
        }
        if let error = model.saveError { warning(error) }
    }

    private func details(_ analysis: LearnAnalysis) -> some View {
        DisclosureGroup("What Periphy saw") {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(analysis.groups, id: \.group) { group, count in
                    Text("Messages starting with \(String(format: "%02x", group.header[0])): \(count)")
                }
                ForEach(Array(analysis.batteries.dropFirst(analysis.battery == nil ? 0 : 1).prefix(5).enumerated()), id: \.offset) {
                    Text("Also possible: \($0.element.explanation)")
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 4)
        }
    }
}

// MARK: - Lines

private func line(_ symbol: String, _ color: Color, _ text: String, _ detail: String?) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 2) {
            Text(text).fontWeight(.medium)
            if let detail { Text(detail).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private func found(_ text: String, detail: String? = nil) -> some View { line("checkmark.circle.fill", .green, text, detail) }
private func missing(_ text: String, detail: String) -> some View { line("minus.circle", .secondary, text, detail) }
private func warning(_ text: String) -> some View { line("exclamationmark.triangle.fill", .orange, text, nil) }

private func note(_ text: String) -> some View {
    Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

private func waiting(_ text: String) -> some View {
    HStack(spacing: 8) {
        ProgressView().controlSize(.small)
        Text(text)
    }
}

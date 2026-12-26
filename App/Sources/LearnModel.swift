import Combine
import Foundation
import PeriphyCore

/// Runs the "Learn this device" tutorial: which screen is shown, and what was recorded.
/// The messages stay in memory. Only a few of them are saved, as samples in the profile.
@MainActor
final class LearnModel: ObservableObject {
    let receiver: UnknownReceiver

    @Published private(set) var screen = LearnScreen.device
    @Published var type: DeviceType
    @Published var hasCable = true
    @Published var hasBluetooth = true

    // Cable
    @Published private(set) var cable: LearnedProfile.Cable?
    @Published private(set) var cableIsUnplugged = false
    private var cableKey: String?
    /// Devices that were there before the cable was plugged in, or that the user turned down.
    private var otherKeys: Set<String> = []

    // Level
    @Published private(set) var readings: [BluetoothReading] = []
    @Published var bluetoothID: String?
    /// The user has no level from Bluetooth, although the device has it.
    @Published private(set) var asksLevel = false
    @Published var levelText = ""
    @Published var levelIsUnknown = false
    private var oldReadings: Set<String> = []
    private var bluetoothReading: BluetoothReading?

    // Recording
    @Published private(set) var messageCount = 0
    @Published private(set) var stepCount = 0
    @Published private(set) var secondsLeft = 0
    @Published private(set) var cableIsOnThisMac = false
    @Published private(set) var isListening = false
    @Published private(set) var couldNotOpen = false
    private var messages: [LearnMessage] = []
    private var step = LearnStep.connect
    private var stepEnd = Date()
    private var recorder: LearnRecorder?

    // Result
    @Published private(set) var analysis: LearnAnalysis?
    @Published var name = ""
    @Published var brand = ""
    @Published var levelLooksRight = false
    @Published private(set) var saveError: String?
    @Published private(set) var savedFile: URL?
    @Published private(set) var savedProfile: Profile?
    /// What the menu shows for the device right after saving.
    @Published private(set) var savedLevel: String?

    /// Enough for a receiver that sends all the time.
    private static let maxMessages = 50_000

    private let app: AppModel
    private var timer: Timer?
    private var subscriptions: Set<AnyCancellable> = []

    init(receiver: UnknownReceiver, app: AppModel) {
        self.receiver = receiver
        self.app = app
        // The tutorial ends for game controllers, so that is for the user to say.
        type = receiver.suggestedType
        app.watcher.$interfaces.sink { [weak self] in self?.usbChanged($0) }.store(in: &subscriptions)
        app.$bluetoothReadings.sink { [weak self] in self?.bluetoothChanged($0) }.store(in: &subscriptions)
    }

    /// Must be called before the model is released.
    func stop() {
        subscriptions = []
        endRecording()
    }

    // MARK: Moving between screens

    var flow: [LearnScreen] {
        LearnScreen.flow(type: type, hasCable: hasCable, hasBluetooth: hasBluetooth, asksLevel: asksLevel)
    }

    private var index: Int { flow.firstIndex(of: screen) ?? 0 }
    /// From 1. The last screen only says that everything is done.
    var progress: (step: Int, total: Int) { (index + 1, max(flow.count - 1, 1)) }
    var canGoBack: Bool { index > 0 && screen != .saved }

    var canContinue: Bool {
        switch screen {
        case .device, .prompt: return true
        case .cable: return cable != nil && cableIsUnplugged
        case .bluetooth: return selectedReading != nil
        case .level: return levelIsUnknown || typedLevel != nil
        case .receiver: return isListening
        case .controller, .result, .saved: return false
        }
    }

    func next() {
        guard index + 1 < flow.count else { return }
        if screen == .bluetooth { bluetoothReading = selectedReading }
        show(flow[index + 1])
    }

    func back() {
        guard canGoBack else { return }
        show(flow[index - 1])
    }

    /// Records everything again.
    func tryAgain() { show(.receiver) }

    private func show(_ new: LearnScreen) {
        screen = new
        switch new {
        case .cable:
            endRecording()
            if cable == nil { otherKeys = Set(app.watcher.interfaces.map(\.deviceKey)) }
        case .bluetooth:
            endRecording()
            asksLevel = false
            oldReadings = Set(readings.map(\.peripheralID))
            preselectBluetooth()
        case .receiver:
            startRecording()
        case .prompt(let step):
            begin(step)
        case .result:
            endRecording()
            finish()
        case .device, .controller, .level, .saved:
            endRecording()
        }
    }

    // MARK: Cable

    private func usbChanged(_ interfaces: [USBInterface]) {
        let keys = Set(interfaces.map(\.deviceKey))
        switch screen {
        case .cable:
            if let cableKey {
                if !keys.contains(cableKey) { cableIsUnplugged = true }
            } else {
                // A device that leaves and comes back counts as new.
                otherKeys.formIntersection(keys)
                guard let new = interfaces.first(where: { !otherKeys.contains($0.deviceKey) && !receiver.owns($0) }) else { return }
                cableKey = new.deviceKey
                cable = .init(vendorID: new.interface.vendorID, productID: new.interface.productID, product: new.product)
                cableIsUnplugged = false
            }
        case .receiver, .prompt:
            cableIsOnThisMac = interfaces.contains { item in
                !receiver.owns(item) && (!otherKeys.contains(item.deviceKey)
                    || (item.interface.vendorID == cable?.vendorID && item.interface.productID == cable?.productID))
            }
            updateRecorder()
        default: break
        }
    }

    /// The user plugged in something else.
    func rejectCable() {
        if let cableKey { otherKeys.insert(cableKey) }
        cable = nil
        cableKey = nil
        cableIsUnplugged = false
    }

    // MARK: Level

    private func bluetoothChanged(_ new: [String: BluetoothReading]) {
        readings = new.values.sorted { ($0.name ?? "", $0.peripheralID) < ($1.name ?? "", $1.peripheralID) }
        if screen == .bluetooth { preselectBluetooth() }
    }

    /// Chooses the device that just connected, or the one named like the device on the cable.
    private func preselectBluetooth() {
        if selectedReading != nil { return }
        let new = readings.filter { !oldReadings.contains($0.peripheralID) }
        let named = readings.filter { reading in
            guard let name = reading.name?.lowercased(), !name.isEmpty else { return false }
            return cable?.product?.lowercased().contains(name) == true
        }
        bluetoothID = (named.count == 1 ? named : new.count == 1 ? new : []).first?.peripheralID
    }

    var selectedReading: BluetoothReading? { readings.first { $0.peripheralID == bluetoothID } }

    func enterLevelInstead() {
        asksLevel = true
        bluetoothID = nil
        bluetoothReading = nil
        show(.level)
    }

    var typedLevel: Int? {
        let digits = levelText.trimmingCharacters(in: CharacterSet(charactersIn: " %"))
        return Int(digits).flatMap { (0...100).contains($0) ? $0 : nil }
    }

    private var usesBluetoothLevel: Bool { hasBluetooth && !asksLevel }

    var reference: LearnReference? {
        if usesBluetoothLevel { return bluetoothReading.map { .init(level: $0.level, source: .bluetooth) } }
        return levelIsUnknown ? nil : typedLevel.map { .init(level: $0, source: .user) }
    }

    // MARK: Recording

    private func startRecording() {
        endRecording()
        messages = []
        messageCount = 0
        stepCount = 0
        step = .connect
        let interfaces = app.watcher.interfaces
        otherKeys = Set(interfaces.map(\.deviceKey))
        recorder = LearnRecorder(receiver: receiver) { [weak self] in self?.receive($0, $1) }
        usbChanged(interfaces)

        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func endRecording() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isListening = false
    }

    private func updateRecorder() {
        guard let recorder else { return }
        recorder.update(app.watcher.devices)
        isListening = recorder.isListening
        couldNotOpen = recorder.error != nil
    }

    private func receive(_ item: USBInterface, _ bytes: [UInt8]) {
        guard messages.count < Self.maxMessages else { return }
        messages.append(.init(step: step, interface: item.interface.primary, usesReportIDs: item.usesReportIDs, bytes: bytes,
                              date: Date()))
    }

    private static func seconds(for step: LearnStep) -> TimeInterval {
        switch step {
        case .connect: return 0
        case .move: return 10
        // The AJ179 dongle needed about 70 seconds to say that the mouse is asleep.
        case .turnOff: return 90
        case .turnOn, .plugIn, .unplug: return 20
        }
    }

    /// Going back to a prompt records it, and everything after it, again.
    private func begin(_ new: LearnStep) {
        if recorder == nil { startRecording() }
        messages.removeAll { $0.step >= new }
        step = new
        stepEnd = Date().addingTimeInterval(Self.seconds(for: new))
        tick()
    }

    func moreTime() {
        stepEnd = max(stepEnd, Date()).addingTimeInterval(15)
        tick()
    }

    /// The receiver can send hundreds of messages a second, so the counts are shown only this often.
    private func tick() {
        if messageCount != messages.count { messageCount = messages.count }
        let count = messages.lazy.filter { $0.step == self.step }.count
        let isNew = stepCount != count
        if isNew { stepCount = count }
        // While macOS would not open it, another try costs nothing.
        if !isListening { updateRecorder() }
        guard case .prompt = screen else { return }
        let left = max(0, Int(stepEnd.timeIntervalSinceNow.rounded(.up)))
        if secondsLeft != left { secondsLeft = left }
        if step == .turnOff {
            // Some receivers never say it, so the end of the time is fine as well.
            if left == 0 || (isNew && LearnAnalysis.hasSeenOff(messages)) { next() }
            return
        }
        // If nothing came, the user may still be looking for the charger. Moving often sends nothing.
        if left == 0, stepCount > 0 || step == .move { next() }
    }

    // MARK: Result

    private func finish() {
        let result = LearnAnalysis(messages: messages, reference: reference)
        analysis = result
        levelLooksRight = false
        saveError = nil
        if name.isEmpty { name = learnedCable?.product ?? learnedBluetoothName ?? "" }
        if brand.isEmpty, name.contains(" ") { brand = String(name.prefix { $0 != " " }) }
    }

    /// What was learned before the user said that the device has no such mode does not count.
    private var learnedCable: LearnedProfile.Cable? { hasCable ? cable : nil }
    private var learnedBluetoothName: String? { usesBluetoothLevel ? bluetoothReading?.name : nil }

    private var learned: LearnedProfile? {
        analysis.map {
            LearnedProfile(name: name, brand: brand, type: type, receiver: receiver, cable: learnedCable,
                           bluetoothName: learnedBluetoothName, analysis: $0)
        }
    }

    /// Without a level to compare with, the user has to confirm the result.
    var needsConfirmation: Bool { reference == nil }

    var canSave: Bool {
        let hasNames = [name, brand].allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return analysis?.battery != nil && hasNames && (!needsConfirmation || levelLooksRight)
    }

    /// The user's profiles that saving would replace.
    func rivals() -> [Profile] {
        guard let profile = try? learned?.make().profile else { return [] }
        return app.rivals(of: profile)
    }

    func save() {
        guard let learned else { return }
        do {
            let profile = try app.save(learned, recording: messages)
            savedLevel = app.status(of: profile.id)?.title
            savedProfile = profile
            savedFile = app.userProfiles.file(for: profile.id)
            show(.saved)
        } catch {
            saveError = "Could not save the profile: \(error.localizedDescription)"
        }
    }
}

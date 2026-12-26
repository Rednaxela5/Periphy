/// The screens of the "Learn this device" tutorial, in order.
public enum LearnScreen: Hashable, Sendable {
    case device
    /// Battery over a controller's receiver cannot be learned.
    case controller
    case cable
    case bluetooth
    case level
    case receiver
    case prompt(LearnStep)
    case result
    case saved

    /// Skips the screens for modes the device does not have.
    /// `asksLevel` is also true when Bluetooth turned out to give no level.
    public static func flow(type: DeviceType, hasCable: Bool, hasBluetooth: Bool, asksLevel: Bool) -> [LearnScreen] {
        if type == .controller { return [.device, .controller] }
        return [.device] + (hasCable ? [.cable] : []) + (hasBluetooth ? [.bluetooth] : [])
            + (asksLevel || !hasBluetooth ? [.level] : [])
            + [.receiver] + LearnStep.prompts.map(LearnScreen.prompt) + [.result, .saved]
    }
}

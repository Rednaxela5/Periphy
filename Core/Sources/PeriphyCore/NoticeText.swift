import Foundation

/// The words of a notification.
public struct NoticeText: Equatable, Sendable {
    public let title: String
    public let body: String

    public init(_ notice: DeviceNotice, now: Date) {
        switch notice.notice {
        case .lowBattery(let percent):
            title = "\(notice.name) battery low: \(percent)%"
            body = "Time to charge it."
        case .chargeReminder(let since):
            title = "\(notice.name) is probably fully charged"
            body = "It has been charging for \(StatusText.duration(from: since, to: now))."
        case .maybeFull:
            title = "\(notice.name) may be fully charged"
            body = "It sent a new charging status."
        }
    }
}

import AppKit
import PeriphyCore

/// Draws the menu bar icon: a circular battery ring with an SF Symbol in the middle.
/// The images are templates, so they follow light and dark mode like the system icons.
@MainActor
final class RingIcon {
    private static let size: CGFloat = 18
    private static let line: CGFloat = 2
    /// Wide symbols are smaller, so they stay clear of the ring.
    private static let symbolSizes: [String: CGFloat] = ["keyboard.fill": 6.5, "gamecontroller.fill": 6, "circle.fill": 4]

    private struct Key: Hashable {
        let icon: StatusText.Icon
        let type: DeviceType?
    }

    private var cache: [Key: NSImage] = [:]

    func image(for icon: StatusText.Icon, type: DeviceType?) -> NSImage {
        let key = Key(icon: icon, type: type)
        if let image = cache[key] { return image }
        let image: NSImage
        switch icon {
        case .level(let level): image = Self.draw(level: level, symbol: Self.symbol(for: type))
        case .charging(let level): image = Self.draw(level: level ?? 100, symbol: "bolt.fill")
        case .waiting: image = Self.draw(level: 0, symbol: Self.symbol(for: type))
        }
        cache[key] = image
        return image
    }

    private static func symbol(for type: DeviceType?) -> String {
        switch type {
        case .mouse?: return "computermouse.fill"
        case .keyboard?: return "keyboard.fill"
        case .headset?: return "headphones"
        case .controller?: return "gamecontroller.fill"
        case .other?, nil: return "circle.fill"
        }
    }

    private static func draw(level: Int, symbol name: String) -> NSImage {
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: symbolSizes[name] ?? 8, weight: .semibold))

        // The handler runs again for every screen scale, so the icon stays sharp.
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let center = NSPoint(x: rect.midX, y: rect.midY)
            let radius = size / 2 - line / 2 - 0.5
            let circle = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

            let track = NSBezierPath(ovalIn: circle)
            track.lineWidth = line
            NSColor.black.withAlphaComponent(0.3).setStroke()
            track.stroke()

            if level > 0 {
                let arc: NSBezierPath
                if level >= 100 {
                    arc = NSBezierPath(ovalIn: circle)
                } else {
                    arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: radius, startAngle: 90,
                                  endAngle: 90 - 360 * CGFloat(level) / 100, clockwise: true)
                }
                arc.lineWidth = line
                arc.lineCapStyle = .round
                NSColor.black.setStroke()
                arc.stroke()
            }

            if let symbol {
                symbol.draw(in: NSRect(x: center.x - symbol.size.width / 2, y: center.y - symbol.size.height / 2,
                                       width: symbol.size.width, height: symbol.size.height))
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

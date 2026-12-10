import AppKit
import SwiftUI

enum TelemetryBrand {
    static func path(in bounds: CGRect) -> CGPath {
        let mark = CGMutablePath()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(bounds.width, bounds.height) * 0.39
        mark.addArc(center: center, radius: radius, startAngle: .pi * 0.20,
                    endAngle: .pi * 0.80, clockwise: false)
        mark.move(to: CGPoint(x: center.x - radius * cos(.pi * 0.20),
                             y: center.y - radius * sin(.pi * 0.20)))
        mark.addArc(center: center, radius: radius, startAngle: .pi * 1.20,
                    endAngle: .pi * 1.80, clockwise: false)
        let pulse: [(CGFloat, CGFloat)] = [(0.10, 0.52), (0.31, 0.52), (0.43, 0.35),
                                          (0.55, 0.66), (0.69, 0.48), (0.90, 0.48)]
        mark.move(to: CGPoint(x: bounds.minX + pulse[0].0 * bounds.width,
                             y: bounds.minY + pulse[0].1 * bounds.height))
        mark.addLines(between: pulse.map {
            CGPoint(x: bounds.minX + $0.0 * bounds.width, y: bounds.minY + $0.1 * bounds.height)
        })
        return mark
    }

    @MainActor static func menuImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 17, height: 14), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.5)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(path(in: bounds))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "CoreTelemetry"
        return image
    }
}

struct TelemetryMark: View {
    var body: some View {
        GeometryReader { bounds in
            Path(TelemetryBrand.path(in: CGRect(origin: .zero, size: bounds.size)))
                .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 19, height: 16)
        .accessibilityHidden(true)
    }
}

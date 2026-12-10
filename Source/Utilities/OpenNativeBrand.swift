import AppKit
import SwiftUI

enum OpenNativeBrand {
    static func path(in bounds: CGRect) -> CGPath {
        let mark = CGMutablePath()
        let left = bounds.minX + bounds.width * 0.22
        let right = bounds.minX + bounds.width * 0.78
        let top = bounds.minY + bounds.height * 0.18
        let bottom = bounds.minY + bounds.height * 0.82
        mark.addLines(between: [
            CGPoint(x: left, y: bottom),
            CGPoint(x: left, y: top),
            CGPoint(x: right, y: bottom),
            CGPoint(x: right, y: top)
        ])
        return mark
    }

    @MainActor static func menuImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 17, height: 14), flipped: true) { bounds in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineWidth(1.8)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.addPath(path(in: bounds))
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "OpenNative Monitor"
        return image
    }
}

struct OpenNativeMark: View {
    var body: some View {
        GeometryReader { bounds in
            Path(OpenNativeBrand.path(in: CGRect(origin: .zero, size: bounds.size)))
                .stroke(style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 19, height: 16)
        .accessibilityHidden(true)
    }
}

import Foundation

enum WindowPlacement {
    static func fit(_ frame: CGRect, displays: [CGRect], fallback: CGRect?) -> CGRect {
        guard !displays.isEmpty || fallback != nil else { return frame }
        func overlap(_ screen: CGRect) -> Double {
            let common = frame.intersection(screen)
            return common.isNull ? 0 : common.width * common.height
        }
        let best = displays.max { overlap($0) < overlap($1) }
        guard let destination = best.flatMap({ overlap($0) > 0 ? $0 : nil }) ?? fallback ?? best else { return frame }
        let size = CGSize(width: min(frame.width, destination.width), height: min(frame.height, destination.height))
        let x = min(max(frame.minX, destination.minX), destination.maxX - size.width)
        let y = min(max(frame.minY, destination.minY), destination.maxY - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

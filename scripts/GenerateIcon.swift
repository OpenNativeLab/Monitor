import AppKit
import Foundation

@main
enum GenerateIcon {
    static func main() throws {
        guard CommandLine.arguments.count == 2 else { throw CocoaError(.fileNoSuchFile) }
        let sizes: [(String, Int)] = [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128),
                                      ("ic08", 256), ("ic09", 512), ("ic10", 1024)]
        var images = Data()
        for (type, size) in sizes {
            let png = try icon(size: size)
            images.append(contentsOf: type.utf8)
            images.append(length(png.count + 8))
            images.append(png)
        }
        var icon = Data("icns".utf8)
        icon.append(length(images.count + 8))
        icon.append(images)
        try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
    }

    private static func length(_ value: Int) -> Data {
        var bigEndian = UInt32(value).bigEndian
        return withUnsafeBytes(of: &bigEndian) { Data($0) }
    }

    private static func icon(size: Int) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
        context.translateBy(x: 0, y: 1024)
        context.scaleBy(x: 1, y: -1)
        let tile = CGRect(x: 76, y: 76, width: 872, height: 872)
        let outline = CGPath(roundedRect: tile, cornerWidth: 205, cornerHeight: 205, transform: nil)
        let top = CGColor(srgbRed: 0.11, green: 0.20, blue: 0.34, alpha: 1)
        let bottom = CGColor(srgbRed: 0.035, green: 0.065, blue: 0.13, alpha: 1)
        let gradient = CGGradient(colorsSpace: colorSpace, colors: [top, bottom] as CFArray,
                                  locations: [0, 1])!
        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.drawLinearGradient(gradient, start: CGPoint(x: 180, y: 76),
                                   end: CGPoint(x: 830, y: 948), options: [])
        context.restoreGState()
        context.addPath(outline)
        context.setLineWidth(13)
        context.setStrokeColor(CGColor(srgbRed: 0.28, green: 0.43, blue: 0.60, alpha: 0.45))
        context.strokePath()
        context.addPath(TelemetryBrand.path(in: CGRect(x: 180, y: 195, width: 664, height: 634)))
        context.setLineWidth(48)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(CGColor(srgbRed: 0.38, green: 0.95, blue: 0.81, alpha: 1))
        context.strokePath()
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
    }
}

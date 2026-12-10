import AppKit
import Foundation

@main
enum GenerateIcon {
    private struct Rendition: Encodable {
        let filename: String
        let idiom = "mac"
        let scale: String
        let size: String
    }

    private struct Catalog: Encodable {
        let images: [Rendition]
        let info = Info()

        struct Info: Encodable {
            let author = "xcode"
            let version = 1
        }
    }

    static func main() throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 2 || arguments.count == 3 else {
            FileHandle.standardError.write(Data("Usage: generate-icon path/to/AppIcon.appiconset [AppIcon-source.png]\n".utf8))
            throw CocoaError(.fileNoSuchFile)
        }
        let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let source: CGImage?
        if arguments.count == 3 {
            let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
            guard let image = NSBitmapImageRep(data: data)?.cgImage,
                  image.width == image.height, image.width >= 1024 else {
                throw CocoaError(.fileReadCorruptFile)
            }
            source = image
        } else {
            source = nil
        }
        var images: [Rendition] = []
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let filename = "icon-\(points)@\(scale)x.png"
                let image = try png(size: points * scale, source: source)
                try image.write(to: output.appendingPathComponent(filename), options: .atomic)
                images.append(Rendition(filename: filename, scale: "\(scale)x", size: "\(points)x\(points)"))
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = try encoder.encode(Catalog(images: images)) + Data([0x0a])
        try json.write(to: output.appendingPathComponent("Contents.json"), options: .atomic)
    }

    private static func png(size: Int, source: CGImage?) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        if let source {
            context.interpolationQuality = .high
            context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
        } else {
            context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
            context.translateBy(x: 0, y: 1024)
            context.scaleBy(x: 1, y: -1)
            drawPlaceholder(in: context, colorSpace: colorSpace)
        }
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
    }

    private static func drawPlaceholder(in context: CGContext, colorSpace: CGColorSpace) {
        let tile = CGRect(x: 88, y: 88, width: 848, height: 848)
        let outline = CGPath(roundedRect: tile, cornerWidth: 205, cornerHeight: 205, transform: nil)
        let top = CGColor(srgbRed: 0.47, green: 0.96, blue: 0.82, alpha: 1)
        let bottom = CGColor(srgbRed: 0.08, green: 0.66, blue: 0.61, alpha: 1)
        let gradient = CGGradient(colorsSpace: colorSpace, colors: [top, bottom] as CFArray,
                                  locations: [0, 1])!
        context.saveGState()
        context.addPath(outline)
        context.clip()
        context.drawLinearGradient(gradient, start: CGPoint(x: 260, y: 88),
                                   end: CGPoint(x: 800, y: 936), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
        context.addPath(OpenNativeBrand.path(in: CGRect(x: 258, y: 202, width: 508, height: 620)))
        context.setLineWidth(100)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setStrokeColor(CGColor(srgbRed: 0.035, green: 0.20, blue: 0.20, alpha: 1))
        context.strokePath()
    }
}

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
        guard arguments.count == 3 else {
            FileHandle.standardError.write(Data("Usage: generate-icon path/to/AppIcon.appiconset approved-transparent.png\n".utf8))
            throw CocoaError(.fileNoSuchFile)
        }
        let output = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
        guard let source = NSBitmapImageRep(data: data)?.cgImage,
              source.width == source.height, source.width >= 1024 else {
            throw CocoaError(.fileReadCorruptFile)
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

    private static func png(size: Int, source: CGImage) throws -> Data {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.interpolationQuality = .high
        context.draw(source, in: CGRect(x: 0, y: 0, width: size, height: size))
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
    }
}

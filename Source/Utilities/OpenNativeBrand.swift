import AppKit
import SwiftUI

enum OpenNativeBrand {
    @MainActor static let appIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    @MainActor static let menuImage: NSImage? = {
        guard let icon = NSImage(named: "MenuBrandTemplate")?.copy() as? NSImage else { return nil }
        icon.isTemplate = true
        icon.accessibilityDescription = "OpenNative Monitor"
        return icon
    }()
}

struct OpenNativeAppIcon: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let image = OpenNativeBrand.appIcon {
                Image(nsImage: image)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

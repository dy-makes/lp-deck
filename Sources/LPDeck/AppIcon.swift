import AppKit
import SwiftUI

/// The record artwork used for the app icon and the menu-bar item.
enum AppIcon {
    /// A small vinyl record for the menu bar, drawn as a template so it follows light and dark menus.
    static var menuBar: NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let c = NSPoint(x: rect.midX, y: rect.midY)
            func circle(_ r: CGFloat) -> NSBezierPath {
                NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
            NSColor.black.setFill()
            // Vinyl with the label cut out as a ring, then the label with its spindle hole.
            let disc = circle(8)
            disc.append(circle(3.9).reversed)
            disc.fill()
            let label = circle(3.1)
            label.append(circle(0.8).reversed)
            label.fill()
            // Grooves: thin clear rings across the vinyl.
            NSGraphicsContext.current?.compositingOperation = .clear
            for r in [5.3, 6.7] as [CGFloat] {
                let groove = circle(r)
                groove.lineWidth = 0.45
                groove.stroke()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    /// Big squircle icon for the app bundle.
    @MainActor
    static func writePNG(to path: String) {
        let view = ZStack {
            RoundedRectangle(cornerRadius: 185, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.2), Color(white: 0.06)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: 185, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 3))
                .frame(width: 824, height: 824)
                .shadow(color: .black.opacity(0.35), radius: 20, y: 12)
            DiscView(cover: nil, tint: Color(red: 0.86, green: 0.2, blue: 0.16))
                .overlay(DiscSheen())
                .frame(width: 700, height: 700)
                .shadow(color: .black.opacity(0.6), radius: 14, y: 8)
        }
        .frame(width: 1024, height: 1024)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let cg = renderer.cgImage,
              let data = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
        // Menu-bar icon at 8x, for checking its shape.
        let big = NSImage(size: NSSize(width: 144, height: 144), flipped: false) { rect in
            menuBar.draw(in: rect)
            return true
        }
        if let tiff = big.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path.replacingOccurrences(of: ".png", with: "-menu.png")))
        }
    }
}

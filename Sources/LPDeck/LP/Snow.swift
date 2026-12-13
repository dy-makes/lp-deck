import AppKit
import MusicCore
import SwiftUI

/// Playlists that bring their own weather.
enum PlaylistTheme {
    /// Playlist names, lower case.
    private static let snowy: Set = ["christmas"]

    static func snows(_ playlist: Playlist?) -> Bool {
        guard let name = playlist?.name else { return false }
        return snowy.contains(name.trimmingCharacters(in: .whitespaces).lowercased())
    }
}

/// Falling snow. Plain layer animations: CAEmitterLayer froze in this window.
struct SnowView: NSViewRepresentable {
    func makeNSView(context: Context) -> SnowLayerView { SnowLayerView() }
    func updateNSView(_ view: SnowLayerView, context: Context) {}

    final class SnowLayerView: NSView {
        private var snowed = CGSize.zero

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            if bounds.height > 0, snowed != bounds.size { fill() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Layers lose their animations when the view leaves a window.
            if window != nil, bounds.height > 0 { fill() }
        }

        /// Far flakes are small, slow and many; near ones large, soft and few.
        private func fill() {
            snowed = bounds.size
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            let area = bounds.width * bounds.height / (1512 * 982)
            add(Int(130 * area), size: 5, blur: 0.2, fall: 18, alpha: 0.6)
            add(Int(50 * area), size: 10, blur: 0.45, fall: 12, alpha: 0.75)
            add(Int(10 * area), size: 24, blur: 1, fall: 8, alpha: 0.4)
        }

        private func add(_ count: Int, size: CGFloat, blur: CGFloat, fall: Double, alpha: Float) {
            let image = flake(size * 2, blur)
            for _ in 0..<count {
                let flake = CALayer()
                let side = size * .random(in: 0.6...1.3)
                flake.contents = image
                flake.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                flake.opacity = alpha * .random(in: 0.6...1)
                let x = CGFloat.random(in: -60...bounds.width + 60)
                flake.position = CGPoint(x: x, y: bounds.height + 30)

                let down = CABasicAnimation(keyPath: "position.y")
                down.fromValue = bounds.height + 30
                down.toValue = -30
                down.duration = fall * .random(in: 0.8...1.25)
                down.repeatCount = .infinity
                // Starts part way down, as if it had been snowing for a while.
                down.timeOffset = .random(in: 0..<down.duration)
                flake.add(down, forKey: "down")

                let sway = CABasicAnimation(keyPath: "position.x")
                let reach = CGFloat.random(in: 10...40)
                sway.fromValue = x - reach
                sway.toValue = x + reach
                sway.duration = .random(in: 2.5...5)
                sway.autoreverses = true
                sway.repeatCount = .infinity
                sway.timeOffset = .random(in: 0..<sway.duration * 2)
                sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                flake.add(sway, forKey: "sway")
                layer?.addSublayer(flake)
            }
        }

        private func flake(_ pixels: CGFloat, _ blur: CGFloat) -> CGImage? {
            guard let c = CGContext(
                data: nil, width: Int(pixels), height: Int(pixels), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let gradient = CGGradient(
                colorsSpace: nil, colors: [CGColor(gray: 1, alpha: 1), CGColor(gray: 1, alpha: 0)] as CFArray, locations: [0, 1]
            ) else { return nil }
            let middle = CGPoint(x: pixels / 2, y: pixels / 2)
            c.drawRadialGradient(gradient, startCenter: middle, startRadius: pixels / 2 * (1 - blur) * 0.8, endCenter: middle, endRadius: pixels / 2, options: .drawsBeforeStartLocation)
            return c.makeImage()
        }
    }
}

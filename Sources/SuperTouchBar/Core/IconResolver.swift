import Cocoa
import Foundation

/// Bundle path → NSImage with in-memory cache. Replaces the disk-based
/// base64 cache from BTT_Customize (which existed only because BTT's HTTP
/// API needed base64 strings). NSWorkspace.icon(forFile:) is the simplest
/// path and handles all the icns lookup heuristics from sync_btt_buttons.py
/// internally.
final class IconResolver {
    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 64
    }

    func icon(forBundlePath path: String, size: CGFloat = 28) -> NSImage? {
        guard !path.isEmpty else { return nil }
        let key = NSString(string: "\(path)|\(Int(size))")
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: size, height: size)
        cache.setObject(img, forKey: key)
        return img
    }

    /// Side-by-side composite for tile (drag-merged split-view) spaces. Two
    /// app icons separated by a thin vertical divider. Fits naturally on the
    /// Touch Bar — NSButton sizes itself to the composite's intrinsic width.
    func composedIcon(forBundlePaths paths: [String], size: CGFloat = 22) -> NSImage? {
        let icons = paths.compactMap { icon(forBundlePath: $0, size: size) }
        guard !icons.isEmpty else { return nil }
        if icons.count == 1 { return icons[0] }

        let gap: CGFloat = 8
        let totalWidth = (size * CGFloat(icons.count)) + (gap * CGFloat(icons.count - 1))
        let canvas = NSImage(size: NSSize(width: totalWidth, height: size), flipped: false) { _ in
            for (i, ic) in icons.enumerated() {
                let x = (size + gap) * CGFloat(i)
                ic.draw(in: NSRect(x: x, y: 0, width: size, height: size))

                if i > 0 {
                    let sepX = x - gap / 2
                    NSColor(white: 1.0, alpha: 0.45).setStroke()
                    let path = NSBezierPath()
                    path.move(to: NSPoint(x: sepX, y: size * 0.15))
                    path.line(to: NSPoint(x: sepX, y: size * 0.85))
                    path.lineWidth = 1
                    path.stroke()
                }
            }
            return true
        }
        return canvas
    }
}

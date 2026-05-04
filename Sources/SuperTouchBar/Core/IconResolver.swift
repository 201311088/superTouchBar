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
}

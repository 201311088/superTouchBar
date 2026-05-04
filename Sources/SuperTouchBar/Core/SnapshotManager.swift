import Cocoa
import CoreGraphics

/// Captures a small snapshot of the current desktop while the user is on it,
/// keyed by Space `id64`. The most recent capture before the user leaves the
/// desktop becomes that desktop's "leaving snapshot" — what the Touch Bar
/// cell shows when viewed from elsewhere.
///
/// Why continuous capture rather than capture-on-leave: by the time
/// `activeSpaceDidChangeNotification` fires we're already on the new space,
/// so the leaving space is no longer captureable. Continuous (1.5s) polling
/// while on a desktop keeps the stored snapshot recent enough to function
/// as the leaving snapshot.
///
/// Permissions: requires Screen Recording. macOS prompts on first capture.
/// Without it, `CGWindowListCreateImage` returns wallpaper-only images
/// (useless), so we treat that case as no snapshot and fall back to numbers.
final class SnapshotManager {
    /// Capture cadence. Faster = fresher leaving snapshot, more CPU & a more
    /// continuously-on Screen Recording indicator. 1.5s is a reasonable
    /// trade-off for static desktop content.
    private let captureInterval: TimeInterval = 1.5

    /// Touch Bar render height for thumbnails. Width is derived per-screen
    /// aspect ratio so the snapshot isn't squished.
    private let thumbHeight: CGFloat = 22

    private var snapshots: [UInt64: NSImage] = [:]
    private var timer: Timer?
    private weak var provider: SpaceProvider?

    func start(provider: SpaceProvider) {
        self.provider = provider
        Log.info("Snapshot",
            "starting (capture every \(captureInterval)s while on a desktop)")
        let timer = Timer.scheduledTimer(
            withTimeInterval: captureInterval,
            repeats: true
        ) { [weak self] _ in
            self?.captureCurrentDesktop()
        }
        self.timer = timer
        captureCurrentDesktop()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func snapshot(for id64: UInt64) -> NSImage? {
        return snapshots[id64]
    }

    private func captureCurrentDesktop() {
        guard let provider = provider else { return }
        let active = provider.currentSpaces().first(where: { $0.isActive })
        guard let space = active, space.type == .desktop else { return }

        guard let cg = captureScreen() else {
            Log.debug("Snapshot",
                "capture returned nil for id64=\(space.id64) — Screen Recording permission?")
            return
        }
        let scaled = downscale(cg, toHeight: thumbHeight)
        let isFirst = (snapshots[space.id64] == nil)
        snapshots[space.id64] = scaled
        if isFirst {
            Log.debug("Snapshot",
                "first capture for desktop id64=\(space.id64) (\(Int(scaled.size.width))×\(Int(scaled.size.height)))")
        }
    }

    private func captureScreen() -> CGImage? {
        // Capture the main display directly. We previously used
        // `CGWindowListCreateImage(.null, …)` which computes a bounding box
        // around the captured windows — that bbox spans across multiple
        // displays or transient overlay windows (Notification Center,
        // alerts), producing snapshots with wrong aspect ratios (e.g. 71×22
        // instead of the expected 35×22 for a 16:10 display). Capturing
        // the display directly gives a stable, predictable frame.
        //
        // CGDisplayCreateImage is deprecated in macOS 15 in favor of
        // ScreenCaptureKit, but still functional and synchronous.
        return CGDisplayCreateImage(CGMainDisplayID())
    }

    private func downscale(_ cg: CGImage, toHeight target: CGFloat) -> NSImage {
        let aspect = CGFloat(cg.width) / CGFloat(cg.height)
        let targetWidth = (target * aspect).rounded()
        let size = NSSize(width: targetWidth, height: target)

        let canvas = NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.imageInterpolation = .high
            let src = NSImage(
                cgImage: cg,
                size: NSSize(width: cg.width, height: cg.height)
            )
            src.draw(in: rect)
            return true
        }
        return canvas
    }
}

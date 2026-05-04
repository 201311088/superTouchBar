import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var spaceProvider: SpaceProvider!
    private var spaceController: SpaceController!
    private var spaceObserver: SpaceObserver!
    private var snapshotManager: SnapshotManager!
    private var touchBarController: TouchBarController!
    private var lastFingerprint: String = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.info("App", "SuperTouchBar starting (dev mode)")

        spaceProvider = SpaceProvider()
        spaceController = SpaceController(provider: spaceProvider)
        snapshotManager = SnapshotManager()
        touchBarController = TouchBarController(
            provider: spaceProvider,
            spaceController: spaceController,
            snapshotManager: snapshotManager
        )
        spaceObserver = SpaceObserver { [weak self] reason in
            self?.handleSpaceChange(reason: reason)
        }

        touchBarController.install()
        snapshotManager.start(provider: spaceProvider)
        spaceObserver.start()

        // Initial render
        handleSpaceChange(reason: "startup")

        Log.info("App", "ready — Mission Control changes are streamed below")
    }

    func applicationWillTerminate(_ notification: Notification) {
        Log.info("App", "shutting down")
        spaceObserver?.stop()
        snapshotManager?.stop()
        touchBarController?.uninstall()
    }

    private func handleSpaceChange(reason: String) {
        let spaces = spaceProvider.currentSpaces()
        let fp = spaces.map(\.fingerprint).joined(separator: ";")
        let changed = (fp != lastFingerprint)
        lastFingerprint = fp

        if changed {
            let summary = spaces.map(\.summary).joined(separator: ", ")
            Log.info(
                "Spaces",
                "[\(reason)] \(spaces.count) spaces  \(summary)"
            )
            touchBarController.update(with: spaces)
        } else if reason != "safetyNet" {
            // Quiet on the periodic safety net no-ops; log other no-op events
            // to confirm the observer is alive.
            Log.debug("Spaces", "[\(reason)] no-op (\(spaces.count) spaces)")
        }
    }
}

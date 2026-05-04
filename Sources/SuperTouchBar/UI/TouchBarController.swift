import Cocoa

/// Phase 1 read-only Touch Bar.
///
/// Display strategy (Plan.md §4.1):
///   1. Register a Control Strip slot via `addSystemTrayItem:` (private)
///   2. Anchor a system-modal touch bar to that slot via
///      `presentSystemModalFunctionBar:systemTrayItemIdentifier:` (private)
///   3. Re-arm on `NSWorkspace.didActivateApplicationNotification` + 30s timer
///      to recover when other apps push our modal down.
///
/// All private APIs are accessed via NSSelectorFromString — no compile-time
/// linkage to private classes — so the executable still builds cleanly even if
/// a future macOS renames a selector.
final class TouchBarController: NSObject, NSTouchBarDelegate {
    private let provider: SpaceProvider
    private let spaceController: SpaceController
    private let snapshotManager: SnapshotManager
    private let iconResolver = IconResolver()
    private var spaces: [Space] = []
    private var systemTrayItem: NSCustomTouchBarItem?
    private var modalTouchBar: NSTouchBar?
    private var rearmTimer: Timer?
    private var didActivateObserver: NSObjectProtocol?
    /// Registry of live cell views keyed by space id64. NSTouchBar caches items
    /// per identifier and only calls makeItemForIdentifier once per identifier,
    /// so when active/label/icon changes for an existing space we have to
    /// reconfigure the cell in place — otherwise the highlight gets frozen on
    /// whichever space was active at first render.
    private var cellRegistry: [UInt64: SpaceCellView] = [:]

    private static let trayItemID = NSTouchBarItem.Identifier("com.supertouchbar.tray")
    private static let cellPrefix = "com.supertouchbar.space."

    init(
        provider: SpaceProvider,
        spaceController: SpaceController,
        snapshotManager: SnapshotManager
    ) {
        self.provider = provider
        self.spaceController = spaceController
        self.snapshotManager = snapshotManager
    }

    // MARK: - Lifecycle

    func install() {
        // Tray item — anchor for the system-modal touch bar.
        let tray = NSCustomTouchBarItem(identifier: Self.trayItemID)
        let trayButton = NSButton(
            title: "▦",
            target: self,
            action: #selector(handleTrayButtonClick)
        )
        trayButton.bezelColor = .controlAccentColor
        tray.view = trayButton
        systemTrayItem = tray

        Self.callAddSystemTrayItem(tray)

        // Modal touch bar
        let bar = NSTouchBar()
        bar.delegate = self
        bar.customizationIdentifier = NSTouchBar.CustomizationIdentifier("com.supertouchbar.bar")
        modalTouchBar = bar

        // Re-arm hooks
        let nc = NSWorkspace.shared.notificationCenter
        didActivateObserver = nc.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.presentModal(reason: "didActivateApplication")
        }
        rearmTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.presentModal(reason: "rearmTimer")
        }

        presentModal(reason: "install")
        Log.info("TouchBar", "installed (tray + modal + re-arm)")
    }

    func uninstall() {
        rearmTimer?.invalidate()
        rearmTimer = nil
        if let token = didActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(token)
            didActivateObserver = nil
        }
        Self.callDismissModal(modalTouchBar)
        if let tray = systemTrayItem {
            Self.callRemoveSystemTrayItem(tray)
        }
        Log.info("TouchBar", "uninstalled")
    }

    // MARK: - Update

    func update(with newSpaces: [Space]) {
        let oldFingerprints = spaces.map(\.fingerprint)
        let newFingerprints = newSpaces.map(\.fingerprint)
        spaces = newSpaces

        guard let bar = modalTouchBar else { return }

        let identifiers = newSpaces.map {
            NSTouchBarItem.Identifier("\(Self.cellPrefix)\($0.id64)")
        }
        let identifiersChanged = (bar.defaultItemIdentifiers != identifiers)

        if identifiersChanged {
            bar.defaultItemIdentifiers = identifiers
            // Drop registry entries for spaces that no longer exist so AppKit
            // can release them.
            let liveIDs = Set(newSpaces.map(\.id64))
            for key in cellRegistry.keys where !liveIDs.contains(key) {
                cellRegistry.removeValue(forKey: key)
            }
            presentModal(reason: "update-identifiers")
        }

        // In-place reconfigure for any state that changed without the
        // identifier set changing — most importantly active flip on Mission
        // Control switches, but also desktop index relabeling on reorders.
        for space in newSpaces {
            if let cell = cellRegistry[space.id64] {
                applyConfiguration(to: cell, space: space)
            }
        }

        if oldFingerprints != newFingerprints {
            Log.debug("TouchBar", "spaces changed: \(newSpaces.count) items")
        }
    }

    // MARK: - NSTouchBarDelegate

    func touchBar(
        _ touchBar: NSTouchBar,
        makeItemForIdentifier identifier: NSTouchBarItem.Identifier
    ) -> NSTouchBarItem? {
        let raw = identifier.rawValue
        guard raw.hasPrefix(Self.cellPrefix) else { return nil }
        let id64Str = String(raw.dropFirst(Self.cellPrefix.count))
        guard let id64 = UInt64(id64Str),
              let space = spaces.first(where: { $0.id64 == id64 }) else {
            return nil
        }

        let item = NSCustomTouchBarItem(identifier: identifier)
        // Frame is essentially advisory — SpaceCellView's intrinsicContentSize
        // override drives the actual size for Touch Bar layout.
        let cell = SpaceCellView(frame: .zero)
        applyConfiguration(to: cell, space: space)
        item.view = cell
        cellRegistry[space.id64] = cell
        return item
    }

    private func applyConfiguration(to cell: SpaceCellView, space: Space) {
        let label: String
        var icon: NSImage?

        switch space.type {
        case .fullscreen, .tile:
            // macOS reports drag-merged split-view as type=fullscreen too,
            // so we don't trust the type tag — we count apps. 1 = single
            // fullscreen, 2+ = tile rendering with composite icon.
            if space.apps.count >= 2 {
                label = ""
                icon = iconResolver.composedIcon(
                    forBundlePaths: space.apps.map(\.bundlePath))
            } else if let app = space.apps.first {
                label = app.name
                icon = iconResolver.icon(forBundlePath: app.bundlePath)
            } else {
                label = "\(space.index)"
            }
        case .desktop:
            // Use the captured snapshot of this desktop if available;
            // fall back to the index number on cold start (before any
            // capture has happened) or when Screen Recording is denied.
            if let snap = snapshotManager.snapshot(for: space.id64) {
                label = ""
                icon = snap
            } else {
                label = "\(space.index)"
            }
        case .unknown:
            label = "\(space.index)"
        }

        cell.configure(icon: icon, text: label, active: space.isActive) { [weak self, space] in
            Log.info(
                "TouchBar",
                "tap space id64=\(space.id64) idx=\(space.index) type=\(space.type.rawValue)"
            )
            self?.spaceController.jumpTo(space)
        }
    }

    // MARK: - Tray button

    @objc private func handleTrayButtonClick() {
        presentModal(reason: "trayClick")
    }

    // MARK: - Modal presentation (private API)

    private func presentModal(reason: String) {
        guard let bar = modalTouchBar else { return }
        Self.callPresentModal(bar, identifier: Self.trayItemID, reason: reason)
    }

    private static func callAddSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("addSystemTrayItem:")
        let cls: AnyClass = NSTouchBarItem.self
        if cls.responds(to: sel) {
            _ = (cls as AnyObject).perform(sel, with: item)
            Log.debug("TouchBar", "addSystemTrayItem: invoked")
        } else {
            Log.warn("TouchBar", "addSystemTrayItem: selector not found on NSTouchBarItem")
        }
    }

    private static func callRemoveSystemTrayItem(_ item: NSTouchBarItem) {
        let sel = NSSelectorFromString("removeSystemTrayItem:")
        let cls: AnyClass = NSTouchBarItem.self
        if cls.responds(to: sel) {
            _ = (cls as AnyObject).perform(sel, with: item)
        }
    }

    private static func callPresentModal(
        _ bar: NSTouchBar,
        identifier: NSTouchBarItem.Identifier,
        reason: String
    ) {
        // Try newest naming first, then older variants. macOS Sonoma+ uses
        // "FunctionBar"; older Catalina-era used "TouchBar".
        let candidates = [
            "presentSystemModalFunctionBar:systemTrayItemIdentifier:",
            "presentSystemModalTouchBar:systemTrayItemIdentifier:",
        ]
        let cls: AnyClass = NSTouchBar.self
        for selStr in candidates {
            let sel = NSSelectorFromString(selStr)
            if cls.responds(to: sel) {
                _ = (cls as AnyObject).perform(sel, with: bar, with: identifier.rawValue)
                Log.debug("TouchBar", "presentModal[\(reason)] via \(selStr)")
                return
            }
        }
        Log.warn("TouchBar", "presentModal[\(reason)] — no candidate selector responded")
    }

    private static func callDismissModal(_ bar: NSTouchBar?) {
        guard let bar = bar else { return }
        let candidates = [
            "dismissSystemModalFunctionBar:",
            "dismissSystemModalTouchBar:",
            "minimizeSystemModalFunctionBar:",
            "minimizeSystemModalTouchBar:",
        ]
        let cls: AnyClass = NSTouchBar.self
        for selStr in candidates {
            let sel = NSSelectorFromString(selStr)
            if cls.responds(to: sel) {
                _ = (cls as AnyObject).perform(sel, with: bar)
                Log.debug("TouchBar", "dismissModal via \(selStr)")
                return
            }
        }
    }
}

import Cocoa
import Foundation

/// 7 NSWorkspace events + safety net timer. Mirrors the proven event coverage
/// from BTT_Customize/scripts/space_observer.swift, callback-style.
///
/// NOTE (Plan §4.2): macOS has no public notification for space CRUD/reorder.
/// This observer catches most cases via NSWorkspace events; edge cases (manual
/// MC reorder/+/X) rely on the safety net. A future enhancement is to wire
/// CGSRegisterNotifyProc for low-latency CRUD events.
final class SpaceObserver {
    private let onChange: (String) -> Void
    private let safetyNetSeconds: TimeInterval
    private var safetyTimer: Timer?
    private var observers: [NSObjectProtocol] = []

    init(safetyNet: TimeInterval = 5.0, onChange: @escaping (String) -> Void) {
        self.safetyNetSeconds = safetyNet
        self.onChange = onChange
    }

    func start() {
        let nc = NSWorkspace.shared.notificationCenter
        let events: [(NSNotification.Name, String)] = [
            (NSWorkspace.activeSpaceDidChangeNotification,    "activeSpaceDidChange"),
            (NSWorkspace.didLaunchApplicationNotification,    "didLaunch"),
            (NSWorkspace.didTerminateApplicationNotification, "didTerminate"),
            (NSWorkspace.didActivateApplicationNotification,  "didActivate"),
            (NSWorkspace.didDeactivateApplicationNotification, "didDeactivate"),
            (NSWorkspace.didHideApplicationNotification,      "didHide"),
            (NSWorkspace.didUnhideApplicationNotification,    "didUnhide"),
        ]
        for (name, label) in events {
            let token = nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                var detail = ""
                if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication {
                    detail = "(\(app.localizedName ?? "?"))"
                }
                self?.onChange("\(label)\(detail)")
            }
            observers.append(token)
        }
        let timer = Timer.scheduledTimer(withTimeInterval: safetyNetSeconds, repeats: true) { [weak self] _ in
            self?.onChange("safetyNet")
        }
        safetyTimer = timer
        Log.info("SpaceObserver", "started (\(events.count) events + \(Int(safetyNetSeconds))s safety net)")
    }

    func stop() {
        let nc = NSWorkspace.shared.notificationCenter
        for token in observers { nc.removeObserver(token) }
        observers.removeAll()
        safetyTimer?.invalidate()
        safetyTimer = nil
        Log.info("SpaceObserver", "stopped")
    }
}

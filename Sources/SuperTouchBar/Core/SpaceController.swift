import ApplicationServices
import Cocoa
import Foundation

/// Phase 2: tap → jump.
///
/// Strategy by space type:
///
///   Fullscreen / Tile:
///     `NSRunningApplication.activate` on the host PID. Reliable.
///
///   Desktop:
///     Path A — AX raise of a target-space window (works for AX-compliant
///     apps; many cross-space apps don't expose windows here, so this often
///     finds nothing).
///     Path B — Ctrl+arrow swipe based on Mission Control index delta.
///     Uses the default-enabled "Move left/right a space" shortcut to walk
///     across the MC top strip until we land on the target. Works from any
///     starting space (including fullscreen) because macOS handles the
///     fullscreen-exit animation in its own swipe code path. Slower for
///     non-adjacent spaces (~550 ms per step) but rock-solid.
final class SpaceController {
    private let cid: CGSConnectionID
    private let provider: SpaceProvider

    private static let systemAppBlocklist: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.SystemUIServer",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.WindowManager",
        "com.apple.wallpaper.WallpaperAgent",
    ]

    /// kVK_LeftArrow = 123, kVK_RightArrow = 124.
    private static let keyLeft: CGKeyCode = 123
    private static let keyRight: CGKeyCode = 124

    /// Inter-keystroke delay for swipe sequences. macOS animates each
    /// Ctrl+arrow transition over ~400–500 ms; queueing posts faster than
    /// that causes drops. 550 ms is a safe ceiling.
    private static let swipeStepInterval: TimeInterval = 0.55

    /// Whether BTT's webserver is reachable. Probed at init and re-probed
    /// periodically so we can fail open if the user toggles BTT off.
    private var bttAvailable: Bool = false

    init(provider: SpaceProvider) {
        self.cid = CGSMainConnectionID()
        self.provider = provider
        Log.info("Jump", "Accessibility trusted at startup: \(AXIsProcessTrusted())")
        Self.logShortcutDetectionDiagnostic()
        probeBTTAvailability()
        // Re-probe every 30s so user can toggle BTT without restarting us.
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.probeBTTAvailability()
        }
    }

    /// Dump which "Switch to Desktop N" shortcuts the system reports as
    /// enabled. If you enabled them in System Settings but this list still
    /// shows them disabled, the hotkey ID guess (117+N) may be wrong on this
    /// macOS — share this output and we'll correct.
    private static func logShortcutDetectionDiagnostic() {
        var enabled: [Int] = []
        for n in 1...16 where isSwitchToDesktopShortcutEnabled(n) {
            enabled.append(n)
        }
        if enabled.isEmpty {
            Log.info("Jump",
                "'Switch to Desktop N' shortcuts: none detected. " +
                "All desktop jumps will use multi-step Ctrl+arrow swipe (slower). " +
                "Enable individual desktop shortcuts in System Settings → " +
                "Keyboard → Keyboard Shortcuts → Mission Control for instant jumps.")
        } else {
            Log.info("Jump",
                "'Switch to Desktop N' shortcuts enabled for: \(enabled). " +
                "Other desktops fall back to multi-step swipe.")
        }
    }

    func jumpTo(_ space: Space) {
        Log.debug("Jump",
            "request id64=\(space.id64) idx=\(space.index) type=\(space.type.rawValue)")

        switch space.type {
        case .desktop:
            jumpToDesktop(space)
        case .fullscreen, .tile:
            jumpToFullscreen(space)
        case .unknown:
            jumpViaCGS(space, reason: "unknown-type")
        }
    }

    // MARK: - Fullscreen / tile

    private func jumpToFullscreen(_ space: Space) {
        // For tile (split-view), activating either side switches to the tile
        // space — macOS treats both apps as belonging to the same space.
        if let app = space.apps.first, activateApp(pid: app.pid, name: app.name) {
            Log.info("Jump", "id64=\(space.id64) -> activate(\(app.name))")
            return
        }
        Log.warn("Jump", "fullscreen activate failed; falling back to CGS")
        jumpViaCGS(space, reason: "fullscreen-fallback")
    }

    // MARK: - Desktop

    private func jumpToDesktop(_ space: Space) {
        // Primary: BTT's "Switch to Desktop N" predefined action.
        //
        // CRITICAL: BTT's action 206+N maps to the **Nth desktop by ordinal**,
        // ignoring fullscreen spaces interleaved in the MC strip. So if a
        // user's MC strip is [desk, fs, fs, fs, fs, desk] (idx=1,2,3,4,5,6),
        // the second desktop's ordinal is 2, not its MC index 6.
        // BTT 207 = first desktop, BTT 208 = second desktop, etc.
        if bttAvailable {
            let snapshot = provider.currentSpaces()
            let desktops = snapshot.filter { $0.type == .desktop }
            if let zeroBased = desktops.firstIndex(where: { $0.id64 == space.id64 }) {
                let ordinal = zeroBased + 1
                if (1...16).contains(ordinal) {
                    Self.triggerBTTSwitchToDesktop(ordinal)
                    Log.info("Jump",
                        "id64=\(space.id64) idx=\(space.index) -> BTT Switch-to-Desktop ordinal=\(ordinal)")
                    return
                }
            }
            Log.warn("Jump",
                "id64=\(space.id64): could not compute desktop ordinal; falling back")
        }

        // Fallbacks (when BTT is unreachable). Need Accessibility.
        guard AXIsProcessTrusted() else {
            promptAccessibilityOnce()
            Log.warn("Jump",
                "Accessibility not granted — desktop jump requires it. " +
                "Grant in System Settings → Privacy & Security → Accessibility.")
            return bestEffortDesktopFallback(space)
        }

        // Path B: AX raise of a target-space window. Instant, no reorder,
        // but app-dependent (KakaoTalk-like apps don't expose AX windows).
        if attemptActivateAndAXRaise(space.id64) {
            Log.info("Jump", "id64=\(space.id64) -> activate + AXRaise success")
            return
        }

        // Path C: macOS "Switch to Desktop N" system shortcut, if user enabled.
        if Self.isSwitchToDesktopShortcutEnabled(space.index) {
            Self.runAppleScriptCtrlDigit(space.index)
            Log.info("Jump",
                "id64=\(space.id64) -> Ctrl+\(space.index) (system shortcut)")
            return
        }

        // Path D: Multi-step Ctrl+arrow swipe. Always works, slower.
        if swipeToIndex(space.index) {
            Log.info("Jump",
                "id64=\(space.id64) -> multi-step swipe (slow; install BTT or enable " +
                "'Switch to Desktop N' system shortcut for instant)")
            return
        }

        bestEffortDesktopFallback(space)
    }

    // MARK: - Primary path (desktops only): BTT inline trigger_action

    /// BTT predefined action codes for "Switch to Desktop N", indexed by
    /// **desktop ordinal** (1 = first desktop in MC, 2 = second desktop in
    /// MC, …) — NOT MC strip position. Empirically verified for ordinals
    /// 1 and 2 from this user's setup. Codes per the predecessor's
    /// BTT_Customize comment: `206+N` for 1..9, `216+N` for 10..19.
    ///
    /// If specific ordinals turn out wrong, manually create a BTT trigger
    /// for "Switch to Desktop N" in BTT GUI, then
    /// `curl 'http://127.0.0.1:49563/get_triggers/?json=1'` to read its
    /// `BTTPredefinedActionType`, and update this table.
    private static let bttSwitchDesktopActionCodes: [Int: Int] = [
         1: 207,  2: 208,  3: 209,  4: 210,  5: 211,
         6: 212,  7: 213,  8: 214,  9: 215,
        10: 226, 11: 227, 12: 228, 13: 229, 14: 230,
        15: 231, 16: 232,
    ]

    private static let bttBaseURL = "http://127.0.0.1:49563"

    private func probeBTTAvailability() {
        var components = URLComponents(string: Self.bttBaseURL + "/get_triggers/")!
        components.queryItems = [URLQueryItem(name: "json", value: "1")]
        guard let url = components.url else { return }

        var req = URLRequest(url: url)
        req.timeoutInterval = 1.0

        URLSession.shared.dataTask(with: req) { [weak self] _, response, error in
            let ok: Bool = (error == nil) &&
                ((response as? HTTPURLResponse)?.statusCode == 200)
            DispatchQueue.main.async {
                let was = self?.bttAvailable ?? false
                self?.bttAvailable = ok
                if ok != was {
                    Log.info("Jump",
                        "BTT webserver: \(ok ? "AVAILABLE — using as primary jump path for ALL space types" : "not reachable")")
                }
            }
        }.resume()
    }

    private static func triggerBTTSwitchToDesktop(_ ordinal: Int) {
        guard let actionCode = bttSwitchDesktopActionCodes[ordinal] else {
            Log.warn("Jump", "BTT no action code mapped for desktop ordinal \(ordinal)")
            return
        }
        let json = "{\"BTTPredefinedActionType\":\(actionCode)}"
        // BTT's URL decoder treats `+` as a literal `+`, so we encode strictly
        // (alphanumerics-only safe set) — same lesson the BTT_Customize
        // sync_btt_buttons.py learned the hard way.
        guard let encoded = json.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics),
              let url = URL(string: "\(bttBaseURL)/trigger_action/?json=\(encoded)") else {
            Log.warn("Jump", "BTT URL build failed")
            return
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.0
        URLSession.shared.dataTask(with: req) { data, response, error in
            if let error = error {
                Log.warn("Jump",
                    "BTT trigger_action(ordinal=\(ordinal), code=\(actionCode)) error: \(error.localizedDescription)")
                return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            let body = data.flatMap { String(data: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            Log.debug("Jump",
                "BTT trigger_action(ordinal=\(ordinal), code=\(actionCode)) HTTP \(status) body=\(body.prefix(120))")
        }.resume()
    }

    // MARK: - Path B: direct Ctrl+digit

    /// macOS virtual keycodes for ANSI digits 1-9 (non-sequential by design).
    private static let digitKeyCodes: [Int: Int] = [
        1: 18, 2: 19, 3: 20, 4: 21, 5: 23,
        6: 22, 7: 26, 8: 28, 9: 25,
    ]

    /// Read `com.apple.symbolichotkeys` plist directly (avoids cfprefsd cache
    /// staleness) and check if "Switch to Desktop N" is enabled. The hotkey
    /// IDs follow the pattern `117 + N` (118 = desktop 1, … 126 = desktop 9).
    private static func isSwitchToDesktopShortcutEnabled(_ index: Int) -> Bool {
        guard (1...16).contains(index) else { return false }
        let hotkeyID = 117 + index

        let plistPath = NSHomeDirectory() +
            "/Library/Preferences/com.apple.symbolichotkeys.plist"
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dict = plist as? [String: Any],
              let hotkeys = dict["AppleSymbolicHotKeys"] as? [String: Any],
              let entry = hotkeys["\(hotkeyID)"] as? [String: Any] else {
            return false
        }
        if let b = entry["enabled"] as? Bool { return b }
        if let i = entry["enabled"] as? Int  { return i != 0 }
        return false
    }

    private static func runAppleScriptCtrlDigit(_ index: Int) {
        guard let keyCode = Self.digitKeyCodes[index] else { return }
        let source = """
        tell application "System Events"
            key code \(keyCode) using control down
        end tell
        """
        DispatchQueue.global(qos: .userInteractive).async {
            guard let script = NSAppleScript(source: source) else {
                Log.warn("Jump", "AppleScript Ctrl+digit compile failed")
                return
            }
            var err: NSDictionary?
            _ = script.executeAndReturnError(&err)
            if let err = err {
                Log.warn("Jump", "AppleScript Ctrl+\(index) error: \(err)")
            }
        }
    }

    private func bestEffortDesktopFallback(_ space: Space) {
        if let owner = realAppOwnerOnSpace(space.id64) {
            _ = activateApp(pid: owner.pid, name: owner.name)
        }
        jumpViaCGS(space, reason: "desktop-fallback")
    }

    // MARK: - Path A: activate + AX raise

    private func attemptActivateAndAXRaise(_ spaceID: UInt64) -> Bool {
        // Find a real-app candidate that has an AX window on target space.
        guard let target = findAXWindowOnSpace(spaceID) else {
            Log.debug("Jump", "no AX window found on space \(spaceID)")
            return false
        }
        Log.debug("Jump",
            "AX target found: \(target.name) pid=\(target.pid) wid=\(target.windowID)")

        // Step 1: activate the app — gives keyboard focus, hint to macOS that
        // we want this app forward.
        _ = activateApp(pid: target.pid, name: target.name)

        // Step 2: AXRaise the specific window — this is the trigger that
        // forces macOS to exit fullscreen and transition to the window's
        // space. AltTab's cross-space focus relies on this combination.
        let raiseErr = AXUIElementPerformAction(target.window, kAXRaiseAction as CFString)
        if raiseErr != .success {
            Log.debug("Jump", "AXRaise err=\(raiseErr.rawValue)")
            return false
        }
        return true
    }

    private struct AXTarget {
        let pid: Int32
        let name: String
        let window: AXUIElement
        let windowID: CGWindowID
    }

    /// Iterate all real-app processes, ask AX for each one's windows, and
    /// return the first AXUIElement whose CGWindowID lives on the target
    /// space. By using AX as the source of truth (rather than CGWindowList →
    /// AX matching), we sidestep the case where CGWindowList reports a
    /// subwindow/helper that has no AX peer (KakaoTalk, Electron apps, …).
    private func findAXWindowOnSpace(_ spaceID: UInt64) -> AXTarget? {
        for runningApp in NSWorkspace.shared.runningApplications {
            guard runningApp.activationPolicy == .regular else { continue }
            if let bundleID = runningApp.bundleIdentifier,
               Self.systemAppBlocklist.contains(bundleID) {
                continue
            }
            let pid = runningApp.processIdentifier
            let axApp = AXUIElementCreateApplication(pid)
            var raw: CFTypeRef?
            let qErr = AXUIElementCopyAttributeValue(
                axApp, kAXWindowsAttribute as CFString, &raw
            )
            guard qErr == .success, let windows = raw as? [AXUIElement] else {
                continue
            }
            for axWindow in windows {
                var wid: CGWindowID = 0
                let gErr = _AXUIElementGetWindow(axWindow, &wid)
                guard gErr == .success, wid != 0 else { continue }

                let wids: CFArray = [wid] as CFArray
                let rawSpaces = CGSCopySpacesForWindows(cid, 0x7, wids) as? [Any] ?? []
                let spaceIDs = rawSpaces.compactMap { ($0 as? NSNumber)?.uint64Value }
                guard spaceIDs.contains(spaceID) else { continue }

                return AXTarget(
                    pid: pid,
                    name: runningApp.localizedName ?? "?",
                    window: axWindow,
                    windowID: wid
                )
            }
        }
        return nil
    }

    // MARK: - Path B: Ctrl+arrow swipe

    /// Walks left/right across MC indexes via Ctrl+arrow keystrokes until we
    /// land on `targetIndex`. Returns true if dispatched.
    ///
    /// Uses NSAppleScript → System Events to inject the keystrokes rather
    /// than direct CGEvent.post: macOS Sonoma+ silently filters synthetic
    /// CGEvents from unsigned/dev-build binaries even with Accessibility
    /// granted, which makes the direct path silently no-op. AppleScript
    /// proxies through System Events.app, which is signed/trusted, and is
    /// the standard workaround (Hammerspoon and friends do the same).
    /// First use will prompt for Automation permission on System Events.
    private func swipeToIndex(_ targetIndex: Int) -> Bool {
        let snapshot = provider.currentSpaces()
        guard let current = snapshot.first(where: { $0.isActive }) else {
            Log.debug("Jump", "swipe: no active space found in snapshot")
            return false
        }
        let delta = targetIndex - current.index
        if delta == 0 { return false }

        let leftward = delta < 0
        let count = abs(delta)
        Log.debug("Jump",
            "swipe idx=\(current.index)→\(targetIndex) (\(count) × Ctrl+\(leftward ? "Left" : "Right"))")

        Self.runAppleScriptSwipe(steps: count, leftward: leftward)
        return true
    }

    private static func runAppleScriptSwipe(steps: Int, leftward: Bool) {
        let keyCode = leftward ? Self.keyLeft : Self.keyRight
        var lines: [String] = ["tell application \"System Events\""]
        for i in 0..<steps {
            if i > 0 {
                // AppleScript `delay` is seconds; 0.4s gives macOS time to
                // animate one space transition before the next keystroke.
                lines.append("    delay 0.4")
            }
            lines.append("    key code \(keyCode) using control down")
        }
        lines.append("end tell")
        let source = lines.joined(separator: "\n")

        // Async — the script's own delays would block the click handler.
        DispatchQueue.global(qos: .userInteractive).async {
            guard let script = NSAppleScript(source: source) else {
                Log.warn("Jump", "AppleScript source compile failed")
                return
            }
            var err: NSDictionary?
            _ = script.executeAndReturnError(&err)
            if let err = err {
                Log.warn("Jump",
                    "AppleScript error: \(err) — first time may need Automation " +
                    "permission for System Events. Grant when prompted.")
            } else {
                Log.debug("Jump", "AppleScript completed \(steps) swipe(s)")
            }
        }
    }

    private static func postKeystroke(keyCode: CGKeyCode, modifiers: CGEventFlags) {
        guard let src = CGEventSource(stateID: .hidSystemState) else {
            Log.warn("Jump", "keystroke: CGEventSource creation failed")
            return
        }
        guard let down = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: src, virtualKey: keyCode, keyDown: false) else {
            Log.warn("Jump", "keystroke: CGEvent creation failed")
            return
        }
        down.flags = modifiers
        up.flags = modifiers
        // Insert a brief gap between down and up — too-tight pairs are
        // sometimes coalesced or dropped by macOS event tap filtering.
        down.post(tap: .cghidEventTap)
        Thread.sleep(forTimeInterval: 0.015)
        up.post(tap: .cghidEventTap)
        Log.debug("Jump",
            "keystroke posted: key=\(keyCode) flags=0x\(String(modifiers.rawValue, radix: 16))")
    }

    // MARK: - CGS direct (last-resort fallback)

    private func jumpViaCGS(_ space: Space, reason: String) {
        let displayRef = CGSCopyManagedDisplayForSpace(cid, space.id64)
            ?? (space.displayUUID.isEmpty ? nil : space.displayUUID as CFString)
        guard let display = displayRef else {
            Log.error("Jump", "id64=\(space.id64) [\(reason)] no display UUID resolvable")
            return
        }
        let err = CGSManagedDisplaySetCurrentSpace(cid, display, space.id64)
        Log.info("Jump",
            "id64=\(space.id64) [\(reason)] CGSManagedDisplaySetCurrentSpace err=\(err)")
    }

    // MARK: - App activation

    private func activateApp(pid: Int32, name: String) -> Bool {
        guard let running = NSRunningApplication(processIdentifier: pid) else {
            Log.debug("Jump", "no NSRunningApplication for pid=\(pid)")
            return false
        }
        return running.activate(options: [.activateAllWindows])
    }

    private func promptAccessibilityOnce() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let opts = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: - Window owner search (used in fallback path)

    private struct WindowOwner {
        let pid: Int32
        let name: String
    }

    private func realAppOwnerOnSpace(_ spaceID: UInt64) -> WindowOwner? {
        let opts: CGWindowListOption = [.excludeDesktopElements]
        guard let windowList = CGWindowListCopyWindowInfo(opts, kCGNullWindowID)
                as? [[String: Any]] else {
            return nil
        }
        for window in windowList {
            guard let windowNum = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value else {
                continue
            }
            let wids: CFArray = [windowNum] as CFArray
            let raw = CGSCopySpacesForWindows(cid, 0x7, wids) as? [Any] ?? []
            let spaceIDs = raw.compactMap { ($0 as? NSNumber)?.uint64Value }
            guard spaceIDs.count == 1, spaceIDs.first == spaceID else { continue }

            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let running = NSRunningApplication(processIdentifier: pid),
                  running.activationPolicy == .regular else {
                continue
            }
            if let bundleID = running.bundleIdentifier,
               Self.systemAppBlocklist.contains(bundleID) {
                continue
            }
            let name = running.localizedName
                ?? (window[kCGWindowOwnerName as String] as? String)
                ?? ""
            return WindowOwner(pid: pid, name: name)
        }
        return nil
    }
}

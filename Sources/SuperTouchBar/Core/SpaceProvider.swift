import Cocoa
import Foundation

/// Live SoT for Mission Control space list. Direct port of the proven
/// `cgs_spaces.swift` from the BTT_Customize directory.
final class SpaceProvider {
    private let cid: CGSConnectionID

    init() {
        self.cid = CGSMainConnectionID()
        Log.debug("SpaceProvider", "CGS connection id = \(self.cid)")
    }

    func currentSpaces() -> [Space] {
        let displaysAny = CGSCopyManagedDisplaySpaces(cid) as Any
        guard let displays = displaysAny as? [[String: Any]] else {
            Log.warn("SpaceProvider", "CGSCopyManagedDisplaySpaces returned non-array")
            return []
        }

        // MVP: pick first display with non-empty Spaces.
        guard let main = displays.first(where: {
            ($0["Spaces"] as? [[String: Any]])?.isEmpty == false
        }), let spaces = main["Spaces"] as? [[String: Any]] else {
            return []
        }
        let displayUUID = (main["Display Identifier"] as? String) ?? ""

        let activeID = CGSGetActiveSpace(cid)
        let runningByPID = Dictionary(
            uniqueKeysWithValues: NSWorkspace.shared.runningApplications.map {
                (Int($0.processIdentifier), $0)
            }
        )

        var result: [Space] = []
        result.reserveCapacity(spaces.count)
        for (i, sp) in spaces.enumerated() {
            let id64 = Self.unwrapID64(sp["id64"])
            let type = SpaceType(raw: (sp["type"] as? Int) ?? -1)
            let apps = resolveApps(sid: id64, type: type, runningByPID: runningByPID)
            result.append(Space(
                id64: id64,
                index: i + 1,
                type: type,
                apps: apps,
                isActive: id64 == activeID,
                displayUUID: displayUUID
            ))
        }
        return result
    }

    private static func unwrapID64(_ raw: Any?) -> UInt64 {
        if let v = raw as? UInt64 { return v }
        if let v = raw as? Int64  { return UInt64(bitPattern: v) }
        if let v = raw as? Int    { return UInt64(bitPattern: Int64(v)) }
        return 0
    }

    private func resolveApps(
        sid: UInt64,
        type: SpaceType,
        runningByPID: [Int: NSRunningApplication]
    ) -> [AppRef] {
        guard type == .fullscreen || type == .tile else { return [] }
        let owners = CGSSpaceCopyOwners(cid, sid) as? [Int] ?? []

        var refs: [AppRef] = []
        var seen = Set<Int32>()

        // Pass 1: regular GUI apps in owner order (the actual hosts, not helpers).
        for pid in owners {
            guard let app = runningByPID[pid], app.activationPolicy == .regular else { continue }
            let pidVal = app.processIdentifier
            if seen.insert(pidVal).inserted {
                refs.append(makeRef(app))
            }
        }
        // Pass 2: any owner if no regular GUI app matched (rare).
        if refs.isEmpty {
            for pid in owners {
                guard let app = runningByPID[pid] else { continue }
                let pidVal = app.processIdentifier
                if seen.insert(pidVal).inserted {
                    refs.append(makeRef(app))
                }
            }
        }
        return refs
    }

    private func makeRef(_ app: NSRunningApplication) -> AppRef {
        AppRef(
            pid: app.processIdentifier,
            name: app.localizedName ?? "",
            bundlePath: app.bundleURL?.path ?? ""
        )
    }
}

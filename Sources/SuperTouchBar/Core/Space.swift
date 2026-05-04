import Foundation

enum SpaceType: String {
    case desktop, fullscreen, tile, unknown

    init(raw: Int) {
        switch raw {
        case 0: self = .desktop
        case 4: self = .fullscreen
        case 5: self = .tile
        default: self = .unknown
        }
    }
}

struct AppRef: Equatable {
    let pid: Int32
    let name: String
    let bundlePath: String
}

struct Space: Equatable {
    let id64: UInt64
    let index: Int          // 1-based, MC top strip order
    let type: SpaceType
    /// All regular GUI app owners on this space, in CGS owner order.
    /// - Empty for desktop spaces
    /// - 1 entry for normal fullscreen
    /// - 2 entries for split-view tile (drag-merged fullscreens)
    let apps: [AppRef]
    let isActive: Bool
    /// CGS display UUID this Space belongs to.
    let displayUUID: String

    /// Convenience for callers that only care about the host (fullscreen).
    var primaryApp: AppRef? { apps.first }

    var summary: String {
        let marker = isActive ? "*" : " "
        switch type {
        case .desktop:
            return "\(marker)\(index):desk"
        case .fullscreen, .tile:
            // macOS reports drag-merged split-view as type=fullscreen with
            // multiple owners, so always show all app names joined.
            let names = apps.map(\.name).joined(separator: "+")
            return "\(marker)\(index):\(names.isEmpty ? "?" : names)"
        case .unknown:
            return "\(marker)\(index):?"
        }
    }

    /// Stable identity-affecting fingerprint. Two Spaces with the same fingerprint
    /// can share a Touch Bar item without re-render.
    var fingerprint: String {
        let appsPart = apps.isEmpty
            ? "_"
            : apps.map { "\($0.pid):\($0.name)" }.joined(separator: ",")
        return [
            String(id64), String(index), type.rawValue,
            appsPart,
            isActive ? "1" : "0",
        ].joined(separator: "|")
    }
}

extension SpaceType: Equatable {}

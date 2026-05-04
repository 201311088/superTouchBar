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
    let app: AppRef?
    let isActive: Bool
    /// CGS display UUID this Space belongs to. Required to call
    /// `CGSManagedDisplaySetCurrentSpace(_:_:_:)` for jumping.
    let displayUUID: String

    var summary: String {
        let marker = isActive ? "*" : " "
        switch type {
        case .desktop:
            return "\(marker)\(index):desk"
        case .fullscreen, .tile:
            return "\(marker)\(index):\(app?.name ?? "?")"
        case .unknown:
            return "\(marker)\(index):?"
        }
    }

    /// Stable identity-affecting fingerprint. Two Spaces with the same fingerprint
    /// can share a Touch Bar item without re-render.
    var fingerprint: String {
        [
            String(id64), String(index), type.rawValue,
            app?.pid.description ?? "_",
            app?.name ?? "_",
            app?.bundlePath ?? "_",
            isActive ? "1" : "0",
        ].joined(separator: "|")
    }
}

extension SpaceType: Equatable {}

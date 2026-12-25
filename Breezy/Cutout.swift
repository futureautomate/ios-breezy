import SwiftUI

/// Where the camera cutout is. Island/notch sizes are approximate; the Tune sheet lets us fit them on a real phone.
struct Cutout {
    enum Kind: String, CaseIterable, Identifiable {
        case auto, island, notch, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: "Auto"
            case .island: "Island"
            case .notch: "Notch"
            case .none: "None"
            }
        }
    }

    let kind: Kind          // never .auto once resolved
    let rect: CGRect        // in screen points

    static func resolve(override: Kind, screen: CGSize, safeTop: CGFloat,
                        islandW: Double, islandH: Double, islandY: Double) -> Cutout {
        var kind = override
        if kind == .auto {
            kind = safeTop >= 51 ? .island : (safeTop >= 40 ? .notch : .none)
        }
        switch kind {
        case .island:
            return Cutout(kind: .island,
                          rect: CGRect(x: (screen.width - islandW) / 2, y: islandY, width: islandW, height: islandH))
        case .notch:
            let w: CGFloat = safeTop <= 44 ? 209 : 162
            let h: CGFloat = safeTop <= 44 ? 30 : 33
            return Cutout(kind: .notch, rect: CGRect(x: (screen.width - w) / 2, y: 0, width: w, height: h))
        default:
            return Cutout(kind: .none, rect: CGRect(x: screen.width / 2 - 6, y: 8, width: 12, height: 12))
        }
    }
}

import SwiftUI

/// Dark tokens from DEV-NOTES "Design language". The prompter is always dark, so no light variants here.
enum Ink {
    static let page = Color(hex: 0x0A0B0D)
    static let card = Color(hex: 0x15171B)
    static let raised = Color(hex: 0x1C1F24)
    static let control = Color(hex: 0x23262B)
    static let ink = Color(hex: 0xF4F5F6)
    static let ink2 = Color(hex: 0xA3A9AF)
    static let ink3 = Color(hex: 0x8A9097)
    static let faint = Color(hex: 0x5F656C)
    static let mint = Color(hex: 0x8EF0D8)
    static let mintDeep = Color(hex: 0x13261F)
    static let amber = Color(hex: 0xFFC98A)
    static let amberDeep = Color(hex: 0x2A1F14)
    static let red = Color(hex: 0xFF453A)
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

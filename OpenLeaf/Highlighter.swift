import SwiftUI
import UIKit

/// Vurgulayıcı renkleri: açık, yarı saydam fosforlu tonlar (altındaki yazı okunur kalır)
enum HighlighterColor: String, CaseIterable, Identifiable {
    case sari, yesil, pembe, mavi, turuncu, mor
    var id: String { rawValue }

    var ui: UIColor {
        switch self {
        case .sari: UIColor(hex: 0xF3D77A)
        case .yesil: UIColor(hex: 0xA9DE9C)
        case .pembe: UIColor(hex: 0xF5A9C6)
        case .mavi: UIColor(hex: 0xA3CBF2)
        case .turuncu: UIColor(hex: 0xF8BF7F)
        case .mor: UIColor(hex: 0xC9B1EE)
        }
    }

    /// PencilKit'e verilen mürekkep rengi
    var ink: UIColor { ui.withAlphaComponent(0.9) }

    var name: String {
        switch self {
        case .sari: String(localized: "Sarı")
        case .yesil: String(localized: "Yeşil")
        case .pembe: String(localized: "Pembe")
        case .mavi: String(localized: "Mavi")
        case .turuncu: String(localized: "Turuncu")
        case .mor: String(localized: "Mor")
        }
    }
}

/// Vurgulayıcı menüsü: renk seçimi
struct HighlighterMenu: View {
    @Binding var color: HighlighterColor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("RENKLER").font(Y.eyebrow).tracking(0.8).foregroundStyle(Y.ink3)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(HighlighterColor.allCases) { c in
                    Button { color = c } label: {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color(uiColor: c.ui))
                            .frame(height: 26)
                            .padding(4)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(c == color ? Y.accent : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(c == color ? .isSelected : [])
                }
            }
        }
        Text("Yarı saydam çizer; altındaki yazı okunur kalır.")
            .font(.footnote).foregroundStyle(Y.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

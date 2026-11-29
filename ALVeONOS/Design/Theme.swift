import SwiftUI

/// Identité ALVéON : noir profond, surfaces graphite, un seul accent champagne.
enum Theme {
    static let background = Color(red: 0.043, green: 0.043, blue: 0.055)
    static let surface = Color(red: 0.082, green: 0.082, blue: 0.102)
    static let surfaceHigh = Color(red: 0.125, green: 0.125, blue: 0.150)
    static let stroke = Color.white.opacity(0.08)
    static let textPrimary = Color.white.opacity(0.94)
    static let textSecondary = Color.white.opacity(0.55)
    static let textTertiary = Color.white.opacity(0.32)
    static let accent = Color(red: 0.91, green: 0.76, blue: 0.48)
    static let accentSoft = Color(red: 0.91, green: 0.76, blue: 0.48).opacity(0.14)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.40)
    static let success = Color(red: 0.45, green: 0.85, blue: 0.62)

    static let radius: CGFloat = 18
}

/// Monogramme ALVéON : anneau fin (clin d'œil au vinyle) et lettre A.
struct ALVLogo: View {
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [Theme.accent, Theme.accent.opacity(0.25)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: max(1, size * 0.045))
            Circle()
                .stroke(Theme.accent.opacity(0.18), lineWidth: 0.6)
                .padding(size * 0.18)
            Text("A")
                .font(.system(size: size * 0.46, weight: .light, design: .serif))
                .foregroundStyle(Theme.accent)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

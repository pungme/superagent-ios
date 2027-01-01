import SwiftUI

/// The app icon as a small tile, drawn: the widgets have no copy of the app's pictures. Same ground, square
/// and proportions as the icon this phone wears (AppIconColour).
struct SuperagentMark: View {
    var size: CGFloat
    var colour: AppIconColour = .kept
    /// Tinted and clear widgets keep only a shape: the square is then cut out of the tile, or it would be gone.
    var cutOut = false

    /// The icon's own shading for the shipped one, a flat colour for the others.
    static func ground(_ c: AppIconColour) -> [Color] {
        c == .original ? [Color(markHex: "#282a2d"), Color(markHex: "#121214")] : [Color(markHex: c.hex), Color(markHex: c.hex)]
    }
    /// A touch larger than on the home screen, where the icon is three times this size.
    static let square = 0.36, squareCorner = 0.1, corner = 0.235

    var body: some View {
        let tile = RoundedRectangle(cornerRadius: size * Self.corner, style: .continuous)
        let square = RoundedRectangle(cornerRadius: size * Self.squareCorner, style: .continuous)
        Group {
            if cutOut {
                ZStack {
                    tile
                    square.frame(width: size * Self.square, height: size * Self.square).blendMode(.destinationOut)
                }.compositingGroup()
            } else {
                tile.fill(LinearGradient(colors: Self.ground(colour), startPoint: .top, endPoint: .bottom))
                    // The shipped icon is nearly black: without an edge it is a lone square on the Island.
                    .overlay(tile.strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
                    .overlay(square.fill(Color(markHex: AppIconColour.markHex))
                        .frame(width: size * Self.square, height: size * Self.square))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The app's colours where Theme and ConductorLook cannot go (both know the whole app). CardLookTests holds
/// them to those two. Asked for by scheme, not dynamic: a card's ground and words then always agree.
struct CardLook: Equatable {
    var dark: Bool
    var ground: Color { dark ? Color(red: 0.149, green: 0.153, blue: 0.18) : Color(red: 0.965, green: 0.965, blue: 0.973) }
    var text: Color { dark ? .white.opacity(0.92) : .black.opacity(0.85) }
    /// Stronger than the app's grey: this is read at arm's length, over a wallpaper.
    var quiet: Color { dark ? .white.opacity(0.68) : .black.opacity(0.6) }
    var ask: Color { dark ? Color(red: 0.961, green: 0.753, blue: 0.290) : Color(red: 0.600, green: 0.390, blue: 0) }
    var askEdge: Color { dark ? Color(red: 0.961, green: 0.722, blue: 0.239) : Color(red: 0.910, green: 0.639, blue: 0.090) }

    /// The Mac's battery runs low. MacAskSheet's red: Theme's is too pale on a light ground.
    var danger: Color { dark ? Color(red: 1, green: 0.50, blue: 0.50) : Color(red: 0.74, green: 0.11, blue: 0.11) }

    static let working = Color(red: 0.357, green: 0.553, blue: 0.937)
    static let done = Color(red: 0.243, green: 0.812, blue: 0.557)
    static let idle = Color(red: 0.545, green: 0.561, blue: 0.600)
}

private extension Color {
    init(markHex: String) {
        let v = UInt32(markHex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255)
    }
}

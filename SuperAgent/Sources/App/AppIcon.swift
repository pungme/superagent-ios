import SwiftUI
import UIKit

/// The icon this phone wears on its home screen, chosen in Settings > Appearance > App icon. iOS holds the
/// truth: `colour` is what it says is in use, so a refused change never shows as made.
/// The Default workspace wears it too (SpaceBadge, and the share sheet through AppIconColour.kept).
@MainActor @Observable
final class AppIcon {
    static let shared = AppIcon(current: { UIApplication.shared.alternateIconName },
                                change: { try await AppIcon.ask($0) })

    private(set) var colour: AppIconColour
    /// iOS said no to the last change.
    private(set) var refused = false

    @ObservationIgnored private let current: () -> String?
    @ObservationIgnored private let change: (String?) async throws -> Void
    @ObservationIgnored private var turn = 0

    init(current: @escaping () -> String?, change: @escaping (String?) async throws -> Void) {
        self.current = current
        self.change = change
        colour = AppIconColour(iconName: current())
        AppIconColour.kept = colour
    }

    /// Shown at once, then checked against the icon iOS really uses. Of several quick taps the last one counts.
    func choose(_ c: AppIconColour) async {
        guard c != colour else { return }
        turn += 1
        let mine = turn
        refused = false
        colour = c
        var failed = false
        do { try await change(c.iconName) } catch { failed = true }
        guard mine == turn else { return }
        colour = AppIconColour(iconName: current())
        refused = failed || colour != c
        AppIconColour.kept = colour
    }

    private static func ask(_ name: String?) async throws {
        #if DEBUG
        // `-refuseAppIcon`: iOS says no, to see the setting go back.
        if ProcessInfo.processInfo.arguments.contains("-refuseAppIcon") {
            try await Task.sleep(for: .milliseconds(300))
            throw CocoaError(.featureUnsupported)
        }
        #endif
        try await UIApplication.shared.setAlternateIconName(name)
    }
}

/// The app icon in small: the shipped picture, or the chosen colour with the white square.
struct AppIconFace: View {
    let colour: AppIconColour
    var size: CGFloat
    /// The shipped picture is a round one; a square place gets it drawn, with the icon's own shading.
    var square = false

    var body: some View {
        if colour == .original, !square {
            Image("SuperagentMark").resizable().scaledToFill().frame(width: size, height: size)
        } else {
            LinearGradient(colors: colour == .original ? [Color(spaceHex: "#282a2d"), Color(spaceHex: "#121214")]
                                                       : [Color(spaceHex: colour.hex)], startPoint: .top, endPoint: .bottom)
                .overlay {
                    RoundedRectangle(cornerRadius: size * AppIconColour.markCorner)
                        .fill(Color(spaceHex: AppIconColour.markHex))
                        .frame(width: size * AppIconColour.markSide, height: size * AppIconColour.markSide)
                }
                .frame(width: size, height: size)
        }
    }
}

/// Settings > Appearance > App icon: the seven icons, the one in use ringed.
struct AppIconPicker: View {
    private let icon = AppIcon.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("App icon")
            HStack(spacing: 12) {
                ForEach(AppIconColour.allCases) { c in
                    Button {
                        Haptics.tap()
                        Task { await icon.choose(c) }
                    } label: {
                        AppIconFace(colour: c, size: 30, square: true)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.border, lineWidth: 0.5))
                            .overlay {
                                if icon.colour == c {
                                    RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.textPrimary, lineWidth: 2).padding(-4)
                                }
                            }
                    }
                    .buttonStyle(.hoverPlain)
                    .accessibilityIdentifier("app-icon-\(c.rawValue)")
                    .accessibilityLabel(c == .original ? "Original icon" : "\(c.rawValue.capitalized) icon")
                    .accessibilityAddTraits(icon.colour == c ? .isSelected : [])
                }
            }
            Text(icon.refused ? "iOS did not change the icon. This is the one in use."
                              : "On your home screen, and on the Default workspace.")
                .font(.footnote)
                .foregroundStyle(icon.refused ? Theme.danger : Theme.textSecondary)
                .accessibilityIdentifier("app-icon-note")
        }
        .padding(.vertical, 4)
    }
}

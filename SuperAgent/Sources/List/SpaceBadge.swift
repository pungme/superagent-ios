import SwiftUI
import UIKit

/// A workspace's round picture, like a profile: its projects' shared logo, else letters on a colour;
/// Default is this phone's own app icon, as chosen in Settings, whatever the Mac sends for it.
struct SpaceBadge: View {
    let icon: WireSpace.Icon
    var name: String = ""
    var size: CGFloat = 22
    /// The Default workspace: the app icon this phone wears.
    var isDefault = false

    var body: some View {
        Group {
            if isDefault { AppIconFace(colour: AppIconFace.current, size: size) } else {
                switch icon.kind {
                case "image":
                    if let uri = icon.dataUri, let img = decodeDataURI(uri) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else { letters(on: Theme.textTertiary) }
                case "letters":
                    letters(on: Color(spaceHex: icon.color ?? "#6f6e77"))
                default:
                    letters(on: Theme.textTertiary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }

    private var text: String {
        if let t = icon.text, !t.isEmpty { return t }
        return name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }

    private func letters(on fill: Color) -> some View {
        ZStack {
            fill
            Text(text).font(.system(size: size * (text.count > 1 ? 0.4 : 0.48), weight: .bold))
                .foregroundStyle(icon.kind == "letters" ? Color.white : Theme.panel)
                .minimumScaleFactor(0.6).lineLimit(1)
        }
    }
}

extension Color {
    init(spaceHex: String) {
        var s = spaceHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        let v = UInt64(s, radix: 16) ?? 0x6f6e77
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}

/// The workspace on screen: its picture, its name and how many projects it holds.
struct SpaceProfileLabel: View {
    let connection: Connection
    let current: WireSpace
    @ScaledMetric(relativeTo: .body) private var badge: CGFloat = SidebarGrid.icon

    static func count(_ n: Int) -> String {
        n == 0 ? "No projects yet" : "\(n) \(n == 1 ? "project" : "projects")"
    }

    var body: some View {
        HStack(spacing: SidebarGrid.gap) {
            SpaceBadge(icon: current.icon, name: current.name, size: min(badge, SidebarGrid.iconMax), isDefault: current.id == "default")
                // The app icon is dark on a dark sidebar: a hairline keeps its edge.
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 0.5))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(current.name).superFont(18, weight: .semibold).foregroundStyle(Theme.textPrimary)
                        .lineLimit(1).truncationMode(.tail)
                    Image(systemName: "chevron.down").superFont(11, weight: .semibold).foregroundStyle(Theme.textTertiary)
                }
                Text(Self.count(connection.projectCount)).superFont(13).foregroundStyle(Theme.textSecondary).lineLimit(1)
            }
        }
        .padding(.trailing, 10)
        .frame(minWidth: 140, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// A workspace's round picture for the system menu, which draws images only. Kept, since the menu is
/// rebuilt with every change of the connection.
@MainActor
enum SpaceMenuIcon {
    private static var kept: [String: UIImage] = [:]

    static func image(_ sp: WireSpace) -> UIImage {
        let i = sp.icon
        let mine = sp.id == "default" ? AppIconFace.current.rawValue : ""
        let key = [mine, sp.id, sp.name, i.kind, i.text ?? "", i.color ?? "", String((i.dataUri ?? "").hashValue)].joined(separator: "\u{1}")
        if let k = kept[key] { return k }
        let r = ImageRenderer(content: SpaceBadge(icon: i, name: sp.name, size: 26, isDefault: sp.id == "default")
            .overlay(Circle().strokeBorder(Color.gray.opacity(0.35), lineWidth: 0.5)))
        r.scale = 3
        guard let img = r.uiImage?.withRenderingMode(.alwaysOriginal) else { return UIImage() }
        if kept.count > 60 { kept.removeAll() }
        kept[key] = img
        return img
    }
}

/// The app icon in small: the shipped picture, or the chosen colour with the white square.
struct AppIconFace: View {
    let colour: AppIconColour
    var size: CGFloat
    /// The shipped picture is a round one; a square place gets it drawn, with the icon's own shading.
    var square = false

    /// The icon this phone wears. The share sheet cannot ask iOS, so it reads what the app last saw.
    @MainActor static var current: AppIconColour {
        #if SHARE_EXTENSION
        AppIconColour.kept
        #else
        AppIcon.shared.colour
        #endif
    }

    /// The shipped picture is in the app's assets only; the share sheet draws the same icon.
    private var hasPicture: Bool {
        #if SHARE_EXTENSION
        false
        #else
        true
        #endif
    }

    var body: some View {
        if colour == .original, !square, hasPicture {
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

import Foundation

/// The colours the app icon comes in: the shipped one and the bundled alternates (project.yml,
/// ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES). The same seven as the Mac's Settings > App icon.
///
/// Kept in the app group too: the share sheet runs on its own and cannot ask iOS which icon the app wears.
/// Compiled into every target; Foundation only.
enum AppIconColour: String, CaseIterable, Identifiable {
    case original, pink, violet, blue, teal, green, amber

    var id: String { rawValue }

    /// What iOS calls it; nil = the shipped icon.
    var iconName: String? { self == .original ? nil : "AppIcon" + rawValue.capitalized }

    init(iconName: String?) { self = Self.allCases.first { $0.iconName == iconName } ?? .original }

    /// The icon's ground, read off the icon files. The square on it is `mark`.
    var hex: String {
        switch self {
        case .original: "#27262a"
        case .pink: "#e0568c"
        case .violet: "#7c6cf0"
        case .blue: "#3d82e8"
        case .teal: "#12a594"
        case .green: "#3fa163"
        case .amber: "#d8873a"
        }
    }
    static let markHex = "#f2f2f4"
    /// The white square in the middle: its side and corner, as fractions of the icon.
    static let markSide = 0.303, markCorner = 0.083

    private static let key = "appIcon.colour"
    #if os(watchOS)
    /// The Watch app has the shipped icon only, and nothing of the phone's app group.
    private static var defaults: UserDefaults? { nil }
    #else
    private static var defaults: UserDefaults? { UserDefaults(suiteName: ShareInbox.groupId) }
    #endif

    /// The icon in use, as the app last saw it.
    static var kept: AppIconColour {
        get { AppIconColour(rawValue: defaults?.string(forKey: key) ?? "") ?? .original }
        set { defaults?.set(newValue.rawValue, forKey: key) }
    }
}

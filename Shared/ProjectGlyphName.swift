import Foundation

/// An app/screenplay/design/music/documents project with no picture to show
/// for it — the same symbolic categories desktop's glyph set covers. Shared:
/// the sidebar and the share sheet draw the same glyph.
func glyphSystemName(for kind: String) -> String {
    switch kind {
    case "screenplay": "film"
    case "design": "pencil.tip.crop.circle"
    case "music": "music.note"
    case "documents": "doc.text"
    default: "folder"
    }
}

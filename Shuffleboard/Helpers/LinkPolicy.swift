import Foundation

// MARK: - LinkPolicy

/// Which links from the server the app will open (#208). Card descriptions are written by anyone a board is shared
/// with, and a Markdown link's text can hide where it goes, so only web and mail links are followed: never `file:`,
/// `smb:`, `shortcuts:` or another app's scheme, which macOS would hand to whatever app claims it.
enum LinkPolicy {
    /// The schemes a link may use, in lower case.
    static let allowedSchemes: Set = ["https", "http", "mailto"]

    /// Whether `url` may be opened: an `https` or `http` URL with a host, or a `mailto` URL. Schemes are compared
    /// case-insensitively; a URL without a scheme (a relative link) is refused.
    static func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else { return false }
        if scheme == "mailto" {
            return true
        }
        return url.host?.isEmpty == false
    }

    /// `text` with the link taken off every run whose destination `allows(_:)` refuses, so that run shows as plain
    /// text instead of a link that does nothing when clicked. Other attributes and allowed links are kept.
    static func removingDisallowedLinks(from text: AttributedString) -> AttributedString {
        guard text.runs.contains(where: { $0.link.map { !allows($0) } ?? false }) else { return text }
        var result = AttributedString()
        for run in text.runs {
            var piece = AttributedString(text[run.range])
            if let link = run.link, !allows(link) {
                piece.link = nil
            }
            result += piece
        }
        return result
    }
}

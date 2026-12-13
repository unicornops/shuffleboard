import Foundation

// MARK: - Banner

/// A message shown along the bottom of a window or sheet (#214): an action that failed and has nowhere of its own to
/// say so, or a passing note.
struct Banner: Identifiable, Equatable {
    enum Kind: Equatable, Sendable {
        /// Stays until it's dismissed.
        case failure
        /// Goes away by itself after a few seconds.
        case information
    }

    let id: Int
    let kind: Kind
    /// What happened: "Couldn't move the card."
    let title: String
    /// Why, and what to do about it.
    let detail: String?
    /// Does again what failed, where that's safe; nil shows no Try Again button.
    let retry: (@MainActor () async -> Void)?

    /// The title and the detail together, as read out by VoiceOver.
    var text: String {
        FailureMessage(summary: title, reason: detail).text
    }

    /// Whether `other` says the same thing.
    func hasSameMessage(as other: Self) -> Bool {
        kind == other.kind && title == other.title && detail == other.detail
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.hasSameMessage(as: rhs)
    }
}

// MARK: - BannerQueue

/// The banners waiting to be read, oldest first. The newest few are shown and the rest counted ("2 more
/// messages"), so a run of failures can't cover the window; a message that's already waiting isn't added twice.
struct BannerQueue: Equatable {
    /// How many banners are shown at once.
    static let visibleLimit = 3
    /// How many are kept; beyond this the oldest are dropped.
    static let capacity = 20

    private(set) var banners: [Banner] = []
    private var lastID = 0

    var isEmpty: Bool {
        banners.isEmpty
    }

    /// The banners on screen: the newest, oldest first.
    var visible: [Banner] {
        Array(banners.suffix(Self.visibleLimit))
    }

    /// How many older banners aren't on screen.
    var hiddenCount: Int {
        max(banners.count - Self.visibleLimit, 0)
    }

    /// The banner added last.
    var newest: Banner? {
        banners.last
    }

    /// Adds a banner as the newest and returns it. One already waiting with the same message is replaced rather
    /// than repeated.
    @discardableResult
    mutating func add(
        _ kind: Banner.Kind,
        title: String,
        detail: String? = nil,
        retry: (@MainActor () async -> Void)? = nil
    )
        -> Banner {
        lastID += 1
        let banner = Banner(id: lastID, kind: kind, title: title, detail: detail, retry: retry)
        banners.removeAll { $0.hasSameMessage(as: banner) }
        banners.append(banner)
        if banners.count > Self.capacity {
            banners.removeFirst(banners.count - Self.capacity)
        }
        return banner
    }

    mutating func dismiss(_ id: Banner.ID) {
        banners.removeAll { $0.id == id }
    }

    mutating func dismissAll() {
        banners.removeAll()
    }
}

// MARK: - BannerArea

/// How much room the banners take at the bottom of a window or sheet (#250). They take room rather than lying over
/// what's there, so the last rows and buttons can still be scrolled to and clicked; past this height the banners
/// scroll, newest at the bottom, so several failures can't fill a sheet.
enum BannerArea {
    /// The share of the window's or sheet's height the banners may take.
    static let heightShare: CGFloat = 0.4
    /// The least they may take, so a short window still shows a banner, as long as it fits.
    static let minimumHeight: CGFloat = 96
    /// Used when the height isn't known.
    static let defaultHeight: CGFloat = 240

    /// The most the banners may take in a window or sheet `available` points high.
    static func maximumHeight(within available: CGFloat?) -> CGFloat {
        guard let available, available.isFinite, available > 0 else {
            return defaultHeight
        }
        return min(available, max(available * heightShare, minimumHeight))
    }
}

import Foundation

// MARK: - Banner

/// A message shown over the bottom of a window or sheet (#214): an action that failed and has nowhere of its own to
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

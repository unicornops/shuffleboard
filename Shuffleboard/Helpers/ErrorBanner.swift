import SwiftUI

// MARK: - ErrorBanner

/// One of `AppState.banners`: a failure from an action that has no UI of its own (moving or deleting cards, label
/// changes, attachments…), or a passing note. It says what failed and why, with Try Again where that's safe.
///
/// A banner rather than an alert, because the main window cannot present an alert while a
/// sheet such as `CardDetailSheet` is open; the sheet shows the same banners itself.
struct ErrorBanner: View {
    let banner: Banner
    var onRetry: () -> Void
    var onDismiss: () -> Void

    private var tint: Color {
        banner.kind == .failure ? .red : .accentColor
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: banner.kind == .failure ? "exclamationmark.triangle.fill" : "info.circle.fill")
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            // One element for VoiceOver: what failed, then why. The buttons stay elements of their own.
            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.callout.weight(.medium))
                if let detail = banner.detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .lineLimit(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if banner.retry != nil {
                Button("Try Again", action: onRetry)
                    .controlSize(.small)
            }
            Button {
                onDismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.4), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(banner.kind == .failure ? "error banner" : "information banner")
    }
}

// MARK: - BannerStack

/// The newest few of `AppState.banners`, newest at the bottom, and a count of the older ones waiting behind them.
/// New banners are read out to VoiceOver by `AppState.showBanner`, once, however many windows and sheets show them.
///
/// At most `BannerArea.maximumHeight(within:)` high (#250): taller than that, the banners scroll, starting at the
/// newest.
private struct BannerStack: View {
    @ObservedObject var appState: AppState

    var body: some View {
        BannerHeightLimit {
            ViewThatFits(in: .vertical) {
                banners
                ScrollView {
                    banners
                }
                .defaultScrollAnchor(.bottom)
            }
        }
    }

    private var banners: some View {
        let queue = appState.banners
        return VStack(spacing: 8) {
            if queue.hiddenCount > 0 {
                HStack {
                    Text("\(queue.hiddenCount) more messages")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Dismiss All") {
                        appState.dismissAllBanners()
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            ForEach(queue.visible) { banner in
                ErrorBanner(banner: banner) {
                    Task { await appState.retry(banner) }
                } onDismiss: {
                    appState.dismissBanner(banner.id)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: 520)
        .padding()
        .frame(maxWidth: .infinity)
    }
}

// MARK: - BannerHeightLimit

/// Offers its one view no more height than `BannerArea.maximumHeight(within:)` of the height it's offered, and takes
/// only the height the view needs. (A `frame(maxHeight:)` would take the whole limit even for one short banner.)
private struct BannerHeightLimit: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        guard let view = subviews.first else {
            return .zero
        }
        let limit = BannerArea.maximumHeight(within: proposal.height)
        let size = view.sizeThatFits(ProposedViewSize(width: proposal.width, height: limit))
        return CGSize(width: size.width, height: min(size.height, limit))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

// MARK: - View modifier

extension View {
    /// Shows `AppState.banners` along the bottom edge of the view, in room of their own (#250): the view gives up
    /// the height they take, so a `Form`, `List` or `ScrollView` in it scrolls its last rows clear of them rather
    /// than having them covered. Apply it inside any fixed `frame`, so the view rather than the window or sheet
    /// gives up the room.
    func actionErrorBanner(_ appState: AppState) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if !appState.banners.isEmpty {
                BannerStack(appState: appState)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.banners)
    }
}

#Preview {
    ErrorBanner(
        banner: Banner(
            id: 1,
            kind: .failure,
            title: "Couldn't move the card.",
            detail: "The server had a problem (500). Try again in a moment.",
            retry: {}
        ),
        onRetry: {},
        onDismiss: {}
    )
    .padding()
    .frame(width: 480)
}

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
private struct BannerStack: View {
    @ObservedObject var appState: AppState

    var body: some View {
        let queue = appState.banners
        VStack(spacing: 8) {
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
    }
}

// MARK: - View modifier

extension View {
    /// Overlays `AppState.banners` along the bottom edge of the view.
    func actionErrorBanner(_ appState: AppState) -> some View {
        overlay(alignment: .bottom) {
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

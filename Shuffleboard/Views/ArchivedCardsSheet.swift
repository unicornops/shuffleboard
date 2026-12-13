import SwiftUI

// MARK: - ArchivedCardsSheet

/// The board's archived cards, grouped by list, each with an Unarchive button.
struct ArchivedCardsSheet: View {
    let board: Board
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var window: BoardWindow
    @Environment(\.dismiss) private var dismiss

    @StateObject private var model = ArchivedCardsModel()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Archived Cards")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding()
            Divider()
            content
        }
        // The banners take room inside the sheet, which stays the same size (#250).
        .actionErrorBanner(appState)
        .frame(width: 440, height: 480)
        .task {
            await model.load(boardId: board.id, from: appState)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case let .failed(reason):
            ContentUnavailableView {
                Label("Could Not Load Archived Cards", systemImage: "exclamationmark.triangle")
            } description: {
                Text(reason)
            } actions: {
                Button("Try Again") {
                    Task { await model.load(boardId: board.id, from: appState) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("archived cards error")

        case .loaded:
            loadedContent
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        if model.stacksWithArchivedCards.isEmpty {
            ContentUnavailableView(
                "No Archived Cards",
                systemImage: "archivebox",
                description: Text("Cards you archive on \(board.title) appear here.")
            )
        } else {
            List {
                ForEach(model.stacksWithArchivedCards) { stack in
                    Section(stack.title) {
                        ForEach(stack.archivedCards) { card in
                            row(card)
                        }
                    }
                }
            }
        }
    }

    private func row(_ card: Card) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.title)
                if let dueDate = card.dueDate {
                    Text(dueDate.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Button("Unarchive") {
                Task { await model.unarchive(card, boardId: board.id, in: window) }
            }
            .disabled(model.unarchiving.contains(card.id))
            .accessibilityLabel("Unarchive \(card.title)")
        }
    }
}

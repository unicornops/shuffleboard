import SwiftUI

// MARK: - CardConflictSheet

/// Shown when Save finds that fields changed in the card sheet were changed on the server too (#211): each such
/// field as the user has it and as the server has it, the description in full, and a choice of which to keep.
/// Nothing was sent; either choice saves the card again with the user's other changes.
struct CardConflictSheet: View {
    let conflict: CardConflict
    /// The card sheet's fields.
    let mine: CardEdits
    /// Called with true to keep the user's values, false to take the server's.
    var onChoose: (Bool) -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Changed by Someone Else")
                .font(.headline)
            Text("While you were editing, this card was changed on the server too. Choose which version to keep.")
                .fixedSize(horizontal: false, vertical: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(conflict.fields, id: \.self) { field in
                        comparison(of: field)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 360)

            HStack {
                Button("Cancel", role: .cancel) {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Take Theirs") {
                    onChoose(false)
                }
                .accessibilityIdentifier("take theirs")
                Button("Keep Mine") {
                    onChoose(true)
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("keep mine")
            }
        }
        .padding(24)
        .frame(width: 480)
        .accessibilityIdentifier("card conflict")
    }

    /// One field: the user's value above the server's.
    private func comparison(of field: CardField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Self.name(of: field))
                .font(.subheadline.weight(.semibold))
            version("Yours", value(of: field, in: mine))
            version("On the server", value(of: field, in: conflict.serverFields))
        }
    }

    private func version(_ title: LocalizedStringKey, _ value: Text) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            value
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private static func name(of field: CardField) -> LocalizedStringKey {
        switch field {
        case .title: "Title"
        case .description: "Description"
        case .startDate: "Start"
        case .dueDate: "Due"
        case .done: "Done"
        }
    }

    /// The field's value as text; the description as written (its Markdown), so both versions read alike.
    private func value(of field: CardField, in fields: CardEdits) -> Text {
        switch field {
        case .title:
            Text(fields.title)

        case .description:
            if fields.description.isEmpty {
                Text("No description")
            } else {
                Text(fields.description)
            }

        case .startDate:
            Self.date(fields.startDate)

        case .dueDate:
            Self.date(fields.dueDate)

        case .done:
            if fields.isDone {
                Text("Done")
            } else {
                Text("Not done")
            }
        }
    }

    private static func date(_ date: Date?) -> Text {
        guard let date else { return Text("No date") }
        return Text(date, format: .dateTime.day().month().year().hour().minute())
    }
}

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A card, to read and edit. Its own fields (title, description, dates, done) are edited in a draft and saved with
/// Save; labels, assignees, attachments, comments and checklist ticks are saved straight away (#211). Nothing typed
/// is lost without asking: closing the sheet, archiving the card, opening another card over it or quitting (#249)
/// asks first while the draft has changes or a comment is being written. (macOS doesn't let a window with a sheet
/// on it be closed.)
struct CardDetailSheet: View {
    let card: Card
    let boardId: Int
    var onDismiss: () -> Void
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var window: BoardWindow
    @Environment(\.dismiss) private var dismiss

    /// The draft and saving it.
    @StateObject private var editor: CardEditor
    /// Showing the plain-text editor rather than the rendered Markdown.
    @State private var isEditingDescription: Bool
    @State private var isArchiving = false
    @State private var showDeleteConfirmation = false
    @State private var showCreateLabel = false
    @State private var newLabelTitle = ""
    @State private var newLabelColor = "31CC7C"
    @State private var isCreatingLabel = false
    /// Why the label in the New Label sheet couldn't be created.
    @State private var createLabelError: String?
    /// nil until loaded; then the card's attachments, including deleted ones Deck can still restore.
    @State private var attachments: [Attachment]?
    @State private var pendingAttachmentDelete: Attachment?
    @State private var isLoadingAttachments = false
    @State private var isUploadingAttachment = false
    @State private var showFileImporter = false
    @State private var attachmentError: String?

    /// Nothing can be saved while the server can't be reached (#156); the draft is kept meanwhile (#211).
    private var isReadOnly: Bool {
        appState.isReadOnly
    }

    private var board: Board? {
        guard let b = window.selectedBoard, b.id == boardId else { return nil }
        return b
    }

    /// The card as the board has it now, in whichever list, so changes made elsewhere show in the sheet.
    private var currentCard: Card? {
        window.stacks.lazy.compactMap { $0.cards?.first { $0.id == card.id } }.first
    }

    private var cardLabels: [DeckLabel] {
        (currentCard ?? card).labels ?? []
    }

    /// Attachments to display: from API load, or from card (stacks may include attachments). Deleted ones are
    /// listed (to restore) only if Deck can restore them.
    private var displayedAttachments: [Attachment] {
        (attachments ?? (currentCard ?? card).attachments ?? []).filter { !$0.isDeleted || $0.canBeRestored }
    }

    private var availableBoardLabels: [DeckLabel] {
        guard let board else { return [] }
        let assignedIds = Set(cardLabels.map(\.id))
        return board.labels.filter { !assignedIds.contains($0.id) }
    }

    init(card: Card, boardId: Int, onDismiss: @escaping () -> Void) {
        self.card = card
        self.boardId = boardId
        self.onDismiss = onDismiss
        _editor = StateObject(wrappedValue: CardEditor(card: card, boardId: boardId))
        _isEditingDescription = State(initialValue: (card.description ?? "").isEmpty)
        _attachments = State(initialValue: card.attachments)
    }

    var body: some View {
        content
            // Only the Close or Cancel button closes it, so unsaved changes are asked about.
            .interactiveDismissDisabled(editor.hasUnsavedChanges)
            // Quitting asks about unsaved changes first (#249, `ShuffleboardApplication`), and goes ahead at once
            // without any.
            .presentationLetsAppQuit()
            .onAppear {
                window.cardEditor = editor
                editor.window = window
            }
            // Gone while asking about quitting (#249): quitting waits for no one, so it's cancelled.
            .onDisappear {
                window.app.quitReview?.answered(by: window, quitting: false)
            }
            // Quitting can't ask while the sheet shows something else (#249).
            .onChange(of: isShowingOtherPresentation, initial: true) { _, showing in
                editor.isShowingOtherPresentation = showing
            }
            // A refresh of the board shows changes made elsewhere in the fields the user hasn't changed.
            .onChange(of: currentCard.map { CardEdits(card: $0) }) {
                if let currentCard {
                    editor.catchUp(with: currentCard)
                }
            }
            // A notification, a shortcut or a link opens something else in this window: ask first.
            .onChange(of: window.cardWaitingToOpen?.id) { _, waiting in
                if waiting != nil {
                    editor.exitAwaitingAnswer = .openOther
                }
            }
            .sheet(item: $editor.conflict) { conflict in
                CardConflictSheet(
                    conflict: conflict,
                    mine: editor.draft.fields,
                    onChoose: { keepingMine in
                        editor.settleConflict(keepingMine: keepingMine)
                        save(then: editor.exitAfterSave)
                    },
                    onCancel: {
                        editor.conflict = nil
                        // Back to the card: what was waiting to open over it isn't opened.
                        if editor.exitAfterSave == .openOther {
                            window.cancelWaitingOpen()
                        }
                    }
                )
            }
            .confirmationDialog(
                "Discard changes?",
                isPresented: Binding(
                    get: { editor.exitAwaitingAnswer != nil },
                    set: {
                        if !$0 {
                            editor.exitAwaitingAnswer = nil
                        }
                    }
                ),
                presenting: editor.exitAwaitingAnswer
            ) { exit in
                if editor.offersSave(readOnly: isReadOnly) {
                    Button("Save") {
                        save(then: exit)
                    }
                }
                Button("Discard", role: .destructive) {
                    perform(exit)
                }
                Button("Cancel", role: .cancel) {
                    switch exit {
                    case .openOther:
                        window.cancelWaitingOpen()

                    case .quit:
                        window.app.quitReview?.answered(by: window, quitting: false)

                    case .close, .archive:
                        break
                    }
                }
            } message: { _ in
                if isReadOnly {
                    Text("This card has changes that can't be saved until the server is back.")
                } else {
                    Text("This card has changes that haven't been saved.")
                }
            }
            // Asked before quitting, so once it's answered nothing more is in the way.
            .dialogLetsAppQuit()
    }

    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()

            Form {
                if isReadOnly {
                    Section {
                        readOnlyNotice
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("card read-only notice")
                    }
                }
                formSections
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        // The banners take room inside the sheet, which stays the same size (#250).
        .actionErrorBanner(appState)
        .frame(width: 440, height: 660)
        .navigationTitle(isReadOnly ? "Card" : "Edit Card")
        .sheet(isPresented: $showCreateLabel) {
            createLabelSheet
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.item, .data, .content],
            allowsMultipleSelection: true
        ) { result in
            handleFileImport(result: result)
        }
        .task {
            // Offline, the card's attachments as listed on the board are all there is.
            guard !isReadOnly else { return }
            await loadAttachments()
        }
        .confirmationDialog("Delete card?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                Task {
                    let deleted = await appState.deleteCard(boardId: boardId, stackId: card.stackId, cardId: card.id)
                    // On failure stay open so the error banner is shown alongside the card.
                    if deleted {
                        await MainActor.run {
                            close()
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                showDeleteConfirmation = false
            }
        } message: {
            Text(DeleteConfirmation.thisCard)
        }
        .confirmationDialog("Remove attachment?", isPresented: Binding(
            get: { pendingAttachmentDelete != nil },
            set: {
                if !$0 {
                    pendingAttachmentDelete = nil
                }
            }
        )) {
            Button("Remove", role: .destructive) {
                if let attachment = pendingAttachmentDelete {
                    deleteAttachment(attachment)
                }
                pendingAttachmentDelete = nil
            }
            Button("Cancel", role: .cancel) {
                pendingAttachmentDelete = nil
            }
        } message: {
            if let attachment = pendingAttachmentDelete {
                Text(Self.removalMessage(attachment))
            }
        }
    }

    /// Whether the sheet is showing a confirmation, sheet or file picker of its own.
    private var isShowingOtherPresentation: Bool {
        showDeleteConfirmation || showCreateLabel || showFileImporter || pendingAttachmentDelete != nil
    }

    /// Offline or in maintenance mode (#156, #211): true of both, and whether or not there are changes yet.
    @ViewBuilder
    private var readOnlyNotice: some View {
        if editor.hasUnsavedChanges {
            Label("Your changes are kept and can be saved when the server is back.", systemImage: "wifi.slash")
        } else {
            Label("This card can't be changed until the server is back.", systemImage: "wifi.slash")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                // "Cancel" throws changes away (after asking); with none, there's nothing to cancel.
                Button(editor.hasUnsavedChanges ? "Cancel" : "Close") {
                    requestExit(.close)
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                saveButton
            }
            // Beside Save, above the form, so it can't be scrolled out of sight (#214).
            if let saveError = editor.saveError {
                Label(saveError, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("card save error")
            }
        }
        .padding()
    }

    /// Shown offline too, but off, so it's clear the changes are waiting for the server (#211).
    private var saveButton: some View {
        Button {
            save(then: .close)
        } label: {
            if editor.isSaving {
                ProgressView()
                    .scaleEffect(0.8)
                    .frame(minWidth: 44)
            } else {
                Text("Save")
            }
        }
        .buttonStyle(.borderedProminent)
        // In the comment field, Command-Return posts the comment instead.
        .keyboardShortcut(editor.isComposingComment ? nil : KeyboardShortcut(.return, modifiers: .command))
        .disabled(isReadOnly || !editor.canSave)
    }

    @ViewBuilder
    private var formSections: some View {
        Section("Title") {
            TextField("Title", text: $editor.draft.fields.title)
                .accessibilityIdentifier("card title")
                .disabled(isReadOnly)
        }
        Section {
            descriptionContent
        } header: {
            HStack {
                Text("Description")
                Spacer()
                if !isReadOnly {
                    Button(isEditingDescription ? "Preview" : "Edit") {
                        isEditingDescription.toggle()
                    }
                    .buttonStyle(.link)
                }
            }
        }
        Section("Dates") {
            scheduleContent
                .disabled(isReadOnly)
        }
        Section("Assigned to") {
            assigneesContent
                .disabled(isReadOnly)
        }
        Section("Labels") {
            labelsContent
                .disabled(isReadOnly)
        }
        Section("Attachments") {
            attachmentsContent
                .disabled(isReadOnly)
        }
        Section("Comments") {
            CardCommentsView(card: card, draft: $editor.commentDraft, isComposing: $editor.isComposingComment)
        }
        if !appState.activityIsUnavailable {
            Section("Activity") {
                CardActivityView(card: card)
            }
        }
        if !isReadOnly {
            cardActions
        }
    }

    private var cardActions: some View {
        Section {
            Button("Archive Card") {
                requestExit(.archive)
            }
            .disabled(isArchiving)
            .help("Hide the card from the board; restore it from Archived Cards")
            Button("Delete Card\u{2026}", role: .destructive) {
                showDeleteConfirmation = true
            }
        }
    }
}

// MARK: - Leaving the sheet (#211)

extension CardDetailSheet {
    /// Leaves the sheet, asking first if that would lose unsaved changes.
    private func requestExit(_ exit: CardSheetExit) {
        if editor.hasUnsavedChanges {
            editor.exitAwaitingAnswer = exit
        } else {
            perform(exit)
        }
    }

    /// Leaves the sheet as asked, with nothing (more) to save.
    private func perform(_ exit: CardSheetExit) {
        switch exit {
        case .close:
            close()

        case .archive:
            archive()

        case .openOther:
            // Closes the sheet and opens what was waiting.
            Task { @MainActor in
                await window.continueWaitingOpen()
            }

        case .quit:
            // The next window asks, or the app quits.
            close()
            window.app.quitReview?.answered(by: window, quitting: true)
        }
    }

    private func close() {
        window.cancelWaitingOpen()
        dismiss()
        onDismiss()
    }

    /// Archives the card and closes the sheet; if archiving fails, the sheet stays open and the banner says why.
    private func archive() {
        isArchiving = true
        Task { @MainActor in
            defer { isArchiving = false }
            if await window.archive(currentCard ?? card, boardId: boardId) {
                close()
            }
        }
    }

    /// Saves the card (and posts the comment being written), then leaves as asked. On a conflict the sheet asks
    /// which version to keep, then saves again; on a failure it stays open and says why.
    private func save(then exit: CardSheetExit) {
        Task { @MainActor in
            if await editor.save(with: appState, then: exit) {
                perform(exit)
            }
        }
    }
}

// MARK: - Sections

extension CardDetailSheet {

    // MARK: - Assignees UI

    private var cardAssignments: [CardAssignment] {
        (currentCard ?? card).assignments
    }

    /// Board users not yet assigned to the card.
    private var availableAssignees: [DeckUser] {
        guard let board else { return [] }
        let assigned = Set(
            cardAssignments.filter { $0.type == CardAssignment.userType }.map(\.participant.uid)
        )
        return board.assignableUsers.filter { !assigned.contains($0.uid) }
    }

    private var assigneesContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(cardAssignments) { assignment in
                HStack(spacing: 8) {
                    AvatarBadge(user: assignment.participant)
                    Text(assignment.participant.displayName)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        let target = currentCard ?? card
                        Task { await window.unassign(assignment, from: target, boardId: boardId) }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                    .help("Unassign")
                    .accessibilityLabel("Unassign \(assignment.participant.displayName)")
                }
            }
            Menu {
                ForEach(availableAssignees, id: \.uid) { user in
                    Button(user.displayName) {
                        let target = currentCard ?? card
                        Task { await window.assign(user, to: target, boardId: boardId) }
                    }
                }
            } label: {
                Text("Assign")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(availableAssignees.isEmpty)
            .help(availableAssignees.isEmpty ? "Everyone on this board is assigned" : "Assign someone to this card")
        }
    }

    // MARK: - Description UI

    @ViewBuilder
    private var descriptionContent: some View {
        let description = editor.draft.fields.description
        if isEditingDescription, !isReadOnly {
            TextEditor(text: $editor.draft.fields.description)
                .frame(minHeight: 120)
                .font(.body)
                .accessibilityIdentifier("card description")
        } else if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("No description")
                .foregroundStyle(.secondary)
        } else {
            // A tick is saved straight away, as in Deck's web page (#211).
            MarkdownView(text: description, onToggleTask: isReadOnly ? nil : { line in
                editor.toggleTask(atLine: line, with: appState)
            })
        }
    }

    // MARK: - Dates UI

    private var scheduleContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Deck before 1.18 has no start dates.
            if appState.supportsStartDates || card.startDate != nil {
                Toggle("Has a start date", isOn: $editor.hasStartDate)
                    .accessibilityIdentifier("has start date")
                if editor.hasStartDate {
                    DatePicker("Start", selection: $editor.startDate, displayedComponents: [.date, .hourAndMinute])
                }
            }
            Toggle("Has a due date", isOn: $editor.hasDueDate)
                .accessibilityIdentifier("has due date")
            if editor.hasDueDate {
                DatePicker("Due", selection: $editor.dueDate, displayedComponents: [.date, .hourAndMinute])
            }
            if !editor.draft.fields.datesAreInOrder {
                Label(CardEdits.datesOutOfOrderMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            Toggle("Done", isOn: $editor.draft.fields.isDone)
        }
    }

    // MARK: - Attachments UI

    private var attachmentsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isLoadingAttachments {
                HStack {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Loading attachments…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else if displayedAttachments.isEmpty {
                if let err = attachmentError {
                    Text(err)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                } else {
                    Text("No attachments")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(displayedAttachments) { attachment in
                    AttachmentRowView(
                        attachment: attachment,
                        onDownload: { downloadAttachment(attachment) },
                        onDelete: { pendingAttachmentDelete = attachment },
                        onRestore: { restoreAttachment(attachment) }
                    )
                }
            }
            HStack {
                Button {
                    showFileImporter = true
                } label: {
                    Label("Add File\u{2026}", systemImage: "paperclip")
                }
                .disabled(isUploadingAttachment)
                if isUploadingAttachment {
                    ProgressView()
                        .scaleEffect(0.7)
                }
            }
        }
    }

    /// What removing `attachment` does, which depends on how Deck stores it.
    private static func removalMessage(_ attachment: Attachment) -> String {
        let name = attachment.displayName
        if attachment.canBeRestored {
            return String(
                localized: """
                “\(name)” will be removed from this card. You can restore it here until the server clears deleted \
                items.
                """,
                comment: "Confirming removing an attachment Deck keeps; the file's name is in quotes."
            )
        }
        return String(
            localized: """
            “\(name)” will be removed from this card. This can't be undone, but the file stays in its owner's \
            Files.
            """,
            comment: "Confirming removing an attachment kept in someone's Files; the file's name is in quotes."
        )
    }

    private func deleteAttachment(_ attachment: Attachment) {
        Task {
            let deleted = await appState.deleteAttachment(
                boardId: boardId,
                stackId: card.stackId,
                cardId: card.id,
                attachmentId: attachment.id,
                type: attachment.type
            )
            guard deleted else { return }
            await MainActor.run {
                // Shown straight away: a restorable attachment stays, greyed out; another one goes.
                var list = displayedAttachments
                if attachment.canBeRestored, let idx = list.firstIndex(where: { $0.id == attachment.id }) {
                    list[idx].deletedAt = Int(Date().timeIntervalSince1970)
                } else {
                    list.removeAll { $0.id == attachment.id && $0.type == attachment.type }
                }
                attachments = list
            }
            await loadAttachments()
        }
    }

    private func restoreAttachment(_ attachment: Attachment) {
        Task {
            let restored = await appState.restoreAttachment(
                attachment,
                boardId: boardId,
                stackId: card.stackId,
                cardId: card.id
            )
            guard restored else { return }
            await MainActor.run {
                var list = displayedAttachments
                if let idx = list.firstIndex(where: { $0.id == attachment.id && $0.type == attachment.type }) {
                    list[idx].deletedAt = 0
                }
                attachments = list
            }
            await loadAttachments()
        }
    }

    private func loadAttachments() async {
        await MainActor.run {
            isLoadingAttachments = true
            attachmentError = nil
        }

        var loaded: [Attachment] = []

        // 1. Try full card fetch (may include attachments inline)
        let fullCard = await appState.getFullCard(boardId: boardId, stackId: card.stackId, cardId: card.id)
        // The server's copy is newer than the board's: show it in the fields the user hasn't changed yet.
        if let fullCard {
            await MainActor.run {
                editor.catchUp(with: fullCard)
            }
        }
        if let atts = fullCard?.attachments, !atts.isEmpty {
            loaded = atts
        }

        // 2. Dedicated attachments endpoint
        if loaded.isEmpty {
            loaded = await appState.getAttachments(boardId: boardId, stackId: card.stackId, cardId: card.id)
        }

        // 3. Fall back to card data already in stacks
        if loaded.isEmpty {
            loaded = (currentCard ?? card).attachments ?? []
        }

        await MainActor.run {
            if !loaded.isEmpty {
                attachments = loaded
            } else if let count = (currentCard ?? card).attachmentCount, count > 0 {
                attachmentError = String(localized: "Could not load \(count) attachments.")
            }
            isLoadingAttachments = false
        }
    }

    /// Uploads the chosen files one after another. Anything that isn't uploaded is reported by name (#214): a
    /// failed upload by `AppState.uploadAttachment`, files macOS won't let the app read and folders here.
    private func handleFileImport(result: Result<[URL], Error>) {
        let urls: [URL]
        switch result {
        case let .success(chosen):
            urls = chosen

        case let .failure(error):
            appState.reportFilesNotChosen(error)
            return
        }
        let fileURLs = urls.filter { !$0.hasDirectoryPath }
        appState.reportSkippedFolders(urls.filter(\.hasDirectoryPath).map(\.lastPathComponent))
        guard !fileURLs.isEmpty else { return }
        Task { @MainActor in
            isUploadingAttachment = true
            var unreadable: [String] = []
            for url in fileURLs {
                guard url.startAccessingSecurityScopedResource() else {
                    unreadable.append(url.lastPathComponent)
                    continue
                }
                defer { url.stopAccessingSecurityScopedResource() }
                if await appState.uploadAttachment(
                    boardId: boardId,
                    stackId: card.stackId,
                    cardId: card.id,
                    fileURL: url
                ) {
                    await loadAttachments()
                }
            }
            appState.reportUnreadableFiles(unreadable)
            isUploadingAttachment = false
        }
    }

    private func downloadAttachment(_ attachment: Attachment) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = attachment.displayName
        panel.allowedContentTypes = [.data]
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                // A failure goes to the banner, with the attachment's name.
                _ = await appState.downloadAttachment(
                    boardId: boardId,
                    stackId: card.stackId,
                    cardId: card.id,
                    attachment: attachment,
                    saveURL: url
                )
            }
        }
    }
}

// MARK: - Labels

extension CardDetailSheet {

    // MARK: - Labels UI

    private var labelsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !cardLabels.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    ForEach(cardLabels) { label in
                        LabelChip(label: label) {
                            let target = currentCard ?? card
                            Task { await window.setLabel(label.id, on: target, boardId: boardId, added: false) }
                        }
                    }
                }
            }
            Menu {
                ForEach(availableBoardLabels) { label in
                    Button {
                        let target = currentCard ?? card
                        Task { await window.setLabel(label.id, on: target, boardId: boardId, added: true) }
                    } label: {
                        Label(label.title, systemImage: "tag.fill")
                    }
                }
                if !availableBoardLabels.isEmpty {
                    Divider()
                }
                Button {
                    newLabelTitle = ""
                    newLabelColor = "31CC7C"
                    createLabelError = nil
                    showCreateLabel = true
                } label: {
                    Label("New Label\u{2026}", systemImage: "plus.circle")
                }
            } label: {
                Text("Add Label")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(board == nil)
        }
    }

    private var createLabelSheet: some View {
        LabelEditorSheet(
            title: $newLabelTitle,
            color: $newLabelColor,
            isCreating: $isCreatingLabel,
            error: createLabelError,
            onCreate: {
                isCreatingLabel = true
                createLabelError = nil
                Task { @MainActor in
                    defer { isCreatingLabel = false }
                    do {
                        let labelId = try await appState.createLabel(
                            boardId: boardId,
                            title: newLabelTitle,
                            color: newLabelColor
                        )
                        // If this fails the label still exists, so the sheet closes and the banner says why. Undoing
                        // takes the label off the card; it stays on the board (#213).
                        await window.setLabel(labelId, on: currentCard ?? card, boardId: boardId, added: true)
                        showCreateLabel = false
                        newLabelTitle = ""
                        newLabelColor = "31CC7C"
                    } catch {
                        createLabelError = error.localizedDescription
                    }
                }
            },
            onCancel: { showCreateLabel = false }
        )
    }
}

// MARK: - Attachment row

private struct AttachmentRowView: View {
    let attachment: Attachment
    var onDownload: () -> Void
    var onDelete: () -> Void
    var onRestore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: attachment.isDeleted ? "doc" : "doc.fill")
                .foregroundStyle(.secondary)
                .frame(width: 20, alignment: .center)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.displayName)
                    .font(.subheadline)
                    .lineLimit(1)
                    .foregroundStyle(attachment.isDeleted ? .secondary : .primary)
                if attachment.isDeleted {
                    Text("Removed")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if let size = attachment.formattedSize {
                    Text(size)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if attachment.isDeleted {
                Button("Restore", action: onRestore)
                    .buttonStyle(.link)
                    .help("Put the attachment back on the card")
                    .accessibilityLabel("Restore \(attachment.displayName)")
            } else {
                Button {
                    onDownload()
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .buttonStyle(.plain)
                .help("Download")
                .accessibilityLabel("Download \(attachment.displayName)")
                Button {
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
                .help("Remove attachment")
                .accessibilityLabel("Remove \(attachment.displayName)")
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(attachment.isDeleted ? 0.25 : 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - Label chip

private struct LabelChip: View {
    let label: DeckLabel
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Text(label.title)
                .font(.caption)
                .lineLimit(1)
            if onRemove != nil {
                Button {
                    onRemove?()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption2)
                        .symbolRenderingMode(.hierarchical)
                }
                .buttonStyle(.plain)
                .help("Remove this label from the card")
                .accessibilityLabel("Remove Label \(label.title)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .labelChip(hex: label.color)
    }
}

// MARK: - Quitting (#249)

/// Since macOS 15.4 SwiftUI refuses to quit, without a word, while a sheet or dialog with choices of its own is open,
/// unless it says otherwise. The card's sheet and its "Discard changes?" dialog leave quitting to
/// `ShuffleboardApplication`, which asks first only when there are unsaved changes. What the sheet shows over itself
/// (the conflict, a confirmation, the New Label sheet) still stops it, as before.
private extension View {
    @ViewBuilder
    func presentationLetsAppQuit() -> some View {
        if #available(macOS 15.4, *) {
            presentationPreventsAppTermination(false)
        } else {
            self
        }
    }

    @ViewBuilder
    func dialogLetsAppQuit() -> some View {
        if #available(macOS 15.4, *) {
            dialogPreventsAppTermination(false)
        } else {
            self
        }
    }
}

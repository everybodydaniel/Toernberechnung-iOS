import SwiftData
import SwiftUI
import AVFAudio

struct NautiPremiumChatOverlay: View {
    @Binding var mode: NautiDashboardMode
    @Bindable var viewModel: NautiChatViewModel

    let focusDismissTrigger: Int
    let onCollapse: () -> Void
    let onAction: (NautiActionDispatch) -> Void
    let onPayloadAction: (NautiChatPayload) -> Void
    let accessState: AIAccessState
    let refreshAvailability: @MainActor () async -> AIAccessState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @Environment(\.modelContext) private var modelContext
    @State private var editorError: String?

    @State private var searchText = ""
    @State private var renamingConversation: NautiConversation?
    @State private var renameDraft = ""
    @State private var deletingConversation: NautiConversation?

    var body: some View {
        Group {
            switch mode {
            case .dashboard:
                Color.clear
            case .chat:
                chatArea
                    .transition(panelTransition)
            case .history:
                historyArea
                    .transition(panelTransition)
            }
        }
        .sheet(item: $viewModel.crewspaceEditor) { request in
            crewspaceEditor(request)
                .presentationDetents([.large])
                .environment(\.locale, Locale(identifier: "de_DE"))
        }
        .animation(NautiDashboardGeometry.animation(reduceMotion: reduceMotion), value: mode)
        .onChange(of: mode) { _, mode in
            if mode != .chat { viewModel.speechInput.cancel() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { viewModel.speechInput.cancel() }
        }
        .onDisappear { viewModel.speechInput.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notice in
            guard let type = notice.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  type == AVAudioSession.InterruptionType.began.rawValue else { return }
            interruptSpeech()
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { notice in
            guard let reason = notice.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                    || reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue else { return }
            interruptSpeech()
        }
        .alert("Chat umbenennen", isPresented: renameAlertPresented) {
            TextField("Titel", text: $renameDraft)
            Button("Abbrechen", role: .cancel) {
                renamingConversation = nil
            }
            Button("Speichern") {
                guard let conversation = renamingConversation else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                    _ = viewModel.renameConversation(conversation.id, title: renameDraft)
                }
                renamingConversation = nil
            }
            .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: {
            Text("Der Titel wird nur lokal auf diesem Gerät gespeichert.")
        }
        .alert("Chat löschen?", isPresented: deleteAlertPresented) {
            Button("Abbrechen", role: .cancel) {
                deletingConversation = nil
            }
            Button("Löschen", role: .destructive) {
                guard let conversation = deletingConversation else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                    viewModel.deleteConversation(conversation.id)
                }
                deletingConversation = nil
            }
        } message: {
            Text("Der Verlauf wird dauerhaft von diesem Gerät entfernt.")
        }
    }

    private var panelTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .move(edge: mode == .history ? .leading : .trailing))
    }

    private var chatArea: some View {
        VStack(spacing: 0) {
            collapseHandle
            chatHeader
            Divider().opacity(0.16)
            transcript
            Divider().opacity(0.12)
            MessageInputView(
                draft: $viewModel.draft,
                speech: viewModel.speechInput,
                canSend: viewModel.canSend,
                isSending: viewModel.isSending,
                focusDismissTrigger: focusDismissTrigger,
                onSend: send,
                onStop: viewModel.cancelCurrentInference,
                onSpeechToggle: toggleSpeech
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NautiInlineChat")
    }

    private var chatHeader: some View {
        HStack(spacing: 10) {
            iconButton("clock.arrow.circlepath", label: "Chat-Historie öffnen") {
                mode = .history
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.activeConversation.title)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                if viewModel.isSending {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Nauti arbeitet")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Lokale KI")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 4)

            iconButton("square.and.pencil", label: "Neuer Chat") {
                _ = viewModel.createConversation()
            }

            iconButton("chevron.down", label: "Nauti Chat einklappen", action: onCollapse)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var historyArea: some View {
        VStack(spacing: 0) {
            collapseHandle

            HStack(spacing: 10) {
                iconButton("chevron.left", label: "Zum Chat") {
                    mode = .chat
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("Verlauf")
                        .font(.system(size: 17, weight: .bold))
                    Text("\(viewModel.conversations.count) Unterhaltungen")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if viewModel.isSending {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Nauti arbeitet")
                }

                iconButton("square.and.pencil", label: "Neuer Chat") {
                    _ = viewModel.createConversation()
                    mode = .chat
                }

                iconButton("chevron.down", label: "Nauti Chat einklappen", action: onCollapse)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            searchField
                .padding(.horizontal, 14)
                .padding(.bottom, 10)

            Divider().opacity(0.16)

            NautiHistoryList(
                conversations: filteredConversations,
                activeConversationID: viewModel.activeConversationID,
                onSelect: { conversationID in
                    viewModel.selectConversation(conversationID)
                    mode = .chat
                },
                onTogglePin: { conversation in
                    viewModel.togglePin(conversation.id)
                },
                onRename: beginRename,
                onDelete: { deletingConversation = $0 }
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("NautiInlineHistory")
    }

    private var collapseHandle: some View {
        Capsule()
            .fill(Color.primary.opacity(0.24))
            .frame(width: 38, height: 4)
            .frame(maxWidth: .infinity)
            .frame(height: 18)
            .contentShape(Rectangle())
            .onTapGesture(perform: onCollapse)
            .gesture(collapseGesture)
            .accessibilityIdentifier("NautiInlineDragHandle")
            .accessibilityLabel("Nauti einklappen")
            .accessibilityAddTraits(.isButton)
    }

    private var collapseGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onEnded { value in
                guard value.translation.height > 44
                        || value.predictedEndTranslation.height > 120 else { return }
                onCollapse()
            }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Chats suchen", text: $searchText)
                .textFieldStyle(.plain)
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suche löschen")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 0.8)
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    if let warning = viewModel.persistenceWarning {
                        localHistoryWarning(warning)
                    }

                    if !accessState.canUseAssistant {
                        NautiAccessNotice(
                            state: accessState,
                            onRetryAvailability: {
                                Task { await refreshAvailability() }
                            }
                        )
                    }

                    ForEach(viewModel.messages) { message in
                        NautiMessageBubble(message: message, onPayloadAction: onPayloadAction)
                            .id(message.id)
                    }

                    if viewModel.isGeneratingActiveConversation {
                        NautiTypingBubble()
                            .id("typing")
                    }

                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: viewModel.messages.count) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.isGeneratingActiveConversation) { _, _ in
                scrollToBottom(proxy)
            }
            .onChange(of: viewModel.activeConversationID) { _, _ in
                Task { @MainActor in
                    await Task.yield()
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    private var filteredConversations: [NautiConversation] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return viewModel.sortedConversations }
        return viewModel.sortedConversations.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.messages.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }
    }

    private var renameAlertPresented: Binding<Bool> {
        Binding(
            get: { renamingConversation != nil },
            set: { if !$0 { renamingConversation = nil } }
        )
    }

    private var deleteAlertPresented: Binding<Bool> {
        Binding(
            get: { deletingConversation != nil },
            set: { if !$0 { deletingConversation = nil } }
        )
    }

    private func beginRename(_ conversation: NautiConversation) {
        renameDraft = conversation.title
        renamingConversation = conversation
    }

    @ViewBuilder
    private func crewspaceEditor(_ request: NautiCrewspaceEditorRequest) -> some View {
        switch request.kind {
        case .crewMember:
            NavigationStack {
                ScrollView {
                    CrewMemberForm { name in
                        viewModel.appendAssistantMessage("\(name) wurde zur Crew hinzugefügt und ist an Bord.", conversationID: request.conversationID)
                        viewModel.crewspaceEditor = nil
                    }
                    .padding(16)
                }
                .background(Color.appBackground)
                .navigationTitle("Crewmitglied hinzufügen")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { viewModel.crewspaceEditor = nil }
                    }
                }
            }
        case .event:
            eventEditor(request)
        }
    }

    private func eventEditor(_ request: NautiCrewspaceEditorRequest) -> some View {
        var editor = CrewEventEditor(initialDate: .now) { draft in
            let record = CrewEventRecord(
                title: draft.title, startsAt: draft.startsAt, endsAt: draft.endsAt,
                location: draft.location, notes: draft.notes, category: draft.category.rawValue,
                isAllDay: draft.isAllDay, attendees: draft.attendees
            )
            modelContext.insert(record)
            do {
                try modelContext.save()
                viewModel.appendAssistantMessage("Der Termin „\(draft.title)“ wurde im Crewspace gespeichert.", conversationID: request.conversationID)
                viewModel.crewspaceEditor = nil
            } catch {
                modelContext.delete(record)
                editorError = "Der Termin konnte nicht gespeichert werden. Bitte versuche es erneut."
            }
        }
        editor.dismissAfterSave = false
        return editor.alert("Speichern fehlgeschlagen", isPresented: Binding(
            get: { editorError != nil }, set: { if !$0 { editorError = nil } }
        )) {
            Button("OK") { editorError = nil }
        } message: {
            Text(editorError ?? "")
        }
    }

    private func send() {
        guard viewModel.canSend else { return }
        Task {
            if let dispatch = await viewModel.sendCurrentDraft(refreshAvailability: refreshAvailability) {
                onAction(dispatch)
            }
        }
    }

    private func toggleSpeech() {
        Task {
            switch viewModel.speechInput.state {
            case .idle: await viewModel.startSpeechInput()
            case .preparing: viewModel.speechInput.cancel()
            case .recording: await viewModel.speechInput.stop()
            case .finalizing: break
            }
        }
    }

    private func interruptSpeech() {
        guard viewModel.speechInput.isActive else { return }
        viewModel.speechInput.cancel()
        viewModel.speechInput.errorMessage = NautiSpeechInputError.audioInterrupted.localizedDescription
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.22)) {
            proxy.scrollTo("bottom", anchor: .bottom)
        }
    }

    private func iconButton(
        _ systemName: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func localHistoryWarning(_ warning: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(warning)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                viewModel.clearPersistenceWarning()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Hinweis schließen")
        }
        .padding(.vertical, 8)
    }
}

private struct NautiHistoryList: View {
    let conversations: [NautiConversation]
    let activeConversationID: UUID
    let onSelect: (UUID) -> Void
    let onTogglePin: (NautiConversation) -> Void
    let onRename: (NautiConversation) -> Void
    let onDelete: (NautiConversation) -> Void

    var body: some View {
        Group {
            if conversations.isEmpty {
                ContentUnavailableView(
                    "Keine Chats gefunden",
                    systemImage: "bubble.left.and.text.bubble.right",
                    description: Text("Passe deine Suche an oder beginne einen neuen Chat.")
                )
            } else {
                List {
                    ForEach(conversations) { conversation in
                        conversationRow(conversation)
                            .listRowBackground(
                                conversation.id == activeConversationID
                                    ? Color.primary.opacity(0.08)
                                    : Color.clear
                            )
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    onTogglePin(conversation)
                                } label: {
                                    Label(
                                        conversation.isPinned ? "Lösen" : "Anpinnen",
                                        systemImage: conversation.isPinned ? "pin.slash" : "pin"
                                    )
                                }
                                .tint(.blue)
                            }

                            .contextMenu {
                                Button {
                                    onTogglePin(conversation)
                                } label: {
                                    Label(
                                        conversation.isPinned ? "Nicht mehr anpinnen" : "Anpinnen",
                                        systemImage: conversation.isPinned ? "pin.slash" : "pin"
                                    )
                                }
                                Button {
                                    onRename(conversation)
                                } label: {
                                    Label("Umbenennen", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    onDelete(conversation)
                                } label: {
                                    Label("Löschen", systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
    }

    private func conversationRow(_ conversation: NautiConversation) -> some View {
        Button {
            onSelect(conversation.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bubble.left")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(conversation.id == activeConversationID ? Color.cyan : .secondary)
                    .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 4) {
                    Text(conversation.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text(relativeUpdatedAt(conversation.updatedAt))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)

                if conversation.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.cyan)
                        .accessibilityLabel("Angepinnt")
                }
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("NautiConversation-\(conversation.id.uuidString)")
    }

    private func relativeUpdatedAt(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

private struct MessageInputView: View {
    @Binding var draft: String
    @Bindable var speech: NautiSpeechInputController

    let canSend: Bool
    let isSending: Bool
    let focusDismissTrigger: Int
    let onSend: () -> Void
    let onStop: () -> Void
    let onSpeechToggle: () -> Void

    @FocusState private var inputFocused: Bool

    var body: some View {
        VStack(spacing: 7) {
            HStack(alignment: .bottom, spacing: 7) {
                TextField("Nachricht", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .submitLabel(.send)
                    .onSubmit(send)
                    .disabled(isSending || speech.isActive)
                    .accessibilityIdentifier("NautiMessageDraft")
                    .padding(.leading, 13)
                    .padding(.vertical, 10)

                if isSending {
                    Button(action: onStop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.red, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Nauti-Antwort stoppen")
                    .padding(.trailing, 4)
                    .padding(.bottom, 4)
                } else {
                    Button {
                        inputFocused = false
                        onSpeechToggle()
                    } label: {
                        Image(systemName: speech.isActive ? "stop.fill" : "mic.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(speech.isActive ? Color.red : Color.appPrimary)
                            .frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .disabled(speech.state == .finalizing)
                    .accessibilityLabel(speech.isActive ? "Spracheingabe stoppen" : "Spracheingabe starten")
                    .accessibilityIdentifier("NautiSpeechButton")
                    .padding(.bottom, 4)
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(sendEnabled ? Color.cyan : Color.secondary.opacity(0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!sendEnabled)
                    .accessibilityLabel("Senden")
                    .accessibilityIdentifier("NautiSendButton")
                    .padding(.trailing, 4)
                    .padding(.bottom, 4)
                }
            }
            .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        inputFocused ? Color.appPrimary.opacity(0.85) : Color.primary.opacity(0.12),
                        lineWidth: inputFocused ? 1.3 : 0.8
                    )
            }
            if speech.isActive {
                HStack(spacing: 7) {
                    if speech.state == .recording {
                        Image(systemName: "waveform").foregroundStyle(.red)
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text(speechStatus).font(.caption)
                    if case let .downloading(progress?) = speech.preparation, speech.state == .preparing {
                        Text(progress, format: .percent.precision(.fractionLength(0))).font(.caption)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("NautiSpeechStatus")
            }
            if let error = speech.errorMessage {
                HStack(alignment: .top, spacing: 8) {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("NautiSpeechError")
                    Button("Schließen") { speech.clearError() }.font(.caption)
                }
            }
        }
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .onChange(of: focusDismissTrigger) { _, _ in
            inputFocused = false
        }
        .onDisappear {
            inputFocused = false
        }
    }

    private var sendEnabled: Bool {
        canSend && !isSending && !speech.isActive
    }

    private var speechStatus: String {
        switch speech.state {
        case .idle: return ""
        case .preparing: return speech.preparation.message
        case .recording: return "Sprachaufnahme läuft …"
        case .finalizing: return "Letzte Wörter werden verarbeitet …"
        }
    }

    private func send() {
        guard sendEnabled else { return }
        onSend()
        // Die Tipp-Erkennung zum Schließen der Tastatur erfasst auch diesen Button.
        // Den Eingabefokus erneut setzen, damit Senden die Tastatur nicht schließt.
        inputFocused = true
    }

}

import Foundation
import Observation

@MainActor
@Observable
final class NautiChatViewModel {
    private static let maximumVisibleMessages = 100
    private static let maximumGeneratedTitleLength = 48

    private(set) var conversations: [NautiConversation]
    private(set) var activeConversationID: UUID
    private(set) var generatingConversationID: UUID?
    private(set) var didLoadHistory = false

    var crewspaceEditor: NautiCrewspaceEditorRequest?

    var isSending = false
    let speechInput: NautiSpeechInputController
    var errorMessage: String?
    var persistenceWarning: String?

    @ObservationIgnored
    private let inferenceClient: any LocalAIInferenceClient
    @ObservationIgnored
    private let repository: any NautiConversationRepository
    @ObservationIgnored
    private var persistenceTask: Task<Void, Never>?
    @ObservationIgnored
    private var sendingOperationID: UUID?
    @ObservationIgnored
    private var resourceCleanupTask: Task<Void, Never>?

    init(
        inferenceClient: any LocalAIInferenceClient = LocalAIInferenceManager.shared,
        repository: any NautiConversationRepository = FileNautiConversationRepository.shared,
        speechClient: (any NautiSpeechInputClient)? = nil
    ) {
        let initialConversation = NautiConversation()
        self.conversations = [initialConversation]
        self.activeConversationID = initialConversation.id
        self.inferenceClient = inferenceClient
        self.repository = repository
        self.speechInput = NautiSpeechInputController(client: speechClient)
    }

    var sortedConversations: [NautiConversation] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned
            }
            if lhs.updatedAt != rhs.updatedAt {
                return lhs.updatedAt > rhs.updatedAt
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    var activeConversation: NautiConversation {
        conversations.first(where: { $0.id == activeConversationID })
            ?? conversations.first
            ?? NautiConversation()
    }

    var messages: [NautiChatMessage] {
        activeConversation.messages
    }

    var draft: String {
        get { activeConversation.draft }
        set {
            updateConversation(activeConversationID) { conversation in
                conversation.draft = newValue
            }
            schedulePersistence()
        }
    }

    var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSending && !speechInput.isActive
    }

    func startSpeechInput() async {
        guard !isSending, !speechInput.isActive else { return }
        let conversationID = activeConversationID
        let existingDraft = draft
        speechInput.onTranscript = { [weak self] transcript in
            guard let self else { return }
            self.updateConversation(conversationID) {
                $0.draft = NautiSpeechDraft.appending(transcript, to: existingDraft)
            }
            self.schedulePersistence()
        }
        await speechInput.start()
    }

    var isGeneratingActiveConversation: Bool {
        generatingConversationID == activeConversationID
    }

    func loadHistory() async {
        guard !didLoadHistory else { return }
        didLoadHistory = true

        do {
            let stored = try await repository.load()
            guard !stored.isEmpty else {
                await persistImmediately()
                return
            }

            conversations = stored.map(Self.sanitizedConversation)
            activeConversationID = sortedConversations.first?.id ?? conversations[0].id
        } catch {
            persistenceWarning = error.localizedDescription
            await persistImmediately()
        }
    }

    @discardableResult
    func createConversation() -> UUID {
        speechInput.cancel()
        let conversation = NautiConversation()
        conversations.append(conversation)
        activeConversationID = conversation.id
        errorMessage = nil
        schedulePersistence()
        return conversation.id
    }

    func selectConversation(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        if activeConversationID != id { speechInput.cancel() }
        activeConversationID = id
        errorMessage = nil
    }

    func togglePin(_ id: UUID) {
        updateConversation(id) { conversation in
            conversation.isPinned.toggle()
            conversation.updatedAt = .now
        }
        schedulePersistence()
    }

    @discardableResult
    func renameConversation(_ id: UUID, title: String) -> Bool {
        let normalized = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }

        updateConversation(id) { conversation in
            conversation.title = String(normalized.prefix(80))
            conversation.hasCustomTitle = true
            conversation.updatedAt = .now
        }
        schedulePersistence()
        return true
    }

    func deleteConversation(_ id: UUID) {
        if activeConversationID == id { speechInput.cancel() }
        if generatingConversationID == id {
            cancelCurrentInference()
        }

        conversations.removeAll { $0.id == id }
        if conversations.isEmpty {
            let replacement = NautiConversation()
            conversations = [replacement]
            activeConversationID = replacement.id
        } else if activeConversationID == id {
            activeConversationID = sortedConversations[0].id
        }
        schedulePersistence()
    }

    func sendCurrentDraft(
        refreshAvailability: (@MainActor () async -> AIAccessState)? = nil
    ) async -> NautiActionDispatch? {
        guard !speechInput.isActive, !Task.isCancelled else { return nil }
        let conversationID = activeConversationID

        let userText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !userText.isEmpty, !isSending else { return nil }

        let operationID = UUID()
        sendingOperationID = operationID
        isSending = true
        generatingConversationID = conversationID
        defer {
            // Ein abgebrochener Vorgang darf einen inzwischen gestarteten
            // Sendevorgang weder freigeben noch dessen Ladeanzeige entfernen.
            if sendingOperationID == operationID {
                sendingOperationID = nil
                isSending = false
                generatingConversationID = nil
            }
        }

        errorMessage = nil
        updateConversation(conversationID) { conversation in
            conversation.draft = ""
        }
        appendMessage(
            NautiChatMessage(role: .user, text: userText),
            conversationID: conversationID
        )
        if let kind = NautiDeterministicIntentRouter.crewspaceEditor(in: userText) {
            crewspaceEditor = NautiCrewspaceEditorRequest(conversationID: conversationID, kind: kind)
            appendAssistantMessage(
                kind == .crewMember
                    ? "Trage die Daten des Crewmitglieds im Formular ein. Mit Hinzufügen kommt es an Bord."
                    : "Trage deinen Termin im Formular ein und bestätige mit Termin hinzufügen.",
                conversationID: conversationID
            )
            return nil
        }

        let request = NautiInferenceRequest(
            messages: messages(in: conversationID).map {
                NautiConversationMessage(
                    role: $0.role == .user ? .user : .assistant,
                    text: $0.text
                )
            }
        )

        // Deterministische nautische Kommandos (Törnplanung, Wetter, Gezeiten, Wasserstand, Warnungen)
        if let deterministicResult = NautiDeterministicIntentRouter.route(request) {
            appendMessage(
                NautiChatMessage(role: .assistant, text: deterministicResult.text),
                conversationID: conversationID
            )
            guard let action = deterministicResult.action else { return nil }
            return NautiActionDispatch(conversationID: conversationID, action: action)
        }

        return await withTaskCancellationHandler {
            let accessState: AIAccessState
            if let refreshAvailability {
                accessState = await refreshAvailability()
            } else {
                switch await inferenceClient.availability() {
                case .available: accessState = .available
                case .unavailable(let reason): accessState = .unavailable(reason)
                }
            }
            guard isCurrentSend(operationID) else { return nil }

            guard accessState == .available else {
                appendMessage(
                    NautiChatMessage(
                        role: .assistant,
                        text: accessState.noticeMessage ?? "Nauti ist momentan nicht verfügbar."
                    ),
                    conversationID: conversationID
                )
                return nil
            }

            // Ein verspäteter Abbruch des vorigen Vorgangs muss vor der
            // nächsten Modellanfrage abgearbeitet sein.
            await resourceCleanupTask?.value
            guard isCurrentSend(operationID) else { return nil }

            do {
                let result = try await inferenceClient.infer(request)
                guard isCurrentSend(operationID) else { return nil }
                appendMessage(
                    NautiChatMessage(role: .assistant, text: result.text),
                    conversationID: conversationID
                )
                guard let action = result.action else { return nil }
                return NautiActionDispatch(conversationID: conversationID, action: action)
            } catch LocalAIInferenceError.cancelled {
                return nil
            } catch is CancellationError {
                return nil
            } catch {
                guard isCurrentSend(operationID) else { return nil }
                let message = Self.userFacingErrorMessage(for: error)
                errorMessage = message
                appendMessage(
                    NautiChatMessage(role: .assistant, text: message),
                    conversationID: conversationID
                )
                return nil
            }
        } onCancel: { [weak self] in
            Task { @MainActor in
                guard self?.sendingOperationID == operationID else { return }
                self?.cancelCurrentInference()
            }
        }
    }

    func cancelCurrentInference() {
        sendingOperationID = nil
        isSending = false
        generatingConversationID = nil
        let previousCleanup = resourceCleanupTask
        let inferenceClient = inferenceClient
        resourceCleanupTask = Task {
            await previousCleanup?.value
            await inferenceClient.cancelCurrentInference()
        }
    }

    func releaseResources() {
        sendingOperationID = nil
        isSending = false
        generatingConversationID = nil
        persistenceTask?.cancel()
        let previousCleanup = resourceCleanupTask
        let inferenceClient = inferenceClient
        resourceCleanupTask = Task {
            await previousCleanup?.value
            await inferenceClient.releaseResources()
        }
        Task { await persistImmediately() }
    }

    private func isCurrentSend(_ operationID: UUID) -> Bool {
        sendingOperationID == operationID && !Task.isCancelled
    }

    func appendAssistantMessage(
        _ text: String,
        payload: NautiChatPayload? = nil,
        conversationID: UUID? = nil
    ) {
        appendMessage(
            NautiChatMessage(role: .assistant, text: text, payload: payload),
            conversationID: conversationID ?? activeConversationID
        )
    }

    func replaceLastAssistantMessage(
        matching oldText: String,
        with newText: String,
        payload: NautiChatPayload? = nil,
        conversationID: UUID? = nil
    ) {
        let conversationID = conversationID ?? activeConversationID
        guard let conversationIndex = index(of: conversationID),
              let messageIndex = conversations[conversationIndex].messages.lastIndex(where: {
                  $0.role == .assistant && $0.text == oldText
              }) else {
            appendAssistantMessage(newText, payload: payload, conversationID: conversationID)
            return
        }

        conversations[conversationIndex].messages[messageIndex] = NautiChatMessage(
            role: .assistant,
            text: newText,
            payload: payload
        )
        conversations[conversationIndex].updatedAt = .now
        schedulePersistence()
    }

    func clearPersistenceWarning() {
        persistenceWarning = nil
    }

    func persistImmediately() async {
        persistenceTask?.cancel()
        let snapshot = conversations
        do {
            try await repository.save(snapshot)
        } catch {
            persistenceWarning = "Die Chat-Historie konnte nicht gespeichert werden: \(error.localizedDescription)"
        }
    }

    private func appendMessage(_ message: NautiChatMessage, conversationID: UUID) {
        guard let conversationIndex = index(of: conversationID) else { return }
        let hadUserMessage = conversations[conversationIndex].messages.contains { $0.role == .user }

        conversations[conversationIndex].messages.append(message)
        if message.role == .user,
           !hadUserMessage,
           !conversations[conversationIndex].hasCustomTitle {
            conversations[conversationIndex].title = Self.generatedTitle(from: message.text)
        }

        if conversations[conversationIndex].messages.count > Self.maximumVisibleMessages {
            let welcome = conversations[conversationIndex].messages.first
            let latest = Array(
                conversations[conversationIndex].messages.suffix(Self.maximumVisibleMessages - 1)
            )
            conversations[conversationIndex].messages = welcome.map { [$0] + latest } ?? latest
        }
        conversations[conversationIndex].updatedAt = .now
        schedulePersistence()
    }

    private func messages(in conversationID: UUID) -> [NautiChatMessage] {
        conversations.first(where: { $0.id == conversationID })?.messages ?? []
    }

    private func updateConversation(
        _ id: UUID,
        mutation: (inout NautiConversation) -> Void
    ) {
        guard let conversationIndex = index(of: id) else { return }
        mutation(&conversations[conversationIndex])
    }

    private func index(of id: UUID) -> Int? {
        conversations.firstIndex(where: { $0.id == id })
    }

    private func schedulePersistence() {
        persistenceTask?.cancel()
        let snapshot = conversations
        let repository = self.repository

        persistenceTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(250))
                try Task.checkCancellation()
                try await repository.save(snapshot)
            } catch is CancellationError {
                return
            } catch {
                self?.persistenceWarning = "Die Chat-Historie konnte nicht gespeichert werden: \(error.localizedDescription)"
            }
        }
    }

    private static func generatedTitle(from text: String) -> String {
        let singleLine = text
            .split(whereSeparator: \Character.isWhitespace)
            .joined(separator: " ")
        guard !singleLine.isEmpty else { return NautiConversation.defaultTitle }

        guard singleLine.count > maximumGeneratedTitleLength else { return singleLine }
        let prefix = String(singleLine.prefix(maximumGeneratedTitleLength - 1))
        return "\(prefix)…"
    }

    private static func sanitizedConversation(_ conversation: NautiConversation) -> NautiConversation {
        var conversation = conversation
        if conversation.messages.isEmpty {
            conversation.messages = [.welcome]
        } else if conversation.messages.count > maximumVisibleMessages {
            let first = conversation.messages.first
            conversation.messages = first.map {
                [$0] + Array(conversation.messages.suffix(maximumVisibleMessages - 1))
            } ?? Array(conversation.messages.suffix(maximumVisibleMessages))
        }
        if conversation.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            conversation.title = NautiConversation.defaultTitle
        }
        return conversation
    }

    private static func userFacingErrorMessage(for error: Error) -> String {
        if let localized = (error as? LocalizedError)?.errorDescription, !localized.isEmpty {
            return localized
        }
        return "Nauti konnte lokal keine Antwort erzeugen. Versuche es erneut."
    }
}

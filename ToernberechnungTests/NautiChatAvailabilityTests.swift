import XCTest
@testable import Toernberechnung

final class NautiChatAvailabilityTests: XCTestCase {
    @MainActor
    func testInjectedAvailabilityShowsTheSpecificUnavailableReason() async {
        let reasons: [LocalAIUnavailableReason] = [
            .requiresIOS26, .deviceNotEligible, .appleIntelligenceNotEnabled,
            .modelNotReady, .unsupportedGerman
        ]
        for reason in reasons {
            let client = ControlledChatInferenceClient(availability: .unavailable(reason))
            let model = makeModel(client)
            model.draft = "Erzähl mir einen Witz."

            let dispatch = await model.sendCurrentDraft()

            XCTAssertNil(dispatch)
            XCTAssertEqual(model.messages.last?.text, reason.message)
            XCTAssertFalse(model.isSending)
            XCTAssertNil(model.generatingConversationID)
            let calls = await client.inferenceCallCount
            XCTAssertEqual(calls, 0)
        }
    }

    @MainActor
    func testFreshAvailabilityUpdatesTheBannerAndAllowsTheNextReadyRequest() async {
        let client = ControlledChatInferenceClient(availability: .unavailable(.appleIntelligenceNotEnabled))
        let access = AIAccessController(inferenceClient: client)
        let model = makeModel(client)
        model.draft = "Wie geht es dir?"

        _ = await model.sendCurrentDraft(refreshAvailability: { await access.refresh() })

        XCTAssertEqual(access.state, .unavailable(.appleIntelligenceNotEnabled))
        XCTAssertEqual(model.messages.last?.text, access.state.noticeMessage)
        await client.setAvailability(.available)
        model.draft = "Erzähl mir einen Witz."

        _ = await model.sendCurrentDraft(refreshAvailability: { await access.refresh() })

        XCTAssertEqual(access.state, .available)
        XCTAssertEqual(model.messages.last?.text, "Hallo! Wie kann ich dir helfen?")
        let calls = await client.inferenceCallCount
        XCTAssertEqual(calls, 1)
    }

    @MainActor
    func testFreshAvailabilityDetectsWhenPreviouslyReadyModelBecomesUnavailable() async {
        let client = ControlledChatInferenceClient()
        let access = AIAccessController(inferenceClient: client)
        await access.refresh()
        XCTAssertEqual(access.state, .available)
        await client.setAvailability(.unavailable(.modelNotReady))
        let model = makeModel(client)
        model.draft = "Was ist dein Lieblingsbuch?"

        _ = await model.sendCurrentDraft(refreshAvailability: { await access.refresh() })

        XCTAssertEqual(access.state, .unavailable(.modelNotReady))
        XCTAssertEqual(model.messages.last?.text, LocalAIUnavailableReason.modelNotReady.message)
        let calls = await client.inferenceCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testLockedAccessUsesItsOwnNoticeWithoutCallingTheModel() async {
        let client = ControlledChatInferenceClient()
        let access = AIAccessController(inferenceClient: client)
        access.hasSubscriptionAccess = false
        let model = makeModel(client)
        model.draft = "Erzähl mir einen Witz."

        _ = await model.sendCurrentDraft(refreshAvailability: { await access.refresh() })

        XCTAssertEqual(access.state, .locked)
        XCTAssertEqual(model.messages.last?.text, AIAccessState.locked.noticeMessage)
        let calls = await client.inferenceCallCount
        XCTAssertEqual(calls, 0)
    }

    @MainActor
    func testDeterministicCommandsWorkBeforeCheckingModelAvailability() async {
        let client = ControlledChatInferenceClient(availability: .unavailable(.modelNotReady))
        let model = makeModel(client)
        model.draft = "Zeige das Wetter für Juist."

        let dispatch = await model.sendCurrentDraft()

        XCTAssertNotNil(dispatch)
        XCTAssertEqual(dispatch?.action.harbourID, "juist_harbor")
        let availabilityCalls = await client.availabilityCallCount
        let inferenceCalls = await client.inferenceCallCount
        XCTAssertEqual(availabilityCalls, 0)
        XCTAssertEqual(inferenceCalls, 0)
        XCTAssertFalse(model.isSending)
    }

    @MainActor
    func testAvailabilityCheckAlreadyLocksSendingAndPreservesDuplicateDraft() async {
        let availabilityStarted = expectation(description: "availability started")
        let client = ControlledChatInferenceClient(
            blockAvailability: true,
            availabilityEvents: [availabilityStarted]
        )
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let firstSend = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [availabilityStarted], timeout: 5)
        XCTAssertTrue(model.isSending)
        XCTAssertTrue(model.isGeneratingActiveConversation)
        model.draft = "Noch eine Frage."

        let duplicateDispatch = await model.sendCurrentDraft()

        XCTAssertNil(duplicateDispatch)
        XCTAssertEqual(model.draft, "Noch eine Frage.")
        XCTAssertEqual(model.messages.filter { $0.role == .user }.count, 1)
        await client.finishAvailability(.available)
        _ = await firstSend.value
        let availabilityCalls = await client.availabilityCallCount
        let inferenceCalls = await client.inferenceCallCount
        XCTAssertEqual(availabilityCalls, 1)
        XCTAssertEqual(inferenceCalls, 1)
        XCTAssertFalse(model.isSending)
    }

    @MainActor
    func testCancelDuringAvailabilityDoesNotStartTheModel() async {
        let availabilityStarted = expectation(description: "availability started")
        let client = ControlledChatInferenceClient(
            blockAvailability: true,
            availabilityEvents: [availabilityStarted]
        )
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let send = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [availabilityStarted], timeout: 5)

        model.cancelCurrentInference()
        XCTAssertFalse(model.isSending)
        XCTAssertNil(model.generatingConversationID)
        await client.finishAvailability(.available)
        let dispatch = await send.value

        XCTAssertNil(dispatch)
        XCTAssertEqual(model.messages.last?.role, .user)
        XCTAssertNil(model.errorMessage)
        let inferenceCalls = await client.inferenceCallCount
        XCTAssertEqual(inferenceCalls, 0)
    }

    @MainActor
    func testCallerCancellationDuringAvailabilityCancelsTheSendImmediately() async {
        let availabilityStarted = expectation(description: "availability started")
        let cancellationReceived = expectation(description: "client cancellation received")
        let client = ControlledChatInferenceClient(
            blockAvailability: true,
            availabilityEvents: [availabilityStarted],
            cancellationEvent: cancellationReceived
        )
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let send = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [availabilityStarted], timeout: 5)

        send.cancel()
        await fulfillment(of: [cancellationReceived], timeout: 5)
        XCTAssertFalse(model.isSending)
        await client.finishAvailability(.available)
        let dispatch = await send.value

        XCTAssertNil(dispatch)
        XCTAssertEqual(model.messages.last?.role, .user)
        let inferenceCalls = await client.inferenceCallCount
        XCTAssertEqual(inferenceCalls, 0)
    }

    @MainActor
    func testLateReplyAndActionFromCancelledSendCannotClearOrMutateNewSend() async {
        let firstInference = expectation(description: "first inference started")
        let secondInference = expectation(description: "second inference started")
        let client = ControlledChatInferenceClient(
            blockInference: true,
            inferenceEvents: [firstInference, secondInference]
        )
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let firstSend = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [firstInference], timeout: 5)
        model.cancelCurrentInference()
        model.draft = "Erzähl mir einen Witz."
        let secondSend = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [secondInference], timeout: 5)

        await client.finishInference(.success(NautiInferenceResult(
            text: "Veraltete Antwort",
            action: NautiAppAction(kind: .openNavigation)
        )))
        let staleDispatch = await firstSend.value

        XCTAssertNil(staleDispatch)
        XCTAssertTrue(model.isSending)
        XCTAssertTrue(model.isGeneratingActiveConversation)
        XCTAssertFalse(model.messages.contains { $0.text == "Veraltete Antwort" })
        await client.finishInference(.success(NautiInferenceResult(text: "Aktuelle Antwort", action: nil)))
        _ = await secondSend.value
        XCTAssertFalse(model.isSending)
        XCTAssertEqual(model.messages.last?.text, "Aktuelle Antwort")
    }

    @MainActor
    func testLateErrorAfterCancelDoesNotAppendAnErrorMessage() async {
        let inferenceStarted = expectation(description: "inference started")
        let client = ControlledChatInferenceClient(blockInference: true, inferenceEvents: [inferenceStarted])
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let send = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [inferenceStarted], timeout: 5)

        model.cancelCurrentInference()
        await client.finishInference(.failure(.generationFailed))
        _ = await send.value

        XCTAssertEqual(model.messages.last?.role, .user)
        XCTAssertNil(model.errorMessage)
    }

    @MainActor
    func testReleaseResourcesDiscardsAnyAwaitingModelReply() async {
        let inferenceStarted = expectation(description: "inference started")
        let client = ControlledChatInferenceClient(blockInference: true, inferenceEvents: [inferenceStarted])
        let model = makeModel(client)
        model.draft = "Hallo Nauti!"
        let send = Task { await model.sendCurrentDraft() }
        await fulfillment(of: [inferenceStarted], timeout: 5)

        model.releaseResources()
        await client.finishInference(.success(NautiInferenceResult(
            text: "Veraltete Antwort",
            action: NautiAppAction(kind: .openNavigation)
        )))
        let dispatch = await send.value

        XCTAssertNil(dispatch)
        XCTAssertFalse(model.isSending)
        XCTAssertNil(model.generatingConversationID)
        XCTAssertEqual(model.messages.last?.role, .user)
    }

    @MainActor
    private func makeModel(_ client: ControlledChatInferenceClient) -> NautiChatViewModel {
        NautiChatViewModel(inferenceClient: client, repository: MemoryNautiConversationRepository())
    }
}

// Absichtlich unabhängig von Task-Abbrüchen: verspätete Modellantworten müssen
// auch dann unschädlich bleiben, wenn ein Modellclient den Abbruch ignoriert.
private actor ControlledChatInferenceClient: LocalAIInferenceClient {
    private var availabilityValue: LocalAIAvailability
    private let blockAvailability: Bool
    private let blockInference: Bool
    private let availabilityEvents: [XCTestExpectation]
    private let inferenceEvents: [XCTestExpectation]
    private let cancellationEvent: XCTestExpectation?
    private var availabilityContinuations: [CheckedContinuation<LocalAIAvailability, Never>] = []
    private var inferenceContinuations: [CheckedContinuation<NautiInferenceResult, Error>] = []
    private(set) var availabilityCallCount = 0
    private(set) var inferenceCallCount = 0

    init(
        availability: LocalAIAvailability = .available,
        blockAvailability: Bool = false,
        blockInference: Bool = false,
        availabilityEvents: [XCTestExpectation] = [],
        inferenceEvents: [XCTestExpectation] = [],
        cancellationEvent: XCTestExpectation? = nil
    ) {
        availabilityValue = availability
        self.blockAvailability = blockAvailability
        self.blockInference = blockInference
        self.availabilityEvents = availabilityEvents
        self.inferenceEvents = inferenceEvents
        self.cancellationEvent = cancellationEvent
    }

    func availability() async -> LocalAIAvailability {
        availabilityCallCount += 1
        if !blockAvailability {
            signal(availabilityEvents, callCount: availabilityCallCount)
            return availabilityValue
        }
        return await withCheckedContinuation { continuation in
            availabilityContinuations.append(continuation)
            signal(availabilityEvents, callCount: availabilityCallCount)
        }
    }

    func infer(_ request: NautiInferenceRequest) async throws -> NautiInferenceResult {
        inferenceCallCount += 1
        if !blockInference {
            signal(inferenceEvents, callCount: inferenceCallCount)
            return NautiInferenceResult(text: "Hallo! Wie kann ich dir helfen?", action: nil)
        }
        return try await withCheckedThrowingContinuation { continuation in
            inferenceContinuations.append(continuation)
            signal(inferenceEvents, callCount: inferenceCallCount)
        }
    }

    func setAvailability(_ value: LocalAIAvailability) {
        availabilityValue = value
    }

    func finishAvailability(_ value: LocalAIAvailability) {
        guard !availabilityContinuations.isEmpty else { return }
        availabilityContinuations.removeFirst().resume(returning: value)
    }

    func finishInference(_ result: Result<NautiInferenceResult, LocalAIInferenceError>) {
        guard !inferenceContinuations.isEmpty else { return }
        let continuation = inferenceContinuations.removeFirst()
        switch result {
        case .success(let value): continuation.resume(returning: value)
        case .failure(let error): continuation.resume(throwing: error)
        }
    }

    func cancelCurrentInference() async {
        cancellationEvent?.fulfill()
    }

    func releaseResources() async { }

    private func signal(_ events: [XCTestExpectation], callCount: Int) {
        if events.indices.contains(callCount - 1) { events[callCount - 1].fulfill() }
    }
}

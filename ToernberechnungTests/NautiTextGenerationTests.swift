import FoundationModels
import XCTest
@testable import Toernberechnung

final class NautiTextGenerationTests: XCTestCase {
    func testGeneralConversationUsesNaturalPromptWithoutNauticalContext() {
        let request = request("Erzähl mir einen Witz.")
        let prompt = NautiPromptBuilder.prompt(for: request, mode: .generalConversation)
        let instructions = NautiSystemPrompt.instructions(for: .generalConversation)
        XCTAssertTrue(instructions.contains("Smalltalk"))
        XCTAssertTrue(instructions.contains("kreativen Textaufgaben"))
        XCTAssertTrue(prompt.contains("Antworte natürlich"))
        XCTAssertFalse(prompt.contains("Verfügbare Häfen"))
        XCTAssertFalse(instructions.contains("Wattenmeer"))
        XCTAssertFalse(instructions.contains("Seemannschaft"))
        XCTAssertFalse(instructions.contains("60–120"))
    }

    func testNauticalKnowledgeKeepsSafetyGuidanceAndActionPromptKeepsHarbours() {
        let instructions = NautiSystemPrompt.instructions(for: .nauticalKnowledge)
        XCTAssertTrue(instructions.contains("Wattenmeer"))
        XCTAssertTrue(instructions.contains("Seemannschaft"))
        XCTAssertTrue(instructions.contains("BSH"))
        XCTAssertTrue(instructions.contains("Du führst hier keine App-Aktionen aus"))
        let prompt = NautiPromptBuilder.prompt(for: request("Plane einen Törn."), mode: .appAction)
        XCTAssertTrue(prompt.contains("Verfügbare Häfen"))
        XCTAssertTrue(prompt.contains("Emden Hafen"))
        XCTAssertFalse(NautiPromptBuilder.prompt(for: request("Hallo"), mode: nil).contains("Verfügbare Häfen"))
    }

    func testPromptPreservesFullRetainedHistoryAndLatestQuestion() {
        let oldMessages = (0..<6).flatMap { index in
            [message(.user, "Frage \(index) " + String(repeating: "u", count: 160)),
             message(.assistant, "Antwort \(index) " + String(repeating: "a", count: 160))]
        }
        let latest = "Meine vollständige Frage " + String(repeating: "z", count: 2_500)
        let request = NautiInferenceRequest(messages: oldMessages + [message(.user, latest)])
        let prompt = NautiPromptBuilder.prompt(for: request, mode: .generalConversation)
        for item in request.messages { XCTAssertTrue(prompt.contains(item.text)) }
    }

    func testBudgetRemovesOldestWholeRoundAndRetainsRecentReference() async throws {
        let oldUser = message(.user, String(repeating: "o", count: 100))
        let oldReply = message(.assistant, String(repeating: "a", count: 100))
        let recentUser = message(.user, "Mein Boot.")
        let recentReply = message(.assistant, "Eine Yacht")
        let latest = message(.user, String(repeating: "n", count: 100))
        let request = NautiInferenceRequest(messages: [message(.assistant, "Moin"), oldUser, oldReply, recentUser, recentReply, latest])
        let prepared = try await NautiContextBudget.prepare(request, fixedTokens: 100, contextSize: 1_076) {
            $0.messages.reduce(0) { $0 + $1.text.count }
        }
        XCTAssertEqual(prepared.messages, [recentUser, recentReply, latest])
        XCTAssertEqual(prepared.requestedAt, request.requestedAt)
    }

    func testBudgetIncludesInstructionsResponseAndSafetyReserveAtBoundary() async throws {
        let request = request("Aktuelle Frage")
        let required = 100 + NautiContextBudget.responseTokens + NautiContextBudget.reserveTokens + 200
        let atBoundary = try await NautiContextBudget.prepare(request, fixedTokens: 100, contextSize: required) { _ in 200 }
        XCTAssertEqual(atBoundary, request)
        do {
            _ = try await NautiContextBudget.prepare(request, fixedTokens: 100, contextSize: required - 1) { _ in 200 }
            XCTFail("Auch eine Überschreitung um ein Token muss erkannt werden.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .contextTooLarge) }
    }

    func testClassifierBudgetLeavesSmallerResponseRoomWithoutChangingAnswerBudget() async throws {
        let request = request("Eine Frage")
        _ = try await NautiContextBudget.prepare(request, fixedTokens: 0, contextSize: 900,
                                                maximumResponseTokens: NautiContextBudget.classifierResponseTokens) { _ in 500 }
        do {
            _ = try await NautiContextBudget.prepare(request, fixedTokens: 0, contextSize: 900) { _ in 500 }
            XCTFail("Die Textantwort benötigt weiterhin Platz für 600 Tokens.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .contextTooLarge) }
    }

    func testOversizedLatestQuestionFailsWithoutTruncation() async {
        let latest = String(repeating: "x", count: 8_000)
        let request = request(latest)
        do {
            _ = try await NautiContextBudget.prepare(request, fixedTokens: 100, contextSize: 4_096) { candidate in
                XCTAssertEqual(candidate.messages.last?.text, latest)
                return NautiContextBudget.estimatedTokenCount(latest)
            }
            XCTFail("Die aktuelle Frage darf nicht still gekürzt werden.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .contextTooLarge) }
    }

    func testLegacyEstimateRoundsUpEveryTwoCharacters() {
        XCTAssertEqual(NautiContextBudget.estimatedTokenCount(""), 0)
        XCTAssertEqual(NautiContextBudget.estimatedTokenCount("a"), 1)
        XCTAssertEqual(NautiContextBudget.estimatedTokenCount("ab"), 1)
        XCTAssertEqual(NautiContextBudget.estimatedTokenCount("abc"), 2)
        XCTAssertEqual(NautiContextBudget.estimatedTokenCount("ä😀b"), 2)
    }

    func testEachClassificationSelectsItsGenerationPath() async throws {
        for mode in [NautiGenerationMode.generalConversation, .nauticalKnowledge, .appAction] {
            let runner = ScriptedNautiGeneration(classifications: [.success(mode)])
            _ = try await runner.pipeline.infer(request("Plane morgen einen Törn von Emden nach Juist."))
            let calls = await runner.generationCalls
            XCTAssertEqual(calls.map(\.mode), [mode])
        }
    }

    func testConversationCreativeAndQuotedCommandsCannotBecomeModelGeneratedActions() async throws {
        for text in ["Erstelle eine Geschichte über einen Termin.", "Erstelle ein Bild von einem Segelboot im Regen.",
                     "Erkläre den Befehl \"Öffne die Navigation\".", "Öffne bitte nicht das Wetter.",
                     "Ich mag Regen.", "Ich habe morgen einen Termin.", "Wind macht mich glücklich.",
                     "Wie entsteht Regen?", "Ich würde gern einmal nach Juist fahren."] {
            let runner = ScriptedNautiGeneration(classifications: [.success(.appAction)])
            _ = try await runner.pipeline.infer(request(text))
            let calls = await runner.generationCalls
            XCTAssertEqual(calls.map(\.mode), [.generalConversation], text)
        }
    }

    func testUncertainClassifierFallsBackToGeneralText() async throws {
        let runner = ScriptedNautiGeneration(classifications: [.failure(.generationFailed)])
        _ = try await runner.pipeline.infer(request("Wie geht es dir?"))
        let calls = await runner.generationCalls
        XCTAssertEqual(calls.map(\.mode), [.generalConversation])
    }

    func testClassifierControlAndModelRejectionErrorsNeverStartAnswerGeneration() async {
        for error in [LocalAIInferenceError.cancelled, .busy, .guardrailViolation, .refusal, .assetsUnavailable,
                      .unsupportedLanguage, .timedOut, .unsupportedCapability] {
            let runner = ScriptedNautiGeneration(classifications: [.failure(error)])
            do {
                _ = try await runner.pipeline.infer(request("Hallo"))
                XCTFail("Der Klassifizierungsfehler muss weitergegeben werden.")
            } catch let actual { XCTAssertEqual(actual as? LocalAIInferenceError, error) }
            let calls = await runner.generationCalls
            XCTAssertTrue(calls.isEmpty)
        }
    }

    func testActionSchemaFailureFallsBackToGeneralConversation() async throws {
        let runner = ScriptedNautiGeneration(classifications: [.success(.appAction)],
                                            results: [.failure(.generationFailed), .success(Self.answer)])
        _ = try await runner.pipeline.infer(request("Plane morgen einen Törn von Emden nach Juist."))
        let calls = await runner.generationCalls
        XCTAssertEqual(calls.map(\.mode), [.appAction, .generalConversation])
    }

    func testActionControlAndModelRejectionErrorsNeverFallBack() async {
        for error in [LocalAIInferenceError.cancelled, .busy, .guardrailViolation, .refusal, .assetsUnavailable,
                      .unsupportedLanguage, .timedOut, .unsupportedCapability] {
            let runner = ScriptedNautiGeneration(classifications: [.success(.appAction)], results: [.failure(error)])
            do {
                _ = try await runner.pipeline.infer(request("Plane morgen einen Törn von Emden nach Juist."))
                XCTFail("Der Aktionsfehler muss weitergegeben werden.")
            } catch let actual { XCTAssertEqual(actual as? LocalAIInferenceError, error) }
            let calls = await runner.generationCalls
            XCTAssertEqual(calls.map(\.mode), [.appAction])
        }
    }

    func testContextOverflowRetriesOnceWithoutHistoryAndWithoutTextFallback() async throws {
        let runner = ScriptedNautiGeneration(classifications: [.success(.appAction), .success(.appAction)],
                                            results: [.failure(.contextTooLarge), .success(Self.answer)])
        let request = requestWithHistory("Plane morgen einen Törn von Emden nach Juist.")
        _ = try await runner.pipeline.infer(request)
        let calls = await runner.generationCalls
        XCTAssertEqual(calls.map(\.mode), [.appAction, .appAction])
        XCTAssertEqual(calls.map(\.request), [request, request.withoutHistory()])
        let classifications = await runner.classificationRequests
        XCTAssertEqual(classifications, [request, request.withoutHistory()])
    }

    func testClassifierOverflowRetriesFreshBeforeGeneratingAnswer() async throws {
        let runner = ScriptedNautiGeneration(classifications: [.failure(.contextTooLarge), .success(.generalConversation)])
        let request = requestWithHistory("Und wie geht es weiter?")
        _ = try await runner.pipeline.infer(request)
        let calls = await runner.generationCalls
        XCTAssertEqual(calls.map(\.request), [request.withoutHistory()])
    }

    func testRepeatedContextOverflowStopsAfterOneRetry() async {
        let runner = ScriptedNautiGeneration(classifications: [.success(.generalConversation), .success(.generalConversation)],
                                            results: [.failure(.contextTooLarge), .failure(.contextTooLarge)])
        do {
            _ = try await runner.pipeline.infer(requestWithHistory("Weiter bitte"))
            XCTFail("Zwei Kontextüberläufe dürfen keine weitere Generierung auslösen.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .contextTooLarge) }
        let calls = await runner.generationCalls
        XCTAssertEqual(calls.count, 2)
    }

    func testManagerPropagatesCallerCancellationAndReleasesResources() async {
        let backend = CancellationTrackingBackend()
        let manager = LocalAIInferenceManager(backend: backend)
        let task = Task { try await manager.infer(request("Hallo")) }
        await backend.waitUntilStarted()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Der Abbruch des Aufrufers muss den Modellauftrag abbrechen.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .cancelled) }
        let releaseCount = await backend.releaseCount
        XCTAssertEqual(releaseCount, 1)
    }

    func testCompletedCancellationAllowsImmediateResendAndKeepsNewOperationBusy() async throws {
        let backend = ResendTrackingBackend()
        let manager = LocalAIInferenceManager(backend: backend)
        let first = Task { try await manager.infer(request("Erste Frage")) }
        await backend.waitUntilStarted(1)
        await manager.cancelCurrentInference()
        let second = Task { try await manager.infer(request("Zweite Frage")) }
        await backend.waitUntilStarted(2)
        _ = await first.result
        do {
            _ = try await manager.infer(request("Dritte Frage"))
            XCTFail("Eine alte Aufgabe darf den neuen aktiven Auftrag nicht löschen.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .busy) }
        await manager.cancelCurrentInference()
        do {
            _ = try await second.value
            XCTFail("Auch der neue Auftrag muss abgebrochen werden können.")
        } catch { XCTAssertEqual(error as? LocalAIInferenceError, .cancelled) }
        let releaseCount = await backend.releaseCount
        XCTAssertEqual(releaseCount, 2)
    }

    func testFlattenedActionSchemaFitsLegacyBudgetForCommonRequests() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models benötigt iOS 26.") }
        for text in ["Speichere die Route.", "Plane morgen um 10 Uhr einen Törn von Emden nach Juist."] {
            let inputTokens = try FoundationModelsBackend.estimatedActionInputTokenCount(for: request(text))
            XCTAssertLessThanOrEqual(inputTokens + NautiContextBudget.responseTokens + NautiContextBudget.reserveTokens, 4_096)
        }
    }

    func testFlattenedTripSchemaPreservesRouteDatesFlagsAndValidation() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models benötigt iOS 26.") }
        var generated = GeneratedNautiIntent(kind: .planTrip, text: "Ich bereite den Törn vor.",
                                             startHarbour: .emdenHafen, destinationHarbour: .juistHafen,
                                             intermediateStops: [.norderneyHafen, .norderneyHafen, .emdenHafen],
                                             departureAt: "2026-09-30T10:00:00+02:00", harbour: nil,
                                             targetDate: nil, saveTrip: true, openNavigation: true)
        let result = try FoundationModelsBackend.map(generated)
        XCTAssertEqual(result.action?.kind, .planTrip)
        XCTAssertEqual(result.action?.startHarbourID, "emden_harbor")
        XCTAssertEqual(result.action?.destinationHarbourID, "juist_harbor")
        XCTAssertEqual(result.action?.intermediateStopIDs, ["norderney_harbor"])
        XCTAssertEqual(result.action?.departureAt, generated.departureAt)
        XCTAssertEqual(result.action?.saveTrip, true)
        XCTAssertEqual(result.action?.openNavigation, true)
        generated.destinationHarbour = nil
        XCTAssertNil(try FoundationModelsBackend.map(generated).action)
    }

    func testFlattenedDataAndTextResponsesKeepExistingBehavior() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models benötigt iOS 26.") }
        var generated = GeneratedNautiIntent(kind: .getTideSummary, text: "Ich lade die Gezeiten.",
                                             startHarbour: nil, destinationHarbour: nil, intermediateStops: [],
                                             departureAt: nil, harbour: .juistHafen, targetDate: "2026-09-30",
                                             saveTrip: false, openNavigation: false)
        let result = try FoundationModelsBackend.map(generated)
        XCTAssertEqual(result.action?.kind, .getTideSummary)
        XCTAssertEqual(result.action?.harbourID, "juist_harbor")
        XCTAssertEqual(result.action?.targetDate, "2026-09-30")
        for kind in [GeneratedNautiResponseKind.answer, .clarification] {
            generated.kind = kind
            let textResult = try FoundationModelsBackend.map(generated)
            XCTAssertEqual(textResult.text, generated.text)
            XCTAssertNil(textResult.action)
        }
    }

    func testLegacyGenerationErrorsKeepControlAndRefusalDistinct() throws {
        guard #available(iOS 26.0, *) else { throw XCTSkip("Foundation Models benötigt iOS 26.") }
        let context = LanguageModelSession.GenerationError.Context(debugDescription: "Test")
        let cases: [(Error, LocalAIInferenceError)] = [
            (LanguageModelSession.GenerationError.exceededContextWindowSize(context), .contextTooLarge),
            (LanguageModelSession.GenerationError.assetsUnavailable(context), .assetsUnavailable),
            (LanguageModelSession.GenerationError.concurrentRequests(context), .busy),
            (LanguageModelSession.GenerationError.guardrailViolation(context), .guardrailViolation),
            (LanguageModelSession.GenerationError.refusal(.init(transcriptEntries: []), context), .refusal),
            (LanguageModelSession.GenerationError.unsupportedLanguageOrLocale(context), .unsupportedLanguage),
            (LanguageModelSession.GenerationError.decodingFailure(context), .generationFailed),
            (CancellationError(), .cancelled)
        ]
        for (underlying, expected) in cases { XCTAssertEqual(FoundationModelsBackend.mapError(underlying), expected) }
    }

    func testIOS27GenerationErrorsKeepControlAndRefusalDistinct() throws {
        guard #available(iOS 27.0, *) else { throw XCTSkip("Neue Fehlertypen benötigen iOS 27.") }
        let cases: [(Error, LocalAIInferenceError)] = [
            (LanguageModelError.contextSizeExceeded(.init(contextSize: 4_096, tokenCount: 4_200, debugDescription: "Test")), .contextTooLarge),
            (LanguageModelError.guardrailViolation(.init(debugDescription: "Test")), .guardrailViolation),
            (LanguageModelError.refusal(.init(explanation: "Test", debugDescription: "Test")), .refusal),
            (LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "Test")), .busy),
            (LanguageModelError.timeout(.init(debugDescription: "Test")), .timedOut),
            (LanguageModelError.unsupportedGenerationGuide(.init(schemaName: nil, debugDescription: "Test")), .generationFailed),
            (SystemLanguageModel.Error.assetsUnavailable(.init(debugDescription: "Test")), .assetsUnavailable),
            (LanguageModelSession.Error.concurrentRequests, .busy)
        ]
        for (underlying, expected) in cases { XCTAssertEqual(FoundationModelsBackend.mapError(underlying), expected) }
    }

    private static let answer = NautiInferenceResult(text: "Eine lokale Antwort.", action: nil)

    private func request(_ text: String) -> NautiInferenceRequest {
        NautiInferenceRequest(messages: [message(.user, text)])
    }

    private func requestWithHistory(_ text: String) -> NautiInferenceRequest {
        NautiInferenceRequest(messages: [message(.user, "Mein Boot heißt Alma."),
                                         message(.assistant, "Das merke ich mir für dieses Gespräch."), message(.user, text)])
    }

    private func message(_ role: NautiConversationMessage.Role, _ text: String) -> NautiConversationMessage {
        NautiConversationMessage(role: role, text: text)
    }
}

private actor ScriptedNautiGeneration {
    struct Call: Equatable, Sendable {
        let request: NautiInferenceRequest
        let mode: NautiGenerationMode
    }
    var classifications: [Result<NautiGenerationMode, LocalAIInferenceError>]
    var results: [Result<NautiInferenceResult, LocalAIInferenceError>]
    private(set) var classificationRequests: [NautiInferenceRequest] = []
    private(set) var generationCalls: [Call] = []

    init(classifications: [Result<NautiGenerationMode, LocalAIInferenceError>],
         results: [Result<NautiInferenceResult, LocalAIInferenceError>] = []) {
        self.classifications = classifications
        self.results = results
    }

    nonisolated var pipeline: NautiGenerationPipeline {
        NautiGenerationPipeline(classify: { try await self.classify($0) }, generate: { try await self.generate($0, mode: $1) })
    }

    private func classify(_ request: NautiInferenceRequest) throws -> NautiGenerationMode {
        classificationRequests.append(request)
        return try classifications.removeFirst().get()
    }

    private func generate(_ request: NautiInferenceRequest, mode: NautiGenerationMode) throws -> NautiInferenceResult {
        generationCalls.append(Call(request: request, mode: mode))
        if results.isEmpty { return NautiInferenceResult(text: "Eine lokale Antwort.", action: nil) }
        return try results.removeFirst().get()
    }
}

private actor CancellationTrackingBackend: LocalAIModelBackend {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private(set) var releaseCount = 0

    func availability() async -> LocalAIAvailability { .available }

    func infer(_ request: NautiInferenceRequest) async throws -> NautiInferenceResult {
        started = true
        startWaiter?.resume()
        startWaiter = nil
        try await Task.sleep(for: .seconds(20))
        return NautiInferenceResult(text: "Zu spät", action: nil)
    }

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { startWaiter = $0 } }
    }

    func releaseResources() async { releaseCount += 1 }
}

private actor ResendTrackingBackend: LocalAIModelBackend {
    private var started = 0
    private var waiters: [Int: CheckedContinuation<Void, Never>] = [:]
    private(set) var releaseCount = 0

    func availability() async -> LocalAIAvailability { .available }

    func infer(_ request: NautiInferenceRequest) async throws -> NautiInferenceResult {
        started += 1
        waiters.removeValue(forKey: started)?.resume()
        try await Task.sleep(for: .seconds(20))
        return NautiInferenceResult(text: "Zu spät", action: nil)
    }

    func waitUntilStarted(_ count: Int) async {
        if started < count { await withCheckedContinuation { waiters[count] = $0 } }
    }

    func releaseResources() async { releaseCount += 1 }
}

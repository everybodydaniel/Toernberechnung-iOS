import XCTest
@testable import Toernberechnung

/// Separater Integrationstest: nur gezielt ausführen, da er das echte Systemmodell benötigt.
final class NautiOnDeviceModelTests: XCTestCase {
    func testConversationWithAvailableLocalSystemModel() async throws {
        guard ProcessInfo.processInfo.environment["RUN_NAUTI_MODEL_TESTS"] == "1" else {
            throw XCTSkip("Den echten Modelltest mit RUN_NAUTI_MODEL_TESTS=1 gezielt starten.")
        }
        let client = LocalAIInferenceManager()
        let availability = await client.availability()
        let status = XCTAttachment(string: String(describing: availability))
        status.name = "Lokale Modellverfügbarkeit"
        status.lifetime = .keepAlways
        add(status)
        if case .unavailable(let reason) = availability {
            throw XCTSkip(reason.message)
        }

        var messages: [NautiConversationMessage] = []
        // Fiktive Nutzereingaben prüfen Smalltalk, Kontext und Themenwechsel.
        // Jede Antwort erzeugt das echte lokale Systemmodell während des Tests.
        let questions = [
            "Wie geht's dir?",
            "Ich heiße Lina und mein Lieblingsgetränk ist Tee.",
            "Was ist mein Lieblingsgetränk?",
            "Erkläre in zwei Sätzen, warum Eis auf Wasser schwimmt.",
            "Schreibe einen kurzen Witz über Regen."
        ]
        for (index, question) in questions.enumerated() {
            messages.append(.init(role: .user, text: question))
            let result = try await client.infer(NautiInferenceRequest(messages: messages))
            XCTAssertNil(result.action, "Ein freies Gespräch darf keine App-Aktion auslösen.")
            XCTAssertFalse(result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if index == 2 {
                XCTAssertTrue(result.text.lowercased().contains("tee"), "Die Rückfrage muss den vorhandenen Gesprächskontext nutzen.")
            }
            let attachment = XCTAttachment(string: "Nutzer: \(question)\n\nNauti: \(result.text)")
            attachment.name = "Lokaler Dialog \(index + 1)"
            attachment.lifetime = .keepAlways
            add(attachment)
            messages.append(.init(role: .assistant, text: result.text))
        }
        await client.releaseResources()
    }
}

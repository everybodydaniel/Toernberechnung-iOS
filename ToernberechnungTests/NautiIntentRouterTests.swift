import XCTest
@testable import Toernberechnung

final class NautiIntentRouterTests: XCTestCase {
    func testSmalltalkAndIncidentalAppWordsStayInConversation() {
        let texts = [
            "Ich mag Regen",
            "Wind macht mich glücklich",
            "Mein Termin war heute anstrengend",
            "Ich habe gestern einen Törn geplant",
            "Warnungen machen mir Angst",
            "Wetter auf Juist ist wunderschön",
            "Wetter auf Juist kann faszinierend sein",
            "Wind auf Juist weht anders",
            "Wie ist dein Tag bei Regen?",
            "Wie ist die Stimmung bei Wind?",
            "Ich möchte über einen Termin reden, den ich planen muss.",
            "Wie geht es dir?",
            "Regen", "Wind", "Termin", "Wetter",
            "Ich plane ein neues Konzept für meinen Windschutz"
        ]

        for text in texts {
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.crewspaceEditor(in: text), text)
        }
    }

    func testCreativeTasksCannotBecomeActionsEvenWithNauticalVocabulary() {
        let texts = [
            "Erstelle eine Geschichte über einen Termin",
            "Schreibe eine Geschichte: Plane einen Törn von Emden nach Juist",
            "Erstelle ein Bild von einem Segelboot im Regen",
            "Zeige mir ein Bild von den Gezeiten auf Juist",
            "Erzähle einen Witz über ein Crewmitglied",
            "Plane eine Wettergeschichte für Juist morgen",
            "Schreibe ein Gedicht über nautische Warnungen",
            "Zeige mir einen Text über Regen",
            "Zeige mir einen Text über Warnungen",
            "Übersetze Wetter auf Juist ins Englische",
            "Fasse die Warnungen zusammen"
        ]

        for text in texts {
            XCTAssertFalse(NautiDeterministicIntentRouter.allowsAppActions(in: text), text)
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.crewspaceEditor(in: text), text)
        }
    }

    func testQuotedCommandsCannotDispatchActions() {
        let texts = [
            "„Öffne den Wetterbereich für Juist“",
            "\"Plane einen Törn von Emden nach Juist\" klingt unhöflich",
            "Jemand schrieb 'Erstelle einen Termin'",
            "Formuliere den Befehl Öffne die Warnungen freundlicher",
            "Was hältst du von «Füge ein Crewmitglied hinzu»?"
        ]

        for text in texts {
            XCTAssertFalse(NautiDeterministicIntentRouter.allowsAppActions(in: text), text)
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.crewspaceEditor(in: text), text)
        }
        XCTAssertTrue(NautiDeterministicIntentRouter.allowsAppActions(in: "Erkläre den Begriff „Tidenhub“"))
    }

    func testExplicitNegationPreventsEveryActionPath() {
        for text in [
            "Öffne den Wetterbereich für Juist nicht",
            "Plane keinen Törn von Emden nach Norderney",
            "Zeige keine nautischen Warnungen",
            "Ich möchte keinen Termin planen",
            "Crewmitglied nicht hinzufügen"
        ] {
            XCTAssertFalse(NautiDeterministicIntentRouter.allowsAppActions(in: text), text)
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.crewspaceEditor(in: text), text)
        }
    }

    func testDirectCommandsAndConcreteQuestionsRemainAvailable() {
        let cases: [(String, NautiActionKind)] = [
            ("Kannst du mir das Wetter auf Juist zeigen?", .getWeatherSummary),
            ("Du sollst das Wetter für Juist anzeigen", .getWeatherSummary),
            ("Wie stark wird der Wind auf Juist morgen?", .getWeatherSummary),
            ("Wie sieht das Wetter morgen auf Juist aus?", .getWeatherSummary),
            ("Wie hoch ist der Wasserstand in Emden?", .getWaterLevelSummary),
            ("Regnet es morgen auf Juist?", .getWeatherSummary),
            ("Wann ist Hochwasser in Norderney?", .getTideSummary),
            ("Wasserstand in Emden", .getWaterLevelSummary),
            ("Nauti, öffne bitte den Gezeitenbereich für Juist", .showTides),
            ("Ich möchte einen Törn von Emden nach Norderney planen", .planTrip),
            ("Gibt es aktuelle Warnungen auf See?", .getWarningsSummary),
            ("Zeige mir die Seefahrer-Nachrichten", .showWarnings)
        ]

        for (text, kind) in cases {
            XCTAssertEqual(route(text)?.action?.kind, kind, text)
        }
        XCTAssertEqual(NautiDeterministicIntentRouter.crewspaceEditor(in: "Ich möchte ein Termin planen"), .event)
        XCTAssertEqual(NautiDeterministicIntentRouter.crewspaceEditor(in: "Füge ein Crewmitglied an Bord hinzu"), .crewMember)
        XCTAssertEqual(NautiDeterministicIntentRouter.crewspaceEditor(in: "Kannst du einen Termin für morgen anlegen?"), .event)
    }

    func testAdviceAndQuestionsAboutCommandsReachTheModel() {
        for text in [
            "Wie plane ich einen Törn im Wattenmeer?",
            "Wie ist das Wetter entstanden?",
            "Erkläre mir die Gezeiten auf Juist",
            "Ich möchte wissen, wie ich einen Termin planen kann"
        ] {
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.crewspaceEditor(in: text), text)
        }
    }

    func testGeneralKnowledgeNeverReusesPreviousDataLocation() {
        let questions = [
            "Wie hoch ist die Temperatur der Sonne?",
            "Wie wird Regen gebildet?",
            "Wie ist dein Tag bei Regen?",
            "Zeige mir die Temperatur der Sonne",
            "Welche Warnungen gibt Swift aus?",
            "Zeige mir die Warnungen in Xcode"
        ]
        let previousDataRequest: [NautiConversationMessage] = [
            .init(role: .user, text: "Zeig mir das Wetter von Juist morgen"),
            .init(role: .assistant, text: "Ich lade das Wetter für Juist.")
        ]

        for text in questions {
            XCTAssertNil(route(text), text)
            XCTAssertNil(NautiDeterministicIntentRouter.route(NautiInferenceRequest(
                messages: previousDataRequest + [.init(role: .user, text: text)]
            )), text)
        }
    }

    func testDataFollowUpKeepsLocationAndDateWithoutCapturingSmalltalk() {
        let requestedAt = AppDateFormatters.berlinCalendar.date(from: DateComponents(
            year: 2026, month: 9, day: 30, hour: 12
        ))!
        let history: [NautiConversationMessage] = [
            .init(role: .user, text: "Zeig mir das Wetter von Juist morgen"),
            .init(role: .assistant, text: "Ich lade das Wetter für Juist.")
        ]
        let followUp = NautiInferenceRequest(
            messages: history + [.init(role: .user, text: "Du sollst die Gezeiten anzeigen")],
            requestedAt: requestedAt
        )
        let result = NautiDeterministicIntentRouter.route(followUp)

        XCTAssertEqual(result?.action?.kind, .getTideSummary)
        XCTAssertEqual(result?.action?.harbourID, "juist_harbor")
        XCTAssertEqual(result?.action?.targetDate, "2026-10-01")
        XCTAssertNil(NautiDeterministicIntentRouter.route(NautiInferenceRequest(
            messages: history + [.init(role: .user, text: "Ich mag Regen")],
            requestedAt: requestedAt
        )))

        let newRequest = NautiInferenceRequest(
            messages: history + [.init(role: .user, text: "Wasserstand in Emden heute")],
            requestedAt: requestedAt
        )
        XCTAssertEqual(NautiDeterministicIntentRouter.route(newRequest)?.action?.harbourID, "emden_harbor")
        XCTAssertEqual(NautiDeterministicIntentRouter.route(newRequest)?.action?.targetDate, "2026-09-30")
    }

    func testMissingLocationAsksForClarificationForActualDataRequest() {
        let result = route("Zeig mir das Wetter morgen")
        XCTAssertNotNil(result)
        XCTAssertNil(result?.action)
        XCTAssertTrue(result?.text.contains("welche Insel") == true)
    }

    func testModelActionGateRequiresPositiveCurrentActionIntent() {
        for text in [
            "Ich mag Regen", "Wie geht es dir?", "Mein Termin war anstrengend",
            "Wetter auf Juist kann faszinierend sein", "Ich plane heute einen Törn",
            "Wie hoch ist die Temperatur der Sonne?", "Wie wird Regen gebildet?",
            "Erkläre mir die Gezeiten", "Erstelle eine Geschichte über einen Termin",
            "Erstelle ein Bild von einem Segelboot im Regen", "Öffne die Navigation nicht"
        ] {
            XCTAssertFalse(modelActionsAllowed(text), text)
        }

        for text in [
            "Plane einen Törn von Emden nach Juist", "Plane einen Törn",
            "Zeig mir das Wetter auf Juist morgen", "Wie hoch ist der Wasserstand in Emden?",
            "Gezeiten für Norderney heute", "Gibt es aktuelle Warnungen auf See?",
            "Ich möchte ein Termin planen", "Füge ein Crewmitglied an Bord hinzu",
            "Speichere diese Route", "Speichere den Törn", "Ich möchte meinen Törn speichern",
            "Öffne die Navigation", "Kannst du GPS starten?"
        ] {
            XCTAssertTrue(modelActionsAllowed(text), text)
        }
    }

    func testModelActionGateAcceptsRepliesToAnOpenActionClarification() {
        let history: [NautiConversationMessage] = [
            .init(role: .user, text: "Plane einen Törn"),
            .init(role: .assistant, text: "Von welchem Hafen möchtest du starten?")
        ]
        XCTAssertTrue(modelActionsAllowed("Emden", history: history))
        XCTAssertTrue(modelActionsAllowed("Ich starte in Emden", history: history))
        XCTAssertTrue(modelActionsAllowed("Von Emden nach Juist", history: history))

        let continuedHistory = history + [
            .init(role: .user, text: "Emden"),
            .init(role: .assistant, text: "Welchen Zielhafen soll ich einplanen?"),
            .init(role: .user, text: "Juist"),
            .init(role: .assistant, text: "An welchem Tag und um wie viel Uhr möchtest du starten?")
        ]
        XCTAssertTrue(modelActionsAllowed("Morgen um 12 Uhr", history: continuedHistory))
        XCTAssertTrue(modelActionsAllowed("Freitag", history: continuedHistory))
        XCTAssertFalse(modelActionsAllowed("Ich mag Regen in Juist", history: continuedHistory))
        XCTAssertFalse(modelActionsAllowed("Wetter auf Juist kann faszinierend sein", history: continuedHistory))
    }

    func testModelActionGateRequiresAUserRequestBeforeConfirmationOrParameters() {
        let offeredAction: [NautiConversationMessage] = [
            .init(role: .user, text: "Ich mag Regen"),
            .init(role: .assistant, text: "Soll ich das Wetter für Juist laden?")
        ]
        XCTAssertFalse(modelActionsAllowed("Ja bitte", history: offeredAction))
        XCTAssertFalse(modelActionsAllowed("Juist", history: offeredAction))

        let previousAction: [NautiConversationMessage] = [
            .init(role: .user, text: "Plane einen Törn von Emden nach Juist"),
            .init(role: .assistant, text: "Soll ich die Route speichern?")
        ]
        XCTAssertTrue(modelActionsAllowed("Ja bitte", history: previousAction))
        XCTAssertFalse(modelActionsAllowed("Ich mag Regen", history: previousAction))
        XCTAssertFalse(modelActionsAllowed("Juist", history: [
            .init(role: .user, text: "Plane einen Törn von Emden nach Juist"),
            .init(role: .assistant, text: "Ich habe den Törn vorbereitet.")
        ]))
        XCTAssertFalse(modelActionsAllowed("Morgen um 12 Uhr", history: previousAction + [
            .init(role: .user, text: "Wie geht es dir?"),
            .init(role: .assistant, text: "Gut! An welchem Tag möchtest du abfahren?")
        ]))
    }

    func testShortSaveCommandUsesTheCurrentTripContext() {
        let tripHistory: [NautiConversationMessage] = [
            .init(role: .user, text: "Plane einen Törn von Emden nach Juist"),
            .init(role: .assistant, text: "Ich habe den Törn vorbereitet.")
        ]
        for text in ["Speichere das", "Speichere ihn bitte", "Speichern", "Bitte speichern"] {
            XCTAssertTrue(modelActionsAllowed(text, history: tripHistory), text)
            XCTAssertFalse(modelActionsAllowed(text), text)
            XCTAssertFalse(modelActionsAllowed(text, history: tripHistory + [
                .init(role: .user, text: "Ich mag Regen"),
                .init(role: .assistant, text: "Regen ist manchmal gemütlich.")
            ]), text)
        }
        XCTAssertFalse(modelActionsAllowed("Speichere das", history: [
            .init(role: .user, text: "Zeig mir das Wetter für Juist"),
            .init(role: .assistant, text: "Hier ist das Wetter.")
        ]))
    }

    private func modelActionsAllowed(_ text: String, history: [NautiConversationMessage] = []) -> Bool {
        NautiDeterministicIntentRouter.allowsModelAppActions(for: NautiInferenceRequest(
            messages: history + [.init(role: .user, text: text)]
        ))
    }

    private func route(_ text: String) -> NautiInferenceResult? {
        NautiDeterministicIntentRouter.route(NautiInferenceRequest(messages: [.init(role: .user, text: text)]))
    }
}

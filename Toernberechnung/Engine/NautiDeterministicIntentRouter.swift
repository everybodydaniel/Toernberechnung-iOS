import Foundation

/// Leitet eindeutige nautische Datenanfragen direkt weiter, ohne sie vom Sprachmodell
/// neu auslegen zu lassen. Erzeugte Törnpläne werden mit der aktuellen Anfrage
/// abgeglichen, damit frühere Angaben nicht in einen neuen Auftrag einfließen.
enum NautiDeterministicIntentRouter {
    private enum DataIntent {
        case weather
        case tides
        case waterLevel
    }

    /// Auch das Sprachmodell darf aus kreativen Aufgaben, Zitaten oder einer
    /// ausdrücklich verneinten Anweisung keine App-Aktion ableiten.
    static func allowsAppActions(in text: String) -> Bool {
        let normalized = folded(text)
        guard !matches(normalized, #"\b(nicht|kein\w*|niemals|abbrechen|losch\w*|entfern\w*)\b"#),
              !matches(normalized, #"\b(\w*geschichten?|\w*gedicht\w*|roman\w*|marchen|\w*witze?|scherz\w*|smalltalk|bild(?:er)?|bildgenerierung|illustration\w*|zeichn\w*|fantasier\w*|rollenspiel\w*)\b"#),
              !matches(normalized, #"\b(zitat\w*|zitier\w*|formulierung\w*|befehl\w*|kommando\w*|texte?|ubersetz\w*|zusammenfass\w*|fasse|umformulier\w*|korrigier\w*)\b"#),
              !matches(normalized, #"\b(?:uber\s+.*\b(?:reden|sprechen|nachdenken)|(?:mochte|will)\s+(?:reden|sprechen))\b"#) else {
            return false
        }

        let unquoted = actionText(text)
        guard !unquoted.isEmpty else { return false }
        // Ein einzelnes zitiertes Wort (z. B. „Tidenhub“) ist keine Anweisung.
        // Zitierte Imperative gehören dagegen zum Gesprächsinhalt.
        return quotedPassages(in: normalized).allSatisfy {
            !startsWithActionVerb($0) && !startsWithActionIntent($0) && dataIntent(in: $0) == nil
        }
    }

    /// Die Modellklassifizierung allein ist keine Erlaubnis, App-Daten zu laden
    /// oder eine Route zu ändern. Dafür braucht es einen aktuellen Nutzerauftrag
    /// oder die Antwort auf eine noch offene Aktionsrückfrage.
    static func allowsModelAppActions(for request: NautiInferenceRequest) -> Bool {
        guard let latestIndex = request.messages.lastIndex(where: { $0.role == .user }) else { return false }
        let latest = request.messages[latestIndex].text
        guard allowsAppActions(in: latest), !asksForAdvice(latest) else { return false }
        if isExplicitAppRequest(latest) { return true }

        let previousMessages = request.messages[..<latestIndex]
        if isSaveFollowUp(latest) {
            return hasPreviousActionRequest(in: previousMessages, requiresTrip: true)
        }
        guard let assistant = previousMessages.last,
              assistant.role == .assistant,
              isActionClarification(assistant.text),
              isActionParameterReply(latest) else { return false }

        // Eine offene Rückfrage darf mehrere Angaben nacheinander sammeln. Ein
        // zwischenzeitlicher Themenwechsel beendet diese Aktionsfortsetzung.
        return hasPreviousActionRequest(in: previousMessages, requiresTrip: false)
    }

    private static func hasPreviousActionRequest(
        in messages: ArraySlice<NautiConversationMessage>, requiresTrip: Bool
    ) -> Bool {
        for message in messages.reversed() where message.role == .user {
            guard allowsAppActions(in: message.text), !asksForAdvice(message.text) else { return false }
            if isExplicitAppRequest(message.text) {
                return !requiresTrip || looksLikeTripPlanning(message.text) || isExplicitSaveRequest(actionText(message.text))
            }
            guard isActionParameterReply(message.text) else { return false }
        }
        return false
    }

    private static func isExplicitAppRequest(_ text: String) -> Bool {
        if looksLikeTripPlanning(text) || looksLikeWarningsRequest(text) || dataIntent(in: text) != nil
            || crewspaceEditor(in: text) != nil { return true }
        let text = actionText(text)
        guard startsWithActionVerb(text) || startsWithActionIntent(text) else { return false }
        let navigationRequest = matches(text, #"\b(start\w*|offne|offnen|navigier\w*)\b"#)
            && matches(text, #"\b(gps|navigation)\b"#)
        return navigationRequest || isExplicitSaveRequest(text)
    }

    private static func isExplicitSaveRequest(_ text: String) -> Bool {
        matches(text, #"\b(speicher\w*|sicher\w*)\b"#)
            && matches(text, #"\b(torn(?:e|s)?|route(?:n)?|tornplan)\b"#)
    }

    private static func isSaveFollowUp(_ text: String) -> Bool {
        matches(actionText(text), #"^(?:bitte\s+)?(?:speichere|sichere|speichern|sichern)(?:\s+(?:ihn|sie|es|das|bitte))*\s*[.!?]?$"#)
    }

    private static func isActionClarification(_ text: String) -> Bool {
        let text = folded(text)
        return text.contains("?") && matches(text, #"\b(hafen|insel|start\w*|ziel\w*|abfahrt|losfahren|zwischenstopp\w*|tag|datum|uhrzeit|uhr|speicher\w*|navigation|gps)\b"#)
    }

    private static func isActionParameterReply(_ text: String) -> Bool {
        var text = actionText(text)
        if matches(text, #"^(?:ja|gern|gerne)(?:\s+bitte)?\s*[.!]?$"#) { return true }
        let hasParameter = !mentionedHarbours(in: text).isEmpty
            || matches(text, #"\b(heute|morgen|ubermorgen|jetzt|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|\d{1,2}(?:[.:]\d{1,2})?)\b"#)
        guard hasParameter else { return false }
        text = text.replacingOccurrences(
            of: #"^(?:ich starte(?:\s+in)?|wir starten(?:\s+in)?|start(?:hafen)?(?:\s+ist)?|ziel(?:hafen)?(?:\s+ist)?|abfahrt(?:\s+ist)?)\s+"#,
            with: "", options: .regularExpression
        ).replacingOccurrences(of: #"\b(nach|bis|mit|zwischenstopp\w*)\b"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return isDataTail(text)
    }

    static func crewspaceEditor(in text: String) -> NautiCrewspaceEditorRequest.Kind? {
        guard allowsAppActions(in: text), !asksForAdvice(text) else { return nil }
        let text = actionText(text)
        let creates = matches(text, #"\b(hinzufug\w*|hinzu|anleg\w*|erstell\w*|eintrag\w*|trage|aufnehm\w*|nehme)\b"#)
        let plansEvent = matches(text, #"\b(plan\w*|vereinbar\w*|ansetz\w*|organisier\w*)\b"#)
        let directRequest = startsWithActionVerb(text) || startsWithActionIntent(text)
        let memberSubject = matches(text, #"\b(crewmitglied\w*|crew-mitglied\w*|mitglied der crew)\b"#)
        let eventSubject = matches(text, #"\b(termine?|ereignis\w*|events?)\b"#)
        let memberShortcut = matches(text, #"^(?:(?:ein|eine|einen|neues?|neuen)\s+)?(?:crewmitglied|crew-mitglied)\s+(?:anlegen|hinzufugen|aufnehmen)\b"#)
            || matches(text, #"^neue[rsn]?\s+(?:crewmitglied|crew-mitglied)\s*[.!?]?$"#)
        let eventShortcut = matches(text, #"^(?:(?:ein|eine|einen)\s+)?(?:termin|ereignis|event)\s+(?:anlegen|hinzufugen|planen|vereinbaren|ansetzen|organisieren)\b"#)
            || matches(text, #"^neue[rsn]?\s+(?:termin|ereignis|event)\s*[.!?]?$"#)
        if memberSubject && (creates || memberShortcut) && (directRequest || memberShortcut) { return .crewMember }
        if eventSubject && (creates || plansEvent || eventShortcut) && (directRequest || eventShortcut) { return .event }
        return nil
    }

    static func route(_ request: NautiInferenceRequest) -> NautiInferenceResult? {
        // Erklärungsfragen gehen auch dann an das Modell, wenn sie Begriffe wie
        // "Gezeiten" oder "Wetter" enthalten. Gemischte Anfragen gehen ebenfalls
        // an das Modell, damit es die passende strukturierte Aktion auswählen kann.
        guard let latest = request.messages.last(where: { $0.role == .user })?.text,
              allowsAppActions(in: latest),
              !asksForAdvice(latest) else {
            return nil
        }

        if looksLikeTripPlanning(latest) {
            return routeTrip(latest, requestedAt: request.requestedAt)
        }

        if looksLikeWarningsRequest(latest) {
            let opens = explicitlyOpensAppSection(latest) || matches(actionText(latest), #"\b(offne|zeig(?:e)?|anzeigen|offnen)\b"#)
            let kind: NautiActionKind = opens ? .showWarnings : .getWarningsSummary
            let message = opens
                ? "Ich öffne die nautischen Warnmeldungen."
                : "Ich rufe die aktuellen Seefahrer-Nachrichten und Warnungen ab."
            return NautiActionValidator.validate(
                NautiAppAction(kind: kind, message: message),
                reply: message
            )
        }

        guard let intent = dataIntent(in: latest) else {
            return nil
        }

        guard let harbour = resolveHarbour(in: request) else {
            let subject = intent == .weather ? "Wetter" : intent == .tides ? "Gezeiten" : "Wasserstand"
            return NautiActionValidator.clarification(
                "Für welche Insel oder welchen Hafen soll ich \(subject.lowercased()) laden?"
            )
        }

        let opensSection = explicitlyOpensAppSection(latest)
        let kind: NautiActionKind
        let message: String
        let place = shortName(for: harbour)

        switch (intent, opensSection) {
        case (.weather, false):
            kind = .getWeatherSummary
            message = "Ich lade das Wetter für \(place)."
        case (.weather, true):
            kind = .showWeather
            message = "Ich öffne den Wetterbereich für \(place)."
        case (.tides, false):
            kind = .getTideSummary
            message = "Ich lade die Gezeiten für \(place)."
        case (.tides, true):
            kind = .showTides
            message = "Ich öffne den Gezeitenbereich für \(place)."
        case (.waterLevel, false):
            kind = .getWaterLevelSummary
            message = "Ich lade den Wasserstand für \(place)."
        case (.waterLevel, true):
            kind = .showWaterLevel
            message = "Ich öffne den Wasserstandsbereich für \(place)."
        }

        return NautiActionValidator.validate(
            NautiAppAction(
                kind: kind,
                harbourID: harbour.id,
                targetDate: resolveTargetDate(in: request),
                message: message
            ),
            reply: message
        )
    }

    static func sanitize(
        _ result: NautiInferenceResult,
        for request: NautiInferenceRequest
    ) -> NautiInferenceResult {
        guard var action = result.action,
              action.kind == .planTrip,
              let latest = request.messages.last(where: { $0.role == .user })?.text else {
            return result
        }

        let mentionedIDs = Set(mentionedHarbours(in: latest).map(\.id))
        action.intermediateStopIDs = action.intermediateStopIDs.filter { mentionedIDs.contains($0) }

        if folded(latest).contains("jetzt") {
            action.departureAt = isoDateTime(request.requestedAt)
        }

        let reply = tripReply(for: action)
        return NautiActionValidator.validate(action, reply: reply)
    }

    static func asksForAdvice(_ text: String) -> Bool {
        let text = folded(text)
        let patterns = [
            #"\b(erkl[aä]r\w*|erlaut\w*|warum|weshalb|wieso|bedeut\w*|versteh\w*|beschreib\w*|erz[aä]hl\w*)\b"#,
            #"\b(was (ist|sind|macht|kann|gibt|bedeut\w*)|wie (entsteh\w*|funktionier\w*|bereit\w*|plan\w*|erkenne|verhalt\w*|lauft|geht))\b"#,
            #"\b(wie\s+.*(?:entsteh\w*|entstand\w*|funktionier\w*))\b"#,
            #"\b(beacht\w*|berat\w*|rat(?:schlag|schlage)|tipps?|zusammenhang|unterschied\w*|besonder\w*)\b"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    private static func dataIntent(in text: String) -> DataIntent? {
        let text = actionText(text)
        guard isConcreteDataRequest(text) else { return nil }
        if matches(text, #"\b(wasserstand\w*|pegelstand\w*|wasserpegel\w*)\b"#) {
            return .waterLevel
        }
        if matches(text, #"\b(gezeit\w*|tide\w*|hochwasser|niedrigwasser)\b"#) {
            return .tides
        }
        if matches(text, #"\b(wetter\w*|wind(?:starke|geschwindigkeit)?|boen?|temperatur(?:en)?|regen|regn(?:et|en))\b"#) {
            return .weather
        }
        return nil
    }

    private static func looksLikeTripPlanning(_ text: String) -> Bool {
        let text = actionText(text)
        let hasTripSubject = matches(text, #"\b(torn(?:e|s|planung)?|route(?:n)?|fahrt|gps|navigation)\b"#)
        let hasPlanningVerb = matches(text, #"\b(plan\w*|berechn\w*|start\w*|navigier\w*)\b"#)
        let isRequest = startsWithActionVerb(text) || startsWithActionIntent(text)
            || matches(text, #"^(?:torn|route|fahrt)\s+(?:planen|berechnen|starten)\b"#)
        return hasTripSubject && hasPlanningVerb && isRequest
    }

    private static func routeTrip(_ text: String, requestedAt: Date) -> NautiInferenceResult? {
        let harbours = mentionedHarbours(in: text)
        guard harbours.count >= 2 else {
            return NautiActionValidator.clarification(
                harbours.isEmpty
                    ? "Von welchem Hafen möchtest du starten?"
                    : "Welchen Zielhafen soll ich einplanen?"
            )
        }

        let start = harbours[0]
        let destination = harbours[1]
        let foldedText = folded(text)
        let stops = foldedText.contains("ohne zwischen")
            ? []
            : Array(harbours.dropFirst(2)).filter { $0.id != start.id && $0.id != destination.id }
        let departure = resolveDepartureDateTime(in: text, relativeTo: requestedAt) ?? requestedAt
        let openNavigation = containsAny(foldedText, ["gps", "navigation", "navigier", "fahrt starten", "starte"])
        let saveTrip = containsAny(foldedText, ["speicher", "sichere", "logbuch"])

        let action = NautiAppAction(
            kind: .planTrip,
            startHarbourID: start.id,
            destinationHarbourID: destination.id,
            intermediateStopIDs: stops.map(\.id),
            departureAt: isoDateTime(departure),
            message: nil,
            openNavigation: openNavigation,
            saveTrip: saveTrip
        )
        return NautiActionValidator.validate(action, reply: tripReply(for: action))
    }

    private static func explicitlyOpensAppSection(_ text: String) -> Bool {
        let text = actionText(text)
        let namesSection = matches(text, #"\b(tab|reiter|\w*bereich|seite)\b"#)
        let opens = matches(text, #"\b(offne|offnen|wechsel\w*|gehe|gehen|springe|springen)\b"#)
        return namesSection && opens
    }

    private static func looksLikeWarningsRequest(_ text: String) -> Bool {
        let text = actionText(text)
        let nauticalScope = matches(text, #"\b(nautisch\w*|see|meer|hafen|nordsee|wattenmeer|deutsche bucht)\b"#)
        let warningTopic = #"(?:warnung\w*|warnmeldung\w*|warnhinweis\w*|seefahrer(?:-?nachrichten?)?|nwn|bekanntmachung\w*|sperrung\w*|sperrgebiet\w*|schiessgebiet\w*|schiesszeiten|funkwarnung\w*|elwis|notices to mariners"#
            + (nauticalScope ? #"|gefahr(?:en)?"# : "") + ")"
        let namesWarnings = matches(text, #"\b"# + warningTopic + #"\b"#)
        guard namesWarnings else { return false }
        if let tail = retrievalSubjectTail(text, topic: warningTopic), isDataTail(tail) { return true }
        let question = #"^(?:gibt es|welche(?:n|r|s)?|liegen|sind|bestehen)\s+(?:(?:aktuelle?n?|heutige?n?|nautische?n?|die|der|das)\s+)*"#
        if let tail = tailAfterPrefix(in: text, pattern: question + warningTopic + #"\b"#), isDataTail(tail) { return true }
        return matches(text, #"^(?:aktuelle?|heutige?)\s+(?:nautische\s+)?(?:warnung\w*|warnmeldung\w*|seefahrer(?:-?nachrichten?)?|bekanntmachung\w*)\s*[.!?]?$"#)
    }

    private static func isConcreteDataRequest(_ text: String) -> Bool {
        let topic = #"(?:wetter(?:bericht|vorhersage|bereich)?|wind(?:starke|geschwindigkeit)?|boen?|temperatur(?:en)?|regen|gezeiten?(?:bereich)?|tiden?|hochwasser|niedrigwasser|wasserstand(?:sbereich|svorhersage)?|pegelstand|wasserpegel)"#
        if let tail = retrievalSubjectTail(text, topic: topic), isDataTail(tail) { return true }
        let modifiers = #"(?:(?:der|die|das|den|heute|morgen|jetzt|aktuelle?n?|heutige?n?|morgige?n?)\s+)*"#
        let question = #"^(?:wie\s+(?:(?:hoch|stark|warm|kalt)\s+)?(?:ist|sind|wird|werden|sieht|sehen)|wann\s+(?:ist|sind|kommt|kommen|haben(?:\s+wir)?)|gibt\s+es)\s+"#
        if let tail = tailAfterPrefix(in: text, pattern: question + modifiers + topic + #"\b"#), isDataTail(tail) {
            return true
        }
        if let tail = tailAfterPrefix(in: text, pattern: #"^regnet\s+es\b"#), isDataTail(tail) {
            return true
        }
        if let tail = tailAfterPrefix(in: text, pattern: #"^wird\s+es\b"#),
           matches(tail, #"\bregnen\b"#),
           isDataTail(tail.replacingOccurrences(of: #"\bregnen\b"#, with: "", options: .regularExpression)) {
            return true
        }

        // Telegrammstil wie „Gezeiten für Juist morgen“ ist eine Datenanfrage;
        // Aussagen wie „Wind macht mich glücklich“ und bloße Einzelwörter nicht.
        guard let tail = tailAfterPrefix(in: text, pattern: #"^(?:(?:aktuelle?|heutige?|morgige?)\s+)?"# + topic + #"\b"#),
              isDataTail(tail) else {
            return false
        }
        let hasQualifier = matches(text, #"\b(fur|in|auf|von|bei|heute|morgen|ubermorgen|jetzt|aktuell\w*|heutig\w*|morgig\w*|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag)\b"#)
        return hasQualifier || !mentionedHarbours(in: text).isEmpty
    }

    private static func retrievalSubjectTail(_ text: String, topic: String) -> String? {
        guard isRetrievalCommand(text) else { return nil }
        let prefix = #"^(?:nauti[,!:\s]+)?(?:bitte\s+)?(?:(?:kannst|konntest|wurdest|magst)\s+du\s+|ich\s+(?:mochte|will|wurde\s+gern)\s+|wir\s+(?:mochten|wollen)\s+|du\s+(?:sollst|musst)\s+)?"#
        var body = text.replacingOccurrences(of: prefix, with: "", options: .regularExpression)
        body = body.replacingOccurrences(of: #"^(?:offne|zeig(?:e)?|lade|ruf(?:e)?|hol(?:e)?|wechsel\w*|gehe|springe)\s+"#, with: "", options: .regularExpression)
        let filler = #"^(?:(?:bitte|mir|uns|mal|doch|in|zum|zur|auf|den|die|das|der|ein|eine|einen|aktuellen?|heutigen?|morgigen?|nautischen?)\s+)*"#
        return tailAfterPrefix(in: body, pattern: filler + topic + #"\b"#)
    }

    private static func tailAfterPrefix(in text: String, pattern: String) -> String? {
        guard let range = text.range(of: pattern, options: .regularExpression),
              range.lowerBound == text.startIndex else { return nil }
        return String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Die direkte Datenverarbeitung versteht Orts-/Zeitfragmente, keine Sätze
    /// über beliebige Themen. Andere Formulierungen entscheidet das Sprachmodell.
    private static func isDataTail(_ text: String) -> Bool {
        var tail = text
        let aliases = Set(HarbourOption.options.flatMap { harbour in
            [harbour.name.components(separatedBy: ",").first ?? harbour.name,
             harbour.name, harbour.id.replacingOccurrences(of: "_harbor", with: "")].map(folded)
        }).sorted { $0.count > $1.count }
        for alias in aliases {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: alias) + #"\b"#
            tail = tail.replacingOccurrences(of: pattern, with: "ort", options: .regularExpression)
        }
        return matches(tail, #"^(?:(?:ort|fur|in|auf|von|bei|vor|am|an|im|der|die|das|den|dem|hafen|insel|heute|morgen|ubermorgen|jetzt|aktuell|dort|da|hier|aus|bitte|mal|uhr|um|ab|anzeigen|zeigen|offnen|laden|abrufen|regnen|montag|dienstag|mittwoch|donnerstag|freitag|samstag|sonntag|nautisch\w*|see|meer|nordsee|wattenmeer|deutsche|bucht|\d+(?:[.:]\d+)*)(?:\s+|[?!.,:;]+\s*|$))*[?!.,:;]*$"#)
    }

    private static func isRetrievalCommand(_ text: String) -> Bool {
        let retrieves = matches(text, #"\b(offne|offnen|zeig(?:e|en)?|anzeig\w*|anzeigen|lade|laden|ruf(?:e|en)?|abruf\w*|hol(?:e|en)?|wechsel\w*|gehe|gehen|springe|springen)\b"#)
        return retrieves && (startsWithActionVerb(text) || startsWithActionIntent(text))
    }

    private static func startsWithActionVerb(_ text: String) -> Bool {
        matches(text, #"^(?:nauti[,!:\s]+)?(?:bitte\s+)?(?:offne|zeig(?:e)?|lade|ruf(?:e)?|hol(?:e)?|wechsel\w*|gehe|springe|plane|berechne|starte|navigier(?:e)?|fuge|erstell(?:e)?|lege|trage|nimm|nehme|vereinbare|organisiere|setze|speichere|sichere)\b"#)
    }

    private static func startsWithActionIntent(_ text: String) -> Bool {
        matches(text, #"^(?:nauti[,!:\s]+)?(?:bitte\s+)?(?:(?:kannst|konntest|wurdest|magst)\s+du|ich\s+(?:mochte|will|wurde\s+gern)(?!\s+(?:wissen|verstehen|lernen|horen|lesen|reden|sprechen)\b)|wir\s+(?:mochten|wollen)|du\s+(?:sollst|musst)|lass\s+uns)\b"#)
    }

    private static let quotePattern = #"\"[^\"]*\"|„[^“]*“|“[^”]*”|«[^»]*»|(?<!\w)'[^']*'(?!\w)"#

    private static func quotedPassages(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: quotePattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            return String(text[range].dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private static func actionText(_ text: String) -> String {
        folded(text).replacingOccurrences(of: quotePattern, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }

    private static func resolveHarbour(in request: NautiInferenceRequest) -> HarbourOption? {
        for message in request.messages.reversed() where message.role == .user {
            if let harbour = mentionedHarbours(in: message.text).last {
                return harbour
            }
        }
        return nil
    }

    private static func mentionedHarbours(in text: String) -> [HarbourOption] {
        let text = folded(text)
        return HarbourOption.options.compactMap { harbour -> (HarbourOption, Int)? in
            let aliases = [
                harbour.name.components(separatedBy: ",").first ?? harbour.name,
                harbour.name,
                harbour.id.replacingOccurrences(of: "_harbor", with: "")
            ].map(folded)

            let positions = aliases.compactMap { alias -> Int? in
                guard let range = text.range(of: alias) else { return nil }
                return text.distance(from: text.startIndex, to: range.lowerBound)
            }
            guard let position = positions.min() else { return nil }
            return (harbour, position)
        }
        .sorted { $0.1 < $1.1 }
        .map(\.0)
    }

    private static func resolveTargetDate(in request: NautiInferenceRequest) -> String? {
        for message in request.messages.reversed() where message.role == .user {
            if let date = targetDate(in: message.text, relativeTo: request.requestedAt) {
                return dateString(date)
            }
        }
        return nil
    }

    private static func targetDate(in text: String, relativeTo now: Date) -> Date? {
        let text = folded(text)
        let calendar = AppDateFormatters.berlinCalendar
        let start = calendar.startOfDay(for: now)

        if text.contains("ubermorgen") {
            return calendar.date(byAdding: .day, value: 2, to: start)
        }
        if text.contains("morgen") {
            return calendar.date(byAdding: .day, value: 1, to: start)
        }
        if text.contains("heute") || text.contains("jetzt") {
            return start
        }

        let weekdays = [
            "sonntag": 1, "montag": 2, "dienstag": 3, "mittwoch": 4,
            "donnerstag": 5, "freitag": 6, "samstag": 7
        ]
        if let match = weekdays.first(where: { text.contains($0.key) }) {
            let current = calendar.component(.weekday, from: start)
            let offset = (match.value - current + 7) % 7
            return calendar.date(byAdding: .day, value: offset, to: start)
        }

        guard let match = text.range(
            of: #"\b(\d{1,2})\.(\d{1,2})(?:\.(\d{2,4}))?\b"#,
            options: .regularExpression
        ) else { return nil }

        let raw = String(text[match])
        let parts = raw.split(separator: ".").compactMap { Int($0) }
        guard parts.count >= 2 else { return nil }
        var year = parts.count > 2 ? parts[2] : calendar.component(.year, from: now)
        if year < 100 { year += 2_000 }
        return calendar.date(from: DateComponents(year: year, month: parts[1], day: parts[0]))
    }

    private static func resolveDepartureDateTime(in text: String, relativeTo now: Date) -> Date? {
        let calendar = AppDateFormatters.berlinCalendar
        let foldedText = folded(text)
        if foldedText.contains("jetzt") {
            return now
        }

        let day = targetDate(in: text, relativeTo: now) ?? calendar.startOfDay(for: now)
        let components = calendar.dateComponents([.year, .month, .day], from: day)
        let time = timeComponents(in: foldedText) ?? calendar.dateComponents([.hour, .minute], from: now)
        return calendar.date(from: DateComponents(
            year: components.year,
            month: components.month,
            day: components.day,
            hour: time.hour,
            minute: time.minute ?? 0
        ))
    }

    private static func timeComponents(in text: String) -> DateComponents? {
        let patterns = [
            #"(?:um|ab)\s+(\d{1,2})(?::|\.| uhr\s*)?(\d{2})?\s*(?:uhr)?"#,
            #"\b(\d{1,2})(?::|\.)(\d{2})\s*(?:uhr)?\b"#
        ]

        for pattern in patterns {
            guard let match = text.range(of: pattern, options: .regularExpression) else { continue }
            let raw = String(text[match])
            let digits = raw
                .split(whereSeparator: { !$0.isNumber })
                .compactMap { Int($0) }
            guard let hour = digits.first, (0...23).contains(hour) else { continue }
            let minute = digits.dropFirst().first ?? 0
            guard (0...59).contains(minute) else { continue }
            return DateComponents(hour: hour, minute: minute)
        }
        return nil
    }

    private static func tripReply(for action: NautiAppAction) -> String {
        guard let startID = action.startHarbourID,
              let destinationID = action.destinationHarbourID,
              let start = HarbourOption.optionalByID(startID),
              let destination = HarbourOption.optionalByID(destinationID),
              let departure = action.departureDate else {
            return "Ich habe den Törn-Vorschlag vorbereitet."
        }

        let stops = action.intermediateStopIDs.compactMap(HarbourOption.optionalByID)
        let stopText = stops.isEmpty
            ? ""
            : " mit Zwischenstopp in \(stops.map(shortName).joined(separator: ", "))"
        return "Ich habe den Törn von \(shortName(for: start)) nach \(shortName(for: destination))\(stopText) für \(AppDateFormatters.dayMonthYear.string(from: departure)) um \(AppDateFormatters.hourMinute.string(from: departure)) Uhr vorbereitet."
    }

    private static func isoDateTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXX"
        return formatter.string(from: date)
    }

    private static func dateString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Europe/Berlin")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func shortName(for harbour: HarbourOption) -> String {
        harbour.name.components(separatedBy: ",").first ?? harbour.name
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        needles.contains(where: text.contains)
    }

    private static func folded(_ text: String) -> String {
        text.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "de_DE")
        ).lowercased()
    }
}

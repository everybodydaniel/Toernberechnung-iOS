import XCTest
import PDFKit
@testable import Toernberechnung

final class ShipLogbookPDFExportTests: XCTestCase {
    func testBlankFormContainsAllSectionsOnOnePrintableA4Page() throws {
        let url = try ShipLogbookPDFExporter.export(data: ShipLogbookData())
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try loadSingleA4Page(url, attachmentName: "Schiffstagebuch-leer")
        let text = try XCTUnwrap(page.string)

        for label in [
            "Schiffstagebuch", "Stammdaten", "Bootsname:", "Registrierung bei:",
            "Rufzeichen:", "MMSI-Nr:", "Angaben zum Boot", "Werft/Hersteller:",
            "Typ:", "Baujahr:", "Länge:", "Breite:", "Tiefgang:",
            "Aufbauhöhe/Mast:", "HIN-Code:", "CE-Klasse:", "Heimathafen/Verein:",
            "Verband:", "Nationalflagge:", "Versicherung:", "Eigner", "Anschrift:",
            "Schiffsführer", "Geb.-Datum/Ort:", "Persönliche Daten:",
            "Befähigungsnachweise:", "Im Notfall informieren", "(Namen und Kontaktdaten)"
        ] {
            XCTAssertTrue(text.contains(label), "Das druckbare Formular enthält \(label) nicht.")
        }
        assertTextWithinPage(page)
    }

    func testSavedValuesUseGermanDecimalsAndExportsDoNotOverwriteEachOther() throws {
        let blankURL = try ShipLogbookPDFExporter.export(data: ShipLogbookData())
        defer { try? FileManager.default.removeItem(at: blankURL) }
        let originalBlankPDF = try Data(contentsOf: blankURL)
        let data = ShipLogbookData(
            boatName: "Nordstern",
            callsign: "DG1234",
            draft: "1.25",
            length: "10,50",
            skipperName: "Käpt'n Müller",
            emergencyContacts: ["Anna Müller · +49 123 456789", "Hafenbüro · +49 987 654321"]
        )
        let filledURL = try ShipLogbookPDFExporter.export(data: data)
        defer { try? FileManager.default.removeItem(at: filledURL) }
        let page = try loadSingleA4Page(filledURL, attachmentName: "Schiffstagebuch-ausgefüllt")
        let text = try XCTUnwrap(page.string)

        for value in ["Nordstern", "DG1234", "1,25", "10,5", "Käpt'n Müller", "Anna Müller", "+49 123 456789", "Hafenbüro"] {
            XCTAssertTrue(text.contains(value), "Der gespeicherte Wert \(value) fehlt im Export.")
        }
        XCTAssertFalse(text.contains("1.25"), "Dezimalwerte sollen im deutschen Zahlenformat erscheinen.")
        XCTAssertNotEqual(blankURL, filledURL, "Mehrere freigegebene PDFs benötigen eigene Dateien.")
        XCTAssertEqual(try Data(contentsOf: blankURL), originalBlankPDF, "Ein weiterer Export darf eine bestehende PDF nicht verändern.")
        XCTAssertTrue(filledURL.lastPathComponent.contains("Schiffstagebuch"))
        XCTAssertEqual(filledURL.pathExtension, "pdf")
        assertTextWithinPage(page)
    }

    func testLongMultilineValuesStayOnTheirFormRows() throws {
        let endMarker = "ENDE-DES-LANGEN-EINTRAGS"
        let continuation = String(repeating: " sehr langer Zusatz", count: 30) + " " + endMarker
        let data = ShipLogbookData(
            boatName: "Nordstern\n\t\(continuation)",
            callsign: "DG1234",
            draft: "1,25",
            length: "10.5",
            skipperName: "Käpt'n Müller\n\(continuation)",
            emergencyContacts: ["Kontakt Eins\n\(continuation)", "Kontakt Zwei\n\(continuation)"]
        )
        let url = try ShipLogbookPDFExporter.export(data: data)
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try loadSingleA4Page(url, attachmentName: "Schiffstagebuch-lange-Einträge")

        assertSingleRow(page, startsWith: "Nordstern", endsBefore: "Registrierung bei:")
        assertSingleRow(page, startsWith: "Käpt'n Müller", endsBefore: "Geb.-Datum/Ort:")
        assertSingleRow(page, startsWith: "Kontakt Eins", endsBefore: "Kontakt Zwei")
        assertSingleRow(page, startsWith: "Kontakt Zwei", endsBefore: nil)
        XCTAssertFalse(try XCTUnwrap(page.string).contains(endMarker), "Der überlange Text muss gekürzt werden, bevor er andere Formularfelder erreicht.")
        assertTextWithinPage(page)
    }

    // MARK: - Törnverlauf-PDF (ToernPDFExporter)

    func testToernPDFPopulatesAllExcelTraceableHeaderAndWaypointValuesOnSinglePage() throws {
        let cal = AppDateFormatters.berlinCalendar
        let dep = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 13, minute: 0)))
        let wp2 = dep.addingTimeInterval(40 * 60)
        let wp3 = dep.addingTimeInterval(80 * 60)
        let arr = dep.addingTimeInterval(135 * 60)
        let hw = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 14, minute: 10)))

        let snapshots = [
            LogbookWaypointSnapshot(
                order: 1, name: "Langeoog Hafen", arrivalAt: dep, highWaterAt: hw,
                clearanceUnderKeelMeters: 2.62, availableWaterDepthMeters: 3.72, missingWaterMeters: 0.68,
                legDistanceNm: nil, courseDegrees: nil, speedThroughWaterKnots: nil, speedOverGroundKnots: nil,
                legDurationSeconds: nil, cumulativeDistanceNm: 0, cumulativeDurationSeconds: 0,
                tidalReferenceStation: "Norderney"
            ),
            LogbookWaypointSnapshot(
                order: 2, name: "Baltrumer Wattfahrwasser", arrivalAt: wp2, highWaterAt: hw,
                clearanceUnderKeelMeters: 0.59, availableWaterDepthMeters: 1.69, missingWaterMeters: 0.21,
                legDistanceNm: 4.0, courseDegrees: 262, speedThroughWaterKnots: 6.0, speedOverGroundKnots: 6.0,
                legDurationSeconds: 40 * 60, cumulativeDistanceNm: 4.0, cumulativeDurationSeconds: 40 * 60,
                tidalReferenceStation: "Norderney"
            ),
            LogbookWaypointSnapshot(
                order: 3, name: "Norderneyer Wattfahrwasser", arrivalAt: wp3, highWaterAt: hw,
                clearanceUnderKeelMeters: 1.09, availableWaterDepthMeters: 2.19, missingWaterMeters: 0.21,
                legDistanceNm: 4.0, courseDegrees: 270, speedThroughWaterKnots: 6.0, speedOverGroundKnots: 6.0,
                legDurationSeconds: 40 * 60, cumulativeDistanceNm: 8.0, cumulativeDurationSeconds: 80 * 60,
                tidalReferenceStation: "Norderney"
            ),
            LogbookWaypointSnapshot(
                order: 4, name: "Norderney Hafen", arrivalAt: arr, highWaterAt: hw,
                clearanceUnderKeelMeters: 2.87, availableWaterDepthMeters: 3.97, missingWaterMeters: 0.63,
                legDistanceNm: 5.5, courseDegrees: 285, speedThroughWaterKnots: 6.0, speedOverGroundKnots: 6.0,
                legDurationSeconds: 55 * 60, cumulativeDistanceNm: 13.5, cumulativeDurationSeconds: 135 * 60,
                tidalReferenceStation: "Norderney"
            )
        ]

        let record = CalculationRecord(
            routeTitle: "Langeoog → Norderney",
            startName: "Langeoog Hafen",
            destinationName: "Norderney Hafen",
            departureAt: dep,
            arrivalAt: arr,
            distanceNM: 13.5,
            status: "Befahrbar mit Einschränkungen",
            fmw: 0.68,
            wt: 1.69,
            wuk: 0.59,
            weatherSummary: "SE 3–4 Bft, 18°C",
            tideSummary: "HW Norderney 14:10 Uhr",
            crewSummary: "Daniel Horst (Skipper), Anna Meyer (Crew)",
            notes: "Ruhige Überfahrt bei auflaufendem Wasser.",
            boatDraftMeters: 1.10,
            waterLevelCorrectionMeters: 0.30,
            tidalPhaseLabel: "Mitteltide (Mt)",
            waypointSnapshotJSON: LogbookWaypointSnapshot.encode(snapshots)
        )

        let url = try ToernPDFExporter.export(record: record)
        defer { try? FileManager.default.removeItem(at: url) }

        let pdfData = try Data(contentsOf: url)
        let doc = try XCTUnwrap(PDFDocument(data: pdfData))
        XCTAssertEqual(doc.pageCount, 1, "Das Törnverlauf-PDF muss strikt 1-seitig bleiben.")
        let page = try XCTUnwrap(doc.page(at: 0))
        let text = try XCTUnwrap(page.string)

        // Bestehende Formular- und Spaltenüberschriften bleiben unverändert
        for header in ["Schiffstagebuch (Törnverlauf)", "Wegpunkte (WP)", "WuK", "UKW", "Entf. nm", "Kurs", "Geschw. kn", "Uhrz. am WP", "Fahrzeit", "Checkliste vor Abfahrt", "Ereignisse / Notizen"] {
            XCTAssertTrue(text.contains(header), "Unveränderte Überschrift '\(header)' fehlt.")
        }

        // Befüllte Kopffelder (inkl. Sommerzeit MESZ, Tiefgang, BSH-Wasserstand, Tide-Phase)
        for expected in ["15.06.2026", "UTC +2 Std. (MESZ)", "+0,30 m", "1,10 m", "1,69 m", "0,59 m", "Mitteltide (Mt)", "Daniel Horst", "Anna Meyer"] {
            XCTAssertTrue(text.contains(expected), "Erwarteter Kopfwert '\(expected)' fehlt im PDF.")
        }

        // Alle echten Wegpunkte & Kennzahlen statt leerer Felder / "nach"
        for expected in ["Befahrbar mit Einschränkungen", "Langeoog Hafen", "Baltrumer Wattfahrwasser", "Norderneyer Wattfahrwasser", "Norderney Hafen", "2,62", "0,59", "1,09", "2,87", "262°", "270°", "285°", "13,5", "2h 15m"] {
            XCTAssertTrue(text.contains(expected), "Erwarteter Wegpunktwert '\(expected)' fehlt im PDF.")
        }
        XCTAssertFalse(text.contains("\nnach\n"), "Platzhalterzeilen 'nach' dürfen nicht mehr gedruckt werden.")
        assertTextWithinPage(page)
    }

    func testToernPDFLegacyRecordAndLongMultiStopRouteStaySinglePage() throws {
        let cal = AppDateFormatters.berlinCalendar
        let winterDep = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 1, day: 20, hour: 9, minute: 0)))
        let winterArr = winterDep.addingTimeInterval(90 * 60)

        // 1. Altdatensatz ohne waypointSnapshotJSON -> Winterzeit MEZ, kein "nach"
        let legacy = CalculationRecord(
            routeTitle: "Borkum → Juist",
            startName: "Borkum, Fischerbalje",
            destinationName: "Juist, Hafen",
            departureAt: winterDep,
            arrivalAt: winterArr,
            distanceNM: 15.5,
            status: "Befahrbar",
            fmw: 0.4,
            wt: 2.1,
            wuk: 0.9
        )
        let legacyURL = try ToernPDFExporter.export(record: legacy)
        defer { try? FileManager.default.removeItem(at: legacyURL) }
        let legacyDoc = try XCTUnwrap(PDFDocument(data: try Data(contentsOf: legacyURL)))
        XCTAssertEqual(legacyDoc.pageCount, 1)
        let legacyText = try XCTUnwrap(legacyDoc.page(at: 0)?.string)
        XCTAssertTrue(legacyText.contains("UTC +1 Std. (MEZ)"))
        XCTAssertTrue(legacyText.contains("15,5"))
        XCTAssertFalse(legacyText.contains("\nnach"))

        // 2. Langer Törn mit 7 Wegpunkten passt dank dynamischer Zeilenhöhe weiterhin auf 1 A4-Seite
        let longSnapshots: [LogbookWaypointSnapshot] = (1...7).map { idx -> LogbookWaypointSnapshot in
            let offsetSeconds = Double(idx - 1) * 35.0 * 60.0
            let isFirst = idx == 1
            let legDist: Double? = isFirst ? nil : 4.2
            let course: Double? = isFirst ? nil : 85.0
            let stw: Double? = isFirst ? nil : 6.0
            let sog: Double? = isFirst ? nil : 6.2
            let legDur: Double? = isFirst ? nil : 35.0 * 60.0
            return LogbookWaypointSnapshot(
                order: idx,
                name: "Wegpunkt \(idx)",
                arrivalAt: winterDep.addingTimeInterval(offsetSeconds),
                highWaterAt: winterDep.addingTimeInterval(120 * 60),
                clearanceUnderKeelMeters: 0.6 + Double(idx) * 0.1,
                availableWaterDepthMeters: 1.8 + Double(idx) * 0.1,
                missingWaterMeters: 0.3,
                legDistanceNm: legDist,
                courseDegrees: course,
                speedThroughWaterKnots: stw,
                speedOverGroundKnots: sog,
                legDurationSeconds: legDur,
                cumulativeDistanceNm: Double(idx - 1) * 4.2,
                cumulativeDurationSeconds: offsetSeconds,
                tidalReferenceStation: "Norderney"
            )
        }
        let longRecord = CalculationRecord(
            routeTitle: "Borkum → Wangerooge",
            startName: "Borkum, Fischerbalje",
            destinationName: "Wangerooge, Hafen",
            departureAt: winterDep,
            arrivalAt: winterDep.addingTimeInterval(6 * 35 * 60),
            distanceNM: 25.2,
            status: "Befahrbar",
            fmw: 0.3,
            wt: 1.9,
            wuk: 0.7,
            boatDraftMeters: 1.2,
            waterLevelCorrectionMeters: -0.15,
            waypointSnapshotJSON: LogbookWaypointSnapshot.encode(longSnapshots)
        )
        let longURL = try ToernPDFExporter.export(record: longRecord)
        defer { try? FileManager.default.removeItem(at: longURL) }
        let longData = try Data(contentsOf: longURL)
        let longDoc = try XCTUnwrap(PDFDocument(data: longData))
        XCTAssertEqual(longDoc.pageCount, 1, "Auch 7-Wegpunkte-Routen müssen auf 1 A4-Seite passen.")
        let longPage = try XCTUnwrap(longDoc.page(at: 0))
        let longText = try XCTUnwrap(longPage.string)
        XCTAssertTrue(longText.contains("Wegpunkt 7"))
        XCTAssertTrue(longText.contains("-0,15 m"))
    }

    private func loadSingleA4Page(_ url: URL, attachmentName: String) throws -> PDFPage {
        let pdfData = try Data(contentsOf: url)
        let attachment = XCTAttachment(data: pdfData, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = attachmentName
        attachment.lifetime = .keepAlways
        add(attachment)

        let document = try XCTUnwrap(PDFDocument(data: pdfData), "Der Export muss eine lesbare PDF sein.")
        XCTAssertEqual(document.pageCount, 1, "Die Stammdatenvorlage soll vollständig auf eine Seite passen.")
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertEqual(bounds.width, 210 * 72 / 25.4, accuracy: 0.1)
        XCTAssertEqual(bounds.height, 297 * 72 / 25.4, accuracy: 0.1)
        return page
    }

    private func assertTextWithinPage(_ page: PDFPage, file: StaticString = #filePath, line: UInt = #line) {
        let printableBounds = page.bounds(for: .mediaBox).insetBy(dx: 20, dy: 20)
        for index in 0..<page.numberOfCharacters {
            let bounds = page.characterBounds(at: index)
            guard !bounds.isEmpty else { continue }
            XCTAssertTrue(printableBounds.contains(bounds), "Text liegt außerhalb des druckbaren Seitenrands: \(bounds)", file: file, line: line)
        }
    }

    private func assertSingleRow(
        _ page: PDFPage,
        startsWith prefix: String,
        endsBefore nextLabel: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let text = page.string as NSString? else {
            XCTFail("PDF enthält keinen extrahierbaren Text.", file: file, line: line)
            return
        }
        let start = text.range(of: prefix)
        guard start.location != NSNotFound,
              let selection = page.selection(for: start) else {
            XCTFail("Der Anfang des langen Eintrags \(prefix) muss lesbar bleiben.", file: file, line: line)
            return
        }
        let prefixBounds = selection.bounds(for: page)
        let point = CGPoint(x: prefixBounds.midX, y: prefixBounds.midY)
        guard let renderedLine = page.selectionForLine(at: point),
              let renderedText = renderedLine.string else {
            XCTFail("Die Formularzeile des Eintrags \(prefix) muss lesbar sein.", file: file, line: line)
            return
        }
        let rowBounds = renderedLine.bounds(for: page)
        XCTAssertTrue(renderedText.contains(prefix), file: file, line: line)
        XCTAssertLessThanOrEqual(rowBounds.height, 18, "Der Eintrag muss innerhalb einer Formularzeile bleiben.", file: file, line: line)
        XCTAssertLessThanOrEqual(rowBounds.maxX, page.bounds(for: .mediaBox).maxX - 40, "Ein langer Eintrag läuft über den rechten Formularrand.", file: file, line: line)
        XCTAssertLessThan(renderedText.count, 200, "Die lange Eingabe darf das Formular nicht mit weiteren Textzeilen füllen.", file: file, line: line)

        if let nextLabel {
            let next = text.range(of: nextLabel)
            guard next.location != NSNotFound,
                  let nextSelection = page.selection(for: next) else {
                XCTFail("Das folgende Formularfeld \(nextLabel) fehlt.", file: file, line: line)
                return
            }
            XCTAssertFalse(rowBounds.intersects(nextSelection.bounds(for: page)), "Der Eintrag überdeckt das folgende Formularfeld.", file: file, line: line)
        }
    }
}

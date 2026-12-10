import Foundation

/// Dokumentierte amtliche Tiefenangabe aus einem Peilplan der
/// Wasserstraßen- und Schifffahrtsverwaltung des Bundes (WSV, GeoNutzV).
/// Alle Tiefenwerte liegen nativ im Bezugssystem SKN/LAT vor
/// (positiv = Tiefe unter SKN, negativ = Trockenfallhöhe über SKN).
struct SurveyedDepthRecord: Equatable, Sendable {
    let identifier: String
    let name: String
    /// Maßgebliche Mindesttiefe im Fahrwasser bzw. auf dem Wattenhoch in Metern bezogen auf SKN/LAT.
    let depthMeters: Double
    let calculationMode: WaypointCalculationMode
    let surveyedAt: Date
    let planNumber: String
    let authorityName: String
    let licenseName: String
    let datumLabel: String
    let sourceName: String
    let sourceURL: String?
    let sectionName: String
    let notes: String?

    var directURL: URL? {
        sourceURL.flatMap(URL.init(string:))
    }

    var formattedSurveyMonthYear: String {
        let formatter = DateFormatter()
        formatter.locale = AppDateFormatters.germanLocale
        formatter.timeZone = AppDateFormatters.berlinTimeZone
        formatter.dateFormat = "MM/yyyy"
        return formatter.string(from: surveyedAt)
    }

    /// Kompakter Quellenvermerk gemäß § 3 GeoNutzV.
    var attributionSummary: String {
        "WSV-Peilplan \(planNumber) (\(authorityName), Stand \(formattedSurveyMonthYear), \(datumLabel), \(licenseName))"
    }
}

enum SurveyedDepthCatalog {

    // MARK: - Amtliche Übersichts- & Lizenzlinks (GeoNutzV)

    static let wsvPlantabelleOverviewURL = URL(
        string: "https://bscw.bund.de/pub/bscw.cgi/d87422538/plantabelle_gesamt_emden.pdf"
    )!
    static let wsvWilhelmshavenOverviewURL = URL(
        string: "https://bscw.bund.de/pub/bscw.cgi/166657522"
    )!
    static let geoNutzVURL = URL(
        string: "https://www.gesetze-im-internet.de/geonutzv/GeoNutzV.pdf"
    )!

    /// Quellenvermerk und Veränderungshinweis gemäß § 3 GeoNutzV.
    static let geoNutzVAttributionNotice =
        "© Wasserstraßen- und Schifffahrtsverwaltung des Bundes (WSV) – WSA Ems-Nordsee & WSA Weser-Jade-Nordsee "
        + "(GeoNutzV). Daten verändert: Maßgebliche Mindesttiefen (SKN/LAT) aus amtlichen Peilplänen abgeleitet."

    private static let emsAuthority = "WSA Ems-Nordsee"
    private static let whvAuthority = "WSA Weser-Jade-Nordsee"
    private static let licenseGeoNutzV = "GeoNutzV"
    private static let datumSKNLAT = "SKN/LAT"

    private static func makeDate(_ year: Int, _ month: Int, _ day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        return AppDateFormatters.berlinCalendar.date(from: components) ?? Date(timeIntervalSince1970: 1_786_752_000)
    }

    private static func wsvRecord(
        id: String,
        name: String,
        sknDepth: Double,
        date: (Int, Int, Int),
        planNumber: String,
        authority: String,
        url: String,
        section: String
    ) -> SurveyedDepthRecord {
        let surveyedAt = makeDate(date.0, date.1, date.2)
        let depthStr = String(format: "%+.2f", sknDepth).replacingOccurrences(of: ".", with: ",")
        let monthStr = String(format: "%02d/%04d", date.1, date.0)
        return SurveyedDepthRecord(
            identifier: id,
            name: name,
            depthMeters: sknDepth,
            calculationMode: .meanHighWater,
            surveyedAt: surveyedAt,
            planNumber: planNumber,
            authorityName: authority,
            licenseName: licenseGeoNutzV,
            datumLabel: datumSKNLAT,
            sourceName: "WSV-Peilplan \(planNumber) (\(authority))",
            sourceURL: url,
            sectionName: section,
            notes: "\(depthStr) m SKN/LAT · Plan \(planNumber) (\(authority), Stand \(monthStr), GeoNutzV)"
        )
    }

    // MARK: - Verifizierte amtliche WSV-Peilpläne 2025/2026 (SKN/LAT, GeoNutzV)

    private static let urlBorkum =
        "https://bscw.bund.de/pub/bscw.cgi/d340458061/25-229_2025-460-1_Hornsbalje_mit%20Borkumer%20Wattfahrwasser_Tn.F10a%20-%20O15_F16%20_%20ref.pdf"
    private static let urlOsterems =
        "https://bscw.bund.de/pub/bscw.cgi/d360277235/25-379_425-a-2_Osterems_Tn.%20O42%20-%2038_O54.pdf"
    private static let urlMemmert =
        "https://bscw.bund.de/pub/bscw.cgi/d465140011/26-435_2026-432-1_Karte55_Memmert%20Fahrwasser_TnM20a-M22a.pdf"
    private static let urlJuist =
        "https://bscw.bund.de/pub/bscw.cgi/d465140004/26-436_2026-433-1_Karte56_Juister%20u.%20Nordlandfahrwasser.pdf"
    private static let urlJuisterOst =
        "https://bscw.bund.de/pub/bscw.cgi/d398372299/26-106_2026-434-c-1_Memmertfahrwasser%20Ostaufgang_Tn.%20M22a-B5_M34.pdf"
    private static let urlNorderney =
        "https://bscw.bund.de/pub/bscw.cgi/d334771170/25-212_2025-445-1_Karte58_Riffgat.pdf"
    private static let urlBaltrumBalje =
        "https://bscw.bund.de/pub/bscw.cgi/d409568947/26-164_2026-447-c-1_Baltrumer%20Balje%20Tn.%20D19_B2%20-%20D16.pdf"
    private static let urlBaltrumWFW =
        "https://bscw.bund.de/pub/bscw.cgi/d415514024/26-208_2026-447-d-1_%20Baltrumer%20Wattfahrwasser%20_REF.pdf"
    private static let urlLangeoogZufahrt =
        "https://bscw.bund.de/pub/bscw.cgi/d415513977/26-211_2026-450-1%20Karte%2060-%20Zufahrten%20Langeoog.pdf"
    private static let urlLangeoogWFW =
        "https://bscw.bund.de/pub/bscw.cgi/d338794656/25-238_2025-452-1_Karte%2061_Zufahrt_Langeoog_REF.pdf"
    private static let urlSpiekeroog =
        "https://bscw.bund.de/pub/bscw.cgi/d469502407/26-466_2026-456-1%20Karte%2062%20%20Zufahrten%20Spiekeroog.pdf"
    private static let urlAlteHarle =
        "https://bscw.bund.de/pub/bscw.cgi/d451093302/151_Alte%20Harle_17.08.26_clean.pdf"
    private static let urlWangerooge =
        "https://bscw.bund.de/pub/bscw.cgi/d451093241/150_Zufahrt%20Wangerooge%20Westanleger_17.08.26_clean.pdf"
    private static let urlMinseneroog =
        "https://bscw.bund.de/pub/bscw.cgi/d451093345/152_Minsenerooger%20Wattfahrwasser_17.08.26_clean.pdf"

    static let records: [SurveyedDepthRecord] = [
        wsvRecord(
            id: "borkum_east", name: "Borkumer Wattfahrwasser", sknDepth: -1.40,
            date: (2025, 6, 11), planNumber: "25-229", authority: emsAuthority,
            url: urlBorkum, section: "Borkumer Wattfahrwasser"
        ),
        wsvRecord(
            id: "emshoern_osterems", name: "Osterems (Emshörnrinne)", sknDepth: 4.40,
            date: (2025, 9, 8), planNumber: "25-379", authority: emsAuthority,
            url: urlOsterems, section: "Osterems (Emshörnrinne)"
        ),
        wsvRecord(
            id: "memmert_w", name: "Memmert Wattfahrwasser", sknDepth: -0.80,
            date: (2026, 7, 10), planNumber: "26-435", authority: emsAuthority,
            url: urlMemmert, section: "Memmert Wattfahrwasser"
        ),
        wsvRecord(
            id: "juist_s", name: "Juist-Zufahrt", sknDepth: -0.90,
            date: (2026, 7, 10), planNumber: "26-436", authority: emsAuthority,
            url: urlJuist, section: "Juister Fahrwasser / Zufahrt Juist"
        ),
        wsvRecord(
            id: "juist_approach", name: "Juist-Zufahrt", sknDepth: -0.90,
            date: (2026, 7, 10), planNumber: "26-436", authority: emsAuthority,
            url: urlJuist, section: "Juister Fahrwasser / Zufahrt Juist"
        ),
        wsvRecord(
            id: "norderney_sw", name: "Juister Wattfahrwasser (Ostaufgang)", sknDepth: 0.20,
            date: (2026, 3, 19), planNumber: "26-106", authority: emsAuthority,
            url: urlJuisterOst, section: "Memmertfahrwasser Ostaufgang"
        ),
        wsvRecord(
            id: "watt_norden", name: "Norderneyer Wattfahrwasser", sknDepth: -0.90,
            date: (2025, 5, 14), planNumber: "25-212", authority: emsAuthority,
            url: urlNorderney, section: "Norderneyer Wattfahrwasser"
        ),
        wsvRecord(
            id: "Norderney_Wattenhoch", name: "Norderneyer Wattenhoch", sknDepth: -0.90,
            date: (2025, 5, 14), planNumber: "25-212", authority: emsAuthority,
            url: urlNorderney, section: "Norderneyer Wattfahrwasser"
        ),
        wsvRecord(
            id: "baltrum_s", name: "Baltrum-Zufahrt", sknDepth: -0.40,
            date: (2026, 4, 21), planNumber: "26-164", authority: emsAuthority,
            url: urlBaltrumBalje, section: "Baltrumer Balje"
        ),
        wsvRecord(
            id: "watt_dornum", name: "Baltrumer Wattfahrwasser", sknDepth: -1.50,
            date: (2026, 4, 29), planNumber: "26-208", authority: emsAuthority,
            url: urlBaltrumWFW, section: "Baltrumer Wattfahrwasser"
        ),
        wsvRecord(
            id: "watt_nesskana", name: "Baltrumer Wattfahrwasser", sknDepth: -1.50,
            date: (2026, 4, 29), planNumber: "26-208", authority: emsAuthority,
            url: urlBaltrumWFW, section: "Baltrumer Wattfahrwasser"
        ),
        wsvRecord(
            id: "Baltrum_Wattenhoch", name: "Baltrumer Wattenhoch", sknDepth: -1.50,
            date: (2026, 4, 29), planNumber: "26-208", authority: emsAuthority,
            url: urlBaltrumWFW, section: "Baltrumer Wattfahrwasser"
        ),
        wsvRecord(
            id: "langeoog_s", name: "Langeoog-Zufahrt", sknDepth: -0.50,
            date: (2026, 4, 29), planNumber: "26-211", authority: emsAuthority,
            url: urlLangeoogZufahrt, section: "Zufahrten Langeoog"
        ),
        wsvRecord(
            id: "watt_bensersiel", name: "Langeooger Wattfahrwasser", sknDepth: -1.30,
            date: (2025, 6, 4), planNumber: "25-238", authority: emsAuthority,
            url: urlLangeoogWFW, section: "Langeooger Wattfahrwasser (Prickenweg)"
        ),
        wsvRecord(
            id: "spiekeroog_s", name: "Spiekeroog-Zufahrt", sknDepth: -0.80,
            date: (2026, 8, 29), planNumber: "26-466", authority: emsAuthority,
            url: urlSpiekeroog, section: "Zufahrten Spiekeroog"
        ),
        wsvRecord(
            id: "watt_neuharling", name: "Spiekerooger Wattfahrwasser", sknDepth: -1.10,
            date: (2026, 8, 25), planNumber: "26-466", authority: emsAuthority,
            url: urlSpiekeroog, section: "Spiekerooger Wattfahrwasser (Schillbalje)"
        ),
        wsvRecord(
            id: "watt_harlesiel", name: "Alte Harle Wattfahrwasser", sknDepth: -0.20,
            date: (2026, 8, 17), planNumber: "151", authority: whvAuthority,
            url: urlAlteHarle, section: "Alte Harle Wattfahrwasser"
        ),
        wsvRecord(
            id: "wangerooge_s", name: "Zufahrt Wangerooge Westanleger", sknDepth: 0.60,
            date: (2026, 8, 17), planNumber: "150", authority: whvAuthority,
            url: urlWangerooge, section: "Zufahrt Wangerooge Westanleger"
        ),
        wsvRecord(
            id: "watt_wangerooge", name: "Minsenerooger Wattfahrwasser", sknDepth: -1.00,
            date: (2026, 8, 17), planNumber: "152", authority: whvAuthority,
            url: urlMinseneroog, section: "Minsenerooger Wattfahrwasser"
        )
    ]

    static func record(for identifier: String) -> SurveyedDepthRecord? {
        records.first { $0.identifier.lowercased() == identifier.lowercased() }
    }

    static func displayName(for identifier: String) -> String {
        if let surveyedName = record(for: identifier)?.name { return surveyedName }
        guard identifier.contains("_") else { return identifier }

        let terms = [
            "n": "Nord", "s": "Süd", "e": "Ost", "w": "West",
            "ne": "Nordost", "nw": "Nordwest", "se": "Südost", "sw": "Südwest",
            "mid": "Mitte", "hbr": "Hafen", "appr": "Zufahrt",
            "off": "Außen", "fairway": "Fahrwasser", "watt": "Wattfahrwasser"
        ]
        return identifier.split(separator: "_").map { part in
            let token = String(part).lowercased()
            if let term = terms[token] { return term }
            let suffix = token.dropFirst()
            if suffix.allSatisfy(\.isNumber), !suffix.isEmpty,
               let direction = terms[String(token.prefix(1))] {
                return "\(direction) \(suffix)"
            }
            return String(token.prefix(1)).uppercased() + String(token.dropFirst())
        }.joined(separator: " ")
    }

    /// Ordnet einem Wegpunkt die amtliche WSV-Peilplan-SKN-Tiefe zu, sofern ein Eintrag vorliegt.
    /// Alle WSV-Peilpläne werden nativ im `.meanHighWater`-Modus (SKN/LAT) angewendet.
    static func applying(to waypoint: RouteWaypoint, harbourID: String? = nil) -> RouteWaypoint {
        let key = harbourID ?? waypoint.name
        guard let record = record(for: key) else {
            return waypoint
        }

        // Tiefe Fahrwasserrinnen (>= 3,0 m SKN) dürfen nicht versehentlich durch flache
        // Wattenhoch-Satteltiefen ersetzt werden, wenn ein fremder Schlüssel geprüft wird.
        if (waypoint.chartDepthMeters?.value ?? 0) >= 3.0 && record.depthMeters < 0 {
            return waypoint
        }

        var updated = waypoint
        updated.calculationMode = .meanHighWater
        updated.lottiefeMeters = nil
        updated.chartDepthMeters = SourcedValue(
            value: record.depthMeters,
            source: .catalog,
            sourceNotes: record.attributionSummary,
            surveyedAt: record.surveyedAt,
            sourceURL: record.sourceURL
        )
        if let notes = record.notes {
            updated.notes = updated.notes.isEmpty ? notes : "\(updated.notes); \(notes)"
        }
        return updated
    }
}

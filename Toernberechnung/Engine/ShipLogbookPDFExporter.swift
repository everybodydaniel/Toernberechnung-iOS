import Foundation
import UIKit

/// Unveränderliche Kopie der bereits in der App gespeicherten Stammdaten.
struct ShipLogbookData: Sendable {
    let boatName: String
    let callsign: String
    let draft: String
    let length: String
    let skipperName: String
    let emergencyContacts: [String]

    init(
        boatName: String = "",
        callsign: String = "",
        draft: String = "",
        length: String = "",
        skipperName: String = "",
        emergencyContacts: [String] = []
    ) {
        self.boatName = boatName
        self.callsign = callsign
        self.draft = draft
        self.length = length
        self.skipperName = skipperName
        self.emergencyContacts = emergencyContacts
    }
}

enum ShipLogbookPDFExporter {
    static func export(data: ShipLogbookData) throws -> URL {
        let timestamp = DateFormatter()
        timestamp.locale = Locale(identifier: "en_US_POSIX")
        timestamp.calendar = Calendar(identifier: .gregorian)
        timestamp.timeZone = TimeZone(identifier: "Europe/Berlin")
        timestamp.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "TideNode-Schiffstagebuch-\(timestamp.string(from: Date()))-\(UUID().uuidString).pdf"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        // ISO A4 in PDF-Punkten, unabhängig von der Bildschirmauflösung.
        let page = CGRect(x: 0, y: 0, width: 210 * 72 / 25.4, height: 297 * 72 / 25.4)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Schiffstagebuch - Stammdaten",
            kCGPDFContextCreator as String: "TideNode"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)
        try renderer.writePDF(to: url) { context in
            context.beginPage()
            drawPage(data: data, page: page, context: context.cgContext)
        }
        return url
    }

    private static func drawPage(data: ShipLogbookData, page: CGRect, context: CGContext) {
        UIColor.white.setFill()
        context.fill(page)
        let margin: CGFloat = 42
        let contentWidth = page.width - 2 * margin
        let fieldX = margin + 24
        let fieldWidth = contentWidth - 24
        let rowHeight: CGFloat = 20

        let title = "Schiffstagebuch"
        let titleFont = UIFont.boldSystemFont(ofSize: 27)
        let titleSize = (title as NSString).size(withAttributes: [.font: titleFont])
        let titleX = (page.width - titleSize.width) / 2
        drawText(title, at: CGPoint(x: titleX, y: 35), font: titleFont)
        drawLine(from: CGPoint(x: titleX, y: 67), to: CGPoint(x: titleX + titleSize.width, y: 67), width: 1.2, context: context)

        var y: CGFloat = 100

        func section(_ title: String, suffix: String = "") {
            let font = UIFont.boldSystemFont(ofSize: 14)
            let titleWidth = (title as NSString).size(withAttributes: [.font: font]).width
            drawText(title, at: CGPoint(x: margin, y: y), font: font)
            drawLine(from: CGPoint(x: margin, y: y + 17), to: CGPoint(x: margin + titleWidth, y: y + 17), width: 0.8, context: context)
            if !suffix.isEmpty {
                drawText(suffix, at: CGPoint(x: margin + titleWidth + 6, y: y + 2), font: .systemFont(ofSize: 11))
            }
            y += 24
        }

        func row(_ fields: [Field]) {
            var x = fieldX
            for field in fields {
                let width = fieldWidth * field.fraction
                drawField(field, rect: CGRect(x: x, y: y, width: width, height: rowHeight))
                x += width
            }
            drawLine(from: CGPoint(x: fieldX, y: y + 18), to: CGPoint(x: fieldX + fieldWidth, y: y + 18), width: 0.6, context: context)
            y += rowHeight
        }

        func blankRow(_ value: String = "") {
            row([Field(label: "", value: value)])
        }

        section("Stammdaten")
        row([Field(label: "Bootsname:", value: data.boatName)])
        row([Field(label: "Registrierung bei:")])
        row([Field(label: "Rufzeichen:", value: data.callsign, fraction: 0.5), Field(label: "MMSI-Nr:", fraction: 0.5)])

        y += 18
        section("Angaben zum Boot")
        row([Field(label: "Werft/Hersteller:", fraction: 0.5), Field(label: "Typ:", fraction: 0.5)])
        row([Field(label: "Baujahr:", fraction: 0.27), Field(label: "Länge:", value: metricValue(data.length), unit: "m", fraction: 0.33), Field(label: "Breite:", unit: "m", fraction: 0.4)])
        row([Field(label: "Tiefgang:", value: metricValue(data.draft), unit: "m", fraction: 0.5), Field(label: "Aufbauhöhe/Mast:", unit: "m", fraction: 0.5)])
        row([Field(label: "HIN-Code:", fraction: 0.5), Field(label: "CE-Klasse:", fraction: 0.5)])
        row([Field(label: "Heimathafen/Verein:")])
        row([Field(label: "Verband:")])
        row([Field(label: "Nationalflagge:")])
        row([Field(label: "Versicherung:")])

        y += 18
        section("Eigner")
        row([Field(label: "Name:")])
        row([Field(label: "Anschrift:")])
        row([Field(label: "Persönl. Daten:")])
        blankRow()

        y += 18
        section("Schiffsführer")
        row([Field(label: "Name:", value: data.skipperName)])
        row([Field(label: "Geb.-Datum/Ort:")])
        row([Field(label: "Anschrift:")])
        row([Field(label: "Persönliche Daten:")])
        row([Field(label: "Befähigungsnachweise:")])
        blankRow()

        y += 18
        section("Im Notfall informieren", suffix: "(Namen und Kontaktdaten)")
        for index in 0..<4 {
            blankRow(index < data.emergencyContacts.count ? data.emergencyContacts[index] : "")
        }
    }

    private struct Field {
        let label: String
        var value: String = ""
        var unit: String = ""
        var fraction: CGFloat = 1
    }

    private static func drawField(_ field: Field, rect: CGRect) {
        let labelFont = UIFont.systemFont(ofSize: 12)
        let labelWidth = (field.label as NSString).size(withAttributes: [.font: labelFont]).width
        drawText(field.label, at: rect.origin, font: labelFont)

        let valueX = rect.minX + (field.label.isEmpty ? 0 : labelWidth + 7)
        let unitWidth: CGFloat = field.unit.isEmpty ? 0 : 18
        let valueWidth = max(0, rect.maxX - valueX - unitWidth - 6)
        if !field.value.isEmpty, valueWidth > 0 {
            drawFittedValue(field.value, rect: CGRect(x: valueX, y: rect.minY, width: valueWidth, height: 16))
        }
        if !field.unit.isEmpty {
            drawText(field.unit, at: CGPoint(x: rect.maxX - 14, y: rect.minY), font: labelFont)
        }
    }

    private static func drawFittedValue(_ value: String, rect: CGRect) {
        // Eingebettete Zeilenumbrüche dürfen weder die Vorlage verschieben noch andere Felder überdecken.
        let text = value.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        guard !text.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        var size: CGFloat = 12
        while size > 8.5, (text as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size)]).width > rect.width {
            size -= 0.5
        }
        let font = UIFont.systemFont(ofSize: size)
        let centered = rect.offsetBy(dx: 0, dy: (12 - size) / 2)
        (text as NSString).draw(in: centered, withAttributes: [.font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph])
    }

    private static func metricValue(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let number = Double(trimmed.replacingOccurrences(of: ",", with: ".")), number.isFinite else {
            return trimmed
        }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 3
        return formatter.string(from: NSNumber(value: number)) ?? trimmed
    }

    private static func drawText(_ text: String, at point: CGPoint, font: UIFont) {
        (text as NSString).draw(at: point, withAttributes: [.font: font, .foregroundColor: UIColor.black])
    }

    private static func drawLine(from start: CGPoint, to end: CGPoint, width: CGFloat, context: CGContext) {
        context.setStrokeColor(UIColor.black.cgColor)
        context.setLineWidth(width)
        context.move(to: start)
        context.addLine(to: end)
        context.strokePath()
    }
}

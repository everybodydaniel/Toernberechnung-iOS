import XCTest

final class ShipLogbookPDFUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testShipLogbookCanBeSelectedAndSharedFromLogbook() {
        let app = XCUIApplication()
        app.launchArguments += ["-hasSeenOnboarding", "YES"]
        app.launch()

        let logbook = app.buttons["Logbuch"].firstMatch
        XCTAssertTrue(logbook.waitForExistence(timeout: 30))
        logbook.tap()

        let templateMenu = app.buttons["LogbookPDFTemplateMenu"].firstMatch
        XCTAssertTrue(templateMenu.waitForExistence(timeout: 10))
        templateMenu.tap()
        let voyageOption = app.buttons["ExportBlankLogbookPDF"]
        let shipOption = app.buttons["ExportShipLogbookPDF"]
        XCTAssertTrue(voyageOption.waitForExistence(timeout: 5), "Der bestehende Törnverlauf-Export muss weiter angeboten werden.")
        XCTAssertTrue(shipOption.waitForExistence(timeout: 5), "Die Stammdatenvorlage muss im PDF-Menü auswählbar sein.")

        let menuScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        menuScreenshot.name = "Logbuch-PDF-Auswahl"
        menuScreenshot.lifetime = .keepAlways
        add(menuScreenshot)

        shipOption.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 20), "Die erstellte PDF muss im Teilen-Dialog bereitstehen.")
        let shareScreenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shareScreenshot.name = "Schiffstagebuch-PDF-Teilen"
        shareScreenshot.lifetime = .keepAlways
        add(shareScreenshot)
        let fileName = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", "Schiffstagebuch")).firstMatch
        XCTAssertTrue(fileName.waitForExistence(timeout: 5), "Der Teilen-Dialog muss die Schiffstagebuch-Datei zeigen.")
    }
}

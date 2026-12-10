import XCTest
import CoreLocation
@testable import Toernberechnung

final class PrickenRoutingTests: XCTestCase {

    // MARK: - Alle 56 Hafen-Verbindungen (Topologie, Symmetrie & Umgehung nicht gewählter Häfen)

    func testAll56EastFrisianHarbourPairsAreConnectedSymmetricAndSkipUnselectedHarbours() throws {
        let graph = NauticalFairwayGraph.shared
        XCTAssertTrue(graph.isLoaded, "east_frisia_fairways.json muss geladen sein.")
        XCTAssertEqual(graph.dataset.edges.count, 20)

        let harbours = HarbourOption.options
        XCTAssertEqual(harbours.count, 8)

        var checkedPairs = 0
        for origin in harbours {
            for destination in harbours where destination.id != origin.id {
                checkedPairs += 1
                let forward = try XCTUnwrap(
                    graph.route(fromHarbourID: origin.id, toHarbourID: destination.id),
                    "Fehlende Pricken-Route: \(origin.id) -> \(destination.id)"
                )
                let backward = try XCTUnwrap(
                    graph.route(fromHarbourID: destination.id, toHarbourID: origin.id),
                    "Fehlende Rückroute: \(destination.id) -> \(origin.id)"
                )

                XCTAssertGreaterThan(forward.coordinates.count, 2, "\(origin.id) -> \(destination.id)")
                XCTAssertEqual(forward.totalDistanceNm, backward.totalDistanceNm, accuracy: 0.02,
                               "Hin- und Rückstrecke müssen symmetrisch sein: \(origin.id) <-> \(destination.id)")
                XCTAssertEqual(forward.edgeIDs, backward.edgeIDs.reversed(),
                               "Kantenfolge muss exakt umkehrbar sein: \(origin.id) <-> \(destination.id)")

                // Kein Stichkanal zu einem nicht gewählten Zwischenhafen!
                let unselectedSpurs = Set(harbours.map(\.id)).subtracting([origin.id, destination.id])
                for edgeID in forward.edgeIDs {
                    let edge = try XCTUnwrap(graph.dataset.edges.first { $0.id == edgeID })
                    XCTAssertFalse(unselectedSpurs.contains(edge.fromNodeID),
                                   "Route \(origin.id)->\(destination.id) besucht ungewählten Hafen \(edge.fromNodeID)")
                    XCTAssertFalse(unselectedSpurs.contains(edge.toNodeID),
                                   "Route \(origin.id)->\(destination.id) besucht ungewählten Hafen \(edge.toNodeID)")
                }

                // Jeder Checkpoint liegt exakt (< 5 m) auf der Pricken-Polylinie
                for cp in forward.checkpoints {
                    let minDistMeters = forward.coordinates.map {
                        NauticalFairwayGraph.distanceMeters($0.clCoordinate, cp.coordinate.clCoordinate)
                    }.min() ?? .infinity
                    XCTAssertLessThan(minDistMeters, 5.0, "Checkpoint \(cp.id) liegt nicht exakt auf der Polylinie")
                }

                // Segment-Summe entspricht exakt der Gesamtstrecke
                let segSum = forward.segments.reduce(0.0) { $0 + $1.distanceNm }
                XCTAssertEqual(segSum, forward.totalDistanceNm, accuracy: 0.01)
            }
        }
        XCTAssertEqual(checkedPairs, 56)
    }

    // MARK: - Einheitliche Quelle: RouteExpander, NauticalRouteService & NavigationTracker

    @MainActor
    func testUnifiedPrickenGeometryAcrossRouteExpanderServiceAndNavigationTracker() throws {
        let start = HarbourOption.byID("langeoog_harbor")
        let dest = HarbourOption.byID("norderney_harbor")

        let basePlan = makeHarbourPlan(start: start, destination: dest)
        let expanded = RouteExpander.expandWithFairwayWaypoints(basePlan)

        XCTAssertGreaterThan(expanded.waypoints.count, 2, "Wattenhochs zwischen Langeoog und Norderney müssen eingefügt sein")
        XCTAssertTrue(expanded.waypoints.contains { $0.name == "watt_dornum" })
        XCTAssertTrue(expanded.waypoints.contains { $0.name == "watt_norden" })
        XCTAssertTrue(expanded.legs.allSatisfy { ($0.geometry?.count ?? 0) >= 2 })

        let serviceCoords = NauticalRouteService.shared.calculateRoute(
            from: start.location.coordinate,
            to: dest.location.coordinate
        )
        let trackCoords = expanded.trackCoordinates
        XCTAssertGreaterThan(trackCoords.count, 30)
        XCTAssertEqual(trackCoords.count, serviceCoords.count)

        // NavigationTracker folgt derselben Pricken-Polylinie: Punkt direkt auf der Linie -> XTE ~ 0 m
        let tracker = NavigationTracker()
        tracker.setRoute(expanded, userWaypointIDs: [basePlan.waypoints[0].id, basePlan.waypoints[1].id], plannedSpeedKnots: 6.0)
        let midCoord = trackCoords[trackCoords.count / 2]
        tracker.update(location: CLLocation(latitude: midCoord.latitude, longitude: midCoord.longitude), speedKnots: 6.0)
        XCTAssertLessThan(tracker.crossTrackErrorMeters ?? 999, 5.0)
        XCTAssertFalse(tracker.isOffCourse)
        XCTAssertEqual(tracker.activeWaypointName, dest.name)
    }

    // MARK: - Excel-V2.1-Korrekturen (Anschlussort-Versatz, 12tel-Regel, Stromprofil & Tidenphase)

    func testForecastWaterLevelModeAppliesHighWaterOffsetMinutes() async throws {
        let cal = AppDateFormatters.berlinCalendar
        let hwTime = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 12, minute: 0)))
        let nwBefore = hwTime.addingTimeInterval(-6 * 3_600)
        let nwAfter = hwTime.addingTimeInterval(6 * 3_600)

        let events = [
            TideEvent(time: nwBefore, heightMeters: 0.4, type: "NW", phase: "MT"),
            TideEvent(time: hwTime, heightMeters: 3.0, type: "HW", phase: "MT"),
            TideEvent(time: nwAfter, heightMeters: 0.4, type: "NW", phase: "MT")
        ]
        let provider = ForecastOffsetFixtureProvider(events: events)

        let wpNoOffset = RouteWaypoint(
            id: UUID(), name: "watt_norden", latitude: 53.70, longitude: 7.32,
            tidalReferenceStation: "Norderney", tidalReferenceStationID: "111P",
            highWaterOffsetMinutes: 0,
            meanTidalRangeMeters: nil, meanHighWaterMeters: nil, lottiefeMeters: nil,
            chartDepthMeters: SourcedValue(value: -0.90, source: .catalog, sourceNotes: "WSV-Peilplan 25-212"),
            calculationMode: .meanHighWater, bshWaterLevelCorrectionOverride: nil, manualHighWaterTime: nil,
            notes: "", category: "Wattenhoch", island: nil
        )
        var wpPlus30 = wpNoOffset
        wpPlus30.id = UUID()
        wpPlus30.highWaterOffsetMinutes = 30

        let span = nwBefore ... nwAfter
        let resolved0 = await WaypointTideContext.resolve(
            waypoint: wpNoOffset, plannedArrivalTime: hwTime, travelOffsetHours: 0,
            draftMeters: 1.1, manualCorrectionMeters: 0, searchSpan: span,
            tideDataProvider: provider, confirmedComparisonStationID: nil
        )
        let ctx0 = try XCTUnwrap(resolved0)
        let resolved30 = await WaypointTideContext.resolve(
            waypoint: wpPlus30, plannedArrivalTime: hwTime, travelOffsetHours: 0,
            draftMeters: 1.1, manualCorrectionMeters: 0, searchSpan: span,
            tideDataProvider: provider, confirmedComparisonStationID: nil
        )
        let ctx30 = try XCTUnwrap(resolved30)

        let hw0 = try XCTUnwrap(ctx0.nearestWaypointHighWater(to: hwTime))
        let hw30 = try XCTUnwrap(ctx30.nearestWaypointHighWater(to: hwTime))
        XCTAssertEqual(hw30.timeIntervalSince(hw0), 30 * 60, accuracy: 1.0,
                       "highWaterOffsetMinutes muss im Live-BSH-Modus auf HW-Zeiten angewendet werden")
        XCTAssertEqual(ctx30.meanHighWaterAboveSkn, 3.0, accuracy: 1e-6)

        // Um 12:30 ist bei +30 min Versatz genau HW (3,0 m), bei 0 min bereits ablaufendes Wasser (< 3,0 m)
        let halfHourAfterRefHW = hwTime.addingTimeInterval(30 * 60)
        let h0 = try XCTUnwrap(ctx0.astronomicalCurve?.height(at: halfHourAfterRefHW))
        let h30 = try XCTUnwrap(ctx30.astronomicalCurve?.height(at: halfHourAfterRefHW))
        XCTAssertEqual(h30, 3.0, accuracy: 1e-6)
        XCTAssertLessThan(h0, h30)
    }

    func testRegionalTidalCurrentProfileAndManualCurrentPrecedence() throws {
        let cal = AppDateFormatters.berlinCalendar
        let nw = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 6, minute: 0)))
        let hw = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 7, day: 15, hour: 12, minute: 0)))
        let midFlood = nw.addingTimeInterval(3 * 3_600)

        var eNW = TideEvent(time: nw, heightMeters: 0.4, type: "NW", phase: "MT")
        eNW.currentTimestampIsISO8601 = true
        var eHW = TideEvent(time: hw, heightMeters: 3.0, type: "HW", phase: "MT")
        eHW.currentTimestampIsISO8601 = true

        // Wattenhoch (max 0,4 kn Flut nach 90°) vs. Ems (max 2,0 kn Flut nach 135°)
        let wattLeg = TidalPassageLeg(
            distanceNm: 4.0, speedKnots: 6.0, courseDegrees: 90,
            events: [eNW, eHW], maxCurrentKnots: 0.4, floodDirectionDegrees: 90
        )
        let emsLeg = TidalPassageLeg(
            distanceNm: 12.0, speedKnots: 6.0, courseDegrees: 135,
            events: [eNW, eHW], maxCurrentKnots: 2.0, floodDirectionDegrees: 135
        )
        XCTAssertEqual(wattLeg.speedOverGround(at: midFlood), 6.4, accuracy: 0.05)
        XCTAssertEqual(emsLeg.speedOverGround(at: midFlood), 8.0, accuracy: 0.05)

        // Explizit gesetzter manueller Tidestrom (PDF Punkt 8) hat stets absoluten Vorrang
        let manualLeg = TidalPassageLeg(
            distanceNm: 4.0, speedKnots: 6.0, courseDegrees: 90,
            events: [eNW, eHW], maxCurrentKnots: 2.0, floodDirectionDegrees: 90,
            manualCurrentKnots: -1.5
        )
        XCTAssertEqual(manualLeg.speedOverGround(at: midFlood), 4.5, accuracy: 1e-6)
    }

    func testCombinedForecastPreservesCalendarTidalPhaseAndFormatsLabels() throws {
        let base = Date(timeIntervalSince1970: 1_784_000_000)
        let forecast = [
            TideEvent(time: base, heightMeters: 3.1, type: "HW", phase: nil),
            TideEvent(time: base.addingTimeInterval(6 * 3_600), heightMeters: 0.4, type: "NW", phase: nil)
        ]
        let calendar = [
            TideEvent(time: base.addingTimeInterval(5 * 60), heightMeters: 3.0, type: "HW", phase: "SP"),
            TideEvent(time: base.addingTimeInterval(6 * 3_600 - 3 * 60), heightMeters: 0.5, type: "NW", phase: "SP")
        ]
        let merged = BSHPassageForecastStore.combined(forecast: forecast, calendar: calendar)
        XCTAssertEqual(merged.first?.phase, "SP")
        XCTAssertEqual(PassageWindowSolver.formatTidalPhase("SP"), "Springtide (Sp)")
        XCTAssertEqual(PassageWindowSolver.formatTidalPhase("MT"), "Mitteltide (Mt)")
        XCTAssertEqual(PassageWindowSolver.formatTidalPhase("NP"), "Nipptide (Np)")
    }

    @MainActor
    func testAutomaticWindowSelectionRespectsCurrentTimeTodayAndPrefersDaytimeOnFutureDays() async throws {
        let cal = AppDateFormatters.berlinCalendar
        let hwMorning = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 6, minute: 30)))
        let nwMidday = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12, minute: 30)))
        let hwEvening = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 19, minute: 0)))
        let nwPrev = hwMorning.addingTimeInterval(-6 * 3_600)
        let nwNext = hwEvening.addingTimeInterval(6 * 3_600)
        let hwNext = nwNext.addingTimeInterval(6 * 3_600)

        let events = [
            TideEvent(time: nwPrev, heightMeters: 0.4, type: "NW", phase: "MT"),
            TideEvent(time: hwMorning, heightMeters: 3.1, type: "HW", phase: "MT"),
            TideEvent(time: nwMidday, heightMeters: 0.4, type: "NW", phase: "MT"),
            TideEvent(time: hwEvening, heightMeters: 3.1, type: "HW", phase: "MT"),
            TideEvent(time: nwNext, heightMeters: 0.4, type: "NW", phase: "MT"),
            TideEvent(time: hwNext, heightMeters: 3.1, type: "HW", phase: "MT")
        ]
        let provider = ForecastOffsetFixtureProvider(events: events)

        // Fall 1: Heute um 19:30 Uhr -> Morgenfenster (03:30-09:30) ist abgelaufen, Abendfenster startet ab >= 19:30 Uhr
        let eveningNow = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 19, minute: 30)))
        let vmOpen = RoutePlannerViewModel(tideDataProvider: provider)
        vmOpen.nowProvider = { eveningNow }
        vmOpen.departure = eveningNow
        vmOpen.startHarbourID = "norderney_harbor"
        vmOpen.destinationHarbourID = "baltrum_harbor"
        for _ in 0..<80 where vmOpen.isSearchingWindow || vmOpen.isCalculating {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        let openWin = try XCTUnwrap(vmOpen.passageWindow, "Um 19:30 muss das noch offene Abendfenster automatisch vorgeschlagen werden.")
        XCTAssertGreaterThanOrEqual(openWin.start, eveningNow)
        XCTAssertGreaterThanOrEqual(openWin.recommendedDeparture, eveningNow)

        // Fall 2: Heute um 23:40 Uhr -> kein Abfahrtsfenster mehr möglich heute
        let lateNow = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 23, minute: 40)))
        let vmLate = RoutePlannerViewModel(tideDataProvider: provider)
        vmLate.nowProvider = { lateNow }
        vmLate.departure = lateNow
        vmLate.startHarbourID = "norderney_harbor"
        vmLate.destinationHarbourID = "baltrum_harbor"
        for _ in 0..<80 where vmLate.isSearchingWindow || vmLate.isCalculating {
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        XCTAssertNil(vmLate.passageWindow, "Nach Ablauf aller Fenster darf heute kein abgelaufenes Fenster vorgeschlagen werden.")
        XCTAssertTrue(vmLate.passageWindowMessage?.contains("Heute ist kein") == true)

        // Fall 3: Automatische Auswahl für zukünftigen Tag bevorzugt Tagesfenster (06:00–21:00)
        let nightStart = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 1, minute: 30)))
        let nightEnd = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 5, minute: 30)))
        let dayStart = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 13, minute: 30)))
        let dayEnd = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 6, day: 16, hour: 17, minute: 30)))
        let nightWin = PassageWindowScanner.Window(
            start: nightStart, end: nightEnd, anchoredHighWater: nightStart.addingTimeInterval(7_200),
            bottleneckName: "watt_norden", recommendedDeparture: nightStart.addingTimeInterval(7_200),
            recommendedClearanceMeters: 1.4
        )
        let dayWin = PassageWindowScanner.Window(
            start: dayStart, end: dayEnd, anchoredHighWater: dayStart.addingTimeInterval(7_200),
            bottleneckName: "watt_norden", recommendedDeparture: dayStart.addingTimeInterval(7_200),
            recommendedClearanceMeters: 1.2
        )
        XCTAssertEqual(RoutePlannerViewModel.selectAutomaticWindow(from: [nightWin, dayWin], isToday: false), dayWin)
    }

    @MainActor
    func testBorkumRouteOffersSelectableOuterAlternativeBypassingWattenhoch() throws {
        let borkum = HarbourOption.byID("borkum_harbor")
        let norderney = HarbourOption.byID("norderney_harbor")
        let langeoog = HarbourOption.byID("langeoog_harbor")

        // 1. Borkum -> Norderney bietet beide Varianten: innenrum (Wattfahrwasser) & außenrum (Westerems/Osterems)
        let baseBorkum = makeHarbourPlan(start: borkum, destination: norderney)
        let primaryBorkum = RouteExpander.expandWithFairwayWaypoints(baseBorkum)
        let alternatives = RouteExpander.buildAlternatives(for: baseBorkum, primaryPlan: primaryBorkum)

        XCTAssertEqual(alternatives.count, 2)
        let inshore = try XCTUnwrap(alternatives.first { $0.id == "borkum_inshore" })
        let outer = try XCTUnwrap(alternatives.first { $0.id == "borkum_outer" })

        XCTAssertTrue(inshore.plan.waypoints.contains { $0.name == "borkum_east" }, "Innenrum-Route muss Borkumer Wattenhoch enthalten.")
        XCTAssertFalse(outer.plan.waypoints.contains { $0.name == "borkum_east" }, "Außenrum-Route muss das Borkumer Wattenhoch umgehen.")
        XCTAssertGreaterThan(outer.distanceNm, inshore.distanceNm + 8.0)
        XCTAssertLessThan(outer.distanceNm, inshore.distanceNm + 12.5)

        // 2. Langeoog -> Norderney (kein Borkumer WFW) erzeugt keine unnötigen Alternativen
        let baseLangeoog = makeHarbourPlan(start: langeoog, destination: norderney)
        let primaryLangeoog = RouteExpander.expandWithFairwayWaypoints(baseLangeoog)
        XCTAssertTrue(RouteExpander.buildAlternatives(for: baseLangeoog, primaryPlan: primaryLangeoog).isEmpty)

        // 3. ViewModel schaltet zwischen Innenrum und Außenrum sauber um
        let vm = RoutePlannerViewModel(tideDataProvider: MockTideDataProvider())
        vm.startHarbourID = borkum.id
        vm.destinationHarbourID = norderney.id
        XCTAssertEqual(vm.routeAlternatives.count, 2)
        XCTAssertEqual(vm.selectedAlternativeID, "borkum_inshore")
        XCTAssertTrue(vm.routePlan?.waypoints.contains { $0.name == "borkum_east" } == true)

        vm.selectRouteAlternative(id: "borkum_outer")
        XCTAssertEqual(vm.selectedAlternativeID, "borkum_outer")
        XCTAssertFalse(vm.routePlan?.waypoints.contains { $0.name == "borkum_east" } == true)

        vm.selectRouteAlternative(id: "borkum_inshore")
        XCTAssertEqual(vm.selectedAlternativeID, "borkum_inshore")
        XCTAssertTrue(vm.routePlan?.waypoints.contains { $0.name == "borkum_east" } == true)
    }

    // MARK: - Hilfsmethoden

    private func makeHarbourPlan(start: HarbourOption, destination: HarbourOption) -> RoutePlan {
        let wp1 = RouteWaypoint(
            id: UUID(), name: start.name, latitude: start.latitude, longitude: start.longitude,
            tidalReferenceStation: start.tideStationName, tidalReferenceStationID: start.tideStationID,
            highWaterOffsetMinutes: 0, meanTidalRangeMeters: nil, meanHighWaterMeters: nil, lottiefeMeters: nil,
            chartDepthMeters: SourcedValue(value: start.chartDepth, source: .catalog, sourceNotes: nil),
            calculationMode: .meanHighWater, bshWaterLevelCorrectionOverride: nil, manualHighWaterTime: nil,
            notes: "", category: "Hafen", island: nil
        )
        let wp2 = RouteWaypoint(
            id: UUID(), name: destination.name, latitude: destination.latitude, longitude: destination.longitude,
            tidalReferenceStation: destination.tideStationName, tidalReferenceStationID: destination.tideStationID,
            highWaterOffsetMinutes: 0, meanTidalRangeMeters: nil, meanHighWaterMeters: nil, lottiefeMeters: nil,
            chartDepthMeters: SourcedValue(value: destination.chartDepth, source: .catalog, sourceNotes: nil),
            calculationMode: .meanHighWater, bshWaterLevelCorrectionOverride: nil, manualHighWaterTime: nil,
            notes: "", category: "Hafen", island: nil
        )
        return RoutePlan(
            id: UUID(), date: Date(), routeName: "\(start.name) → \(destination.name)",
            plannedStartTime: Date(), waypoints: [wp1, wp2],
            legs: [RouteLeg(id: UUID(), fromWaypointID: wp1.id, toWaypointID: wp2.id,
                            distanceNm: 0, courseDegrees: nil, speedThroughWaterKnots: 6.0, tidalCurrentKnots: 0)],
            bshWaterLevelCorrectionMeters: 0, tidalStateLabel: "Test"
        )
    }
}

private final class ForecastOffsetFixtureProvider: TideDataProvider {
    let events: [TideEvent]
    init(events: [TideEvent]) { self.events = events }
    var usesForecastWaterLevels: Bool { true }
    func routeEvents(for waypoint: RouteWaypoint, covering span: ClosedRange<Date>) async throws -> [TideEvent] { events }
    func tidalEvents(for stationID: String, covering span: ClosedRange<Date>) async throws -> [TideEvent] { events }
    func highWaters(for stationID: String, around date: Date) async throws -> [TideEvent] { events.filter { $0.type == "HW" } }
    func meanTidalRange(for stationID: String) async throws -> Double? { nil }
    func meanHighWater(for stationID: String) async throws -> Double? { nil }
    func stationReference(for stationID: String, around date: Date) async throws -> TideStationReference? { nil }
    func waterLevelCorrection(for stationID: String, at highWaterTime: Date, confirmedComparisonStationID: String?) async -> WaterLevelCorrectionResolution {
        .unavailable(stationID: stationID, detail: "Fixture")
    }
}

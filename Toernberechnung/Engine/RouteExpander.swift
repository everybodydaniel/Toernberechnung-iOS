import Foundation
import CoreLocation

// MARK: - Erweiterung der Route
//
// Fügt benannte Wattenhoch- und Fahrwasser-Prüfpunkte sowie die exakte
// IALA-A-Pricken-Geometrie (`RouteLeg.geometry`) zwischen den gewählten
// Häfen ein. Karte, Tiefen-/Tidenberechnung und aktive GPS-Navigation
// arbeiten dadurch auf exakt derselben Routenlinie.

enum RouteExpander {

    /// Erweitert den Routenplan um Pricken-Abschnitte, reale Distanzen,
    /// revierrealistische Stromprofile und WSV-Peilplan-Wattenhochs.
    static func expandWithFairwayWaypoints(
        _ plan: RoutePlan,
        excludingEdgeIDs: Set<String> = []
    ) -> RoutePlan {
        guard plan.waypoints.count >= 2 else { return plan }

        var newWaypoints: [RouteWaypoint] = []
        var newLegs: [RouteLeg] = []
        let defaultSpeed: Double = plan.legs.first?.speedThroughWaterKnots ?? 6.0

        for i in 0 ..< plan.waypoints.count - 1 {
            let fromWP = plan.waypoints[i]
            let toWP = plan.waypoints[i + 1]
            let originalLeg = i < plan.legs.count ? plan.legs[i] : nil
            let speed = originalLeg?.speedThroughWaterKnots ?? defaultSpeed
            let manualCurrent = originalLeg?.tidalCurrentKnots ?? 0

            if newWaypoints.isEmpty { newWaypoints.append(fromWP) }

            let fromCoord = coordinate(for: fromWP)
            let toCoord = coordinate(for: toWP)

            if let fairway = NauticalFairwayGraph.shared.route(
                from: fromCoord,
                to: toCoord,
                excludingEdgeIDs: excludingEdgeIDs
            ), !fairway.segments.isEmpty {
                appendFairwaySegments(
                    fairway: fairway,
                    fromWP: fromWP,
                    toWP: toWP,
                    speed: speed,
                    manualCurrent: manualCurrent,
                    waypoints: &newWaypoints,
                    legs: &newLegs
                )
                continue
            }

            // Fallback außerhalb des ostfriesischen Fahrwassernetzes.
            let fairwayPath = NauticalRouter.route(from: fromCoord, to: toCoord)
            guard !fairwayPath.isEmpty else {
                var incomplete = plan
                incomplete.legs = []
                return incomplete
            }
            appendFallbackPath(
                fairwayPath: fairwayPath,
                fromWP: fromWP,
                toWP: toWP,
                speed: speed,
                manualCurrent: manualCurrent,
                waypoints: &newWaypoints,
                legs: &newLegs
            )
        }

        var expanded = plan
        expanded.waypoints = newWaypoints
        expanded.legs = newLegs
        return expanded
    }

    /// Ermittelt verfügbare nautische Alternativrouten (z. B. innenrum über das Borkumer Wattfahrwasser
    /// vs. außenrum um Borkum über Westerems & Osterems). Gibt eine leere Liste zurück, wenn nur ein
    /// sinnvolles Fahrwasser existiert.
    static func buildAlternatives(
        for basePlan: RoutePlan,
        primaryPlan: RoutePlan
    ) -> [RouteAlternativeOption] {
        guard basePlan.waypoints.count >= 2 else { return [] }
        let graph = NauticalFairwayGraph.shared

        var usesBorkumInshore = false
        for i in 0 ..< basePlan.waypoints.count - 1 {
            let fromCoord = coordinate(for: basePlan.waypoints[i])
            let toCoord = coordinate(for: basePlan.waypoints[i + 1])
            if let fairway = graph.route(from: fromCoord, to: toCoord),
               fairway.edgeIDs.contains(NauticalFairwayGraph.borkumInshoreEdgeID) {
                usesBorkumInshore = true
                break
            }
        }
        guard usesBorkumInshore else { return [] }

        let outerPlan = expandWithFairwayWaypoints(
            basePlan,
            excludingEdgeIDs: [NauticalFairwayGraph.borkumInshoreEdgeID]
        )
        guard !outerPlan.legs.isEmpty else { return [] }

        let inshoreDist = primaryPlan.legs.reduce(0.0) { $0 + $1.distanceNm }
        let outerDist = outerPlan.legs.reduce(0.0) { $0 + $1.distanceNm }
        guard abs(outerDist - inshoreDist) > 1.0 else { return [] }

        let inshoreOption = RouteAlternativeOption(
            id: "borkum_inshore",
            title: "Wattfahrwasser",
            detail: "Innenrum · Borkumer WFW (-1,40 m SKN)",
            plan: primaryPlan,
            distanceNm: inshoreDist,
            labelCoordinate: RouteCoordinate(latitude: 53.5920, longitude: 6.7960)
        )
        let outerOption = RouteAlternativeOption(
            id: "borkum_outer",
            title: "Außenrum Borkum",
            detail: "Westerems & Osterems · tief, ohne Wattenhoch",
            plan: outerPlan,
            distanceNm: outerDist,
            labelCoordinate: RouteCoordinate(latitude: 53.6350, longitude: 6.6700)
        )
        return [inshoreOption, outerOption]
    }

    // MARK: - Einheitliche Pricken-Expansion

    private static func appendFairwaySegments(
        fairway: FairwayRoute,
        fromWP: RouteWaypoint,
        toWP: RouteWaypoint,
        speed: Double,
        manualCurrent: Double,
        waypoints: inout [RouteWaypoint],
        legs: inout [RouteLeg]
    ) {
        var previousWP = fromWP
        let fromCoord = coordinate(for: fromWP)
        let toCoord = coordinate(for: toWP)

        for (segIdx, segment) in fairway.segments.enumerated() {
            let isFinalSegment = segIdx == fairway.segments.count - 1
            var targetWP: RouteWaypoint

            if let cp = segment.endCheckpoint, !isFinalSegment {
                let anchor = nearestUserWaypoint(to: cp.coordinate.clCoordinate, candidates: [fromWP, toWP])
                targetWP = synthesizeCheckpointWaypoint(cp, inheritFrom: anchor)
            } else {
                targetWP = toWP
            }

            // Start-/Endpunkt der Abschnittsgeometrie exakt an Hafenkoordinaten anbinden.
            var geom = segment.coordinates
            if segIdx == 0, !geom.isEmpty {
                geom[0] = RouteCoordinate(fromCoord)
            }
            if isFinalSegment, !geom.isEmpty {
                geom[geom.count - 1] = RouteCoordinate(toCoord)
            }

            waypoints.append(targetWP)
            legs.append(RouteLeg(
                id: UUID(),
                fromWaypointID: previousWP.id,
                toWaypointID: targetWP.id,
                distanceNm: segment.distanceNm,
                courseDegrees: segment.courseDegrees,
                speedThroughWaterKnots: speed,
                tidalCurrentKnots: manualCurrent,
                geometry: geom,
                maxTidalCurrentKnots: segment.maxCurrentKnots,
                floodDirectionDegrees: segment.floodDirectionDegrees
            ))
            previousWP = targetWP
        }
    }

    private static func synthesizeCheckpointWaypoint(
        _ cp: ResolvedFairwayCheckpoint,
        inheritFrom anchor: RouteWaypoint
    ) -> RouteWaypoint {
        let station = BSHTideStationCatalog.station(id: cp.tideStationID)
        let stationName = station?.name ?? anchor.tidalReferenceStation

        let base = RouteWaypoint(
            id: UUID(),
            name: cp.id,
            latitude: cp.coordinate.latitude,
            longitude: cp.coordinate.longitude,
            tidalReferenceStation: stationName,
            tidalReferenceStationID: cp.tideStationID,
            highWaterOffsetMinutes: cp.hwOffsetMinutes,
            meanTidalRangeMeters: anchor.meanTidalRangeMeters,
            meanHighWaterMeters: anchor.meanHighWaterMeters,
            lottiefeMeters: nil,
            chartDepthMeters: SourcedValue(
                value: cp.chartDepthMeters,
                source: .catalog,
                sourceNotes: "WSV-Peilplan (SKN/LAT)"
            ),
            calculationMode: .meanHighWater,
            bshWaterLevelCorrectionOverride: nil,
            manualHighWaterTime: nil,
            notes: cp.name,
            category: cp.isBottleneck ? "Wattenhoch" : "Fahrwasser",
            island: nil
        )
        return SurveyedDepthCatalog.applying(to: base, harbourID: cp.id)
    }

    // MARK: - Fallback außerhalb Ostfrieslands

    private static func appendFallbackPath(
        fairwayPath: [NauticalRouter.Waypoint],
        fromWP: RouteWaypoint,
        toWP: RouteWaypoint,
        speed: Double,
        manualCurrent: Double,
        waypoints: inout [RouteWaypoint],
        legs: inout [RouteLeg]
    ) {
        let fromCoord = coordinate(for: fromWP)
        let toCoord = coordinate(for: toWP)

        let interiorFairway = fairwayPath.filter { wp in
            let coord = CLLocationCoordinate2D(latitude: wp.lat, longitude: wp.lon)
            return !isClose(coord, fromCoord) && !isClose(coord, toCoord)
        }

        var legPath: [RouteWaypoint] = interiorFairway.map { fw in
            let anchor = nearestUserWaypoint(to: fw.coordinate, candidates: [fromWP, toWP])
            return synthesizeLegacyWaypoint(fairway: fw, inheritFrom: anchor)
        }
        legPath.append(toWP)

        var previousWP = fromWP
        var previousCoord = fromCoord

        for wp in legPath {
            let coord = coordinate(for: wp)
            let distNm = NauticalRouter.haversineNm(previousCoord, coord)
            let course = NauticalFairwayGraph.bearingDegrees(
                from: RouteCoordinate(previousCoord),
                to: RouteCoordinate(coord)
            )
            waypoints.append(wp)
            legs.append(RouteLeg(
                id: UUID(),
                fromWaypointID: previousWP.id,
                toWaypointID: wp.id,
                distanceNm: distNm,
                courseDegrees: course,
                speedThroughWaterKnots: speed,
                tidalCurrentKnots: manualCurrent,
                geometry: [RouteCoordinate(previousCoord), RouteCoordinate(coord)]
            ))
            previousWP = wp
            previousCoord = coord
        }
    }

    private static func synthesizeLegacyWaypoint(
        fairway: NauticalRouter.Waypoint,
        inheritFrom anchor: RouteWaypoint
    ) -> RouteWaypoint {
        let fwCoord = CLLocationCoordinate2D(latitude: fairway.lat, longitude: fairway.lon)
        let closestStation = BSHTideStationCatalog.stations.min { s1, s2 in
            NauticalRouter.haversineNm(fwCoord, s1.coordinate) < NauticalRouter.haversineNm(fwCoord, s2.coordinate)
        }
        let stationID = fairway.tideStationID ?? closestStation?.id ?? anchor.tidalReferenceStationID
        let stationName = closestStation?.name ?? anchor.tidalReferenceStation

        let base = RouteWaypoint(
            id: UUID(),
            name: fairway.id,
            latitude: fairway.lat,
            longitude: fairway.lon,
            tidalReferenceStation: stationName,
            tidalReferenceStationID: stationID,
            highWaterOffsetMinutes: fairway.hwOffsetMinutes,
            meanTidalRangeMeters: anchor.meanTidalRangeMeters,
            meanHighWaterMeters: anchor.meanHighWaterMeters,
            lottiefeMeters: nil,
            chartDepthMeters: SourcedValue(
                value: fairway.chartDepth,
                source: .catalog,
                sourceNotes: "NauticalRouter LAT Kartentiefe"
            ),
            calculationMode: .meanHighWater,
            bshWaterLevelCorrectionOverride: nil,
            manualHighWaterTime: nil,
            notes: "Fahrwasser-Knoten",
            category: "Fahrwasser",
            island: nil
        )
        return SurveyedDepthCatalog.applying(to: base, harbourID: fairway.id)
    }

    // MARK: - Hilfsfunktionen

    private static func coordinate(for wp: RouteWaypoint) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: wp.latitude ?? 0, longitude: wp.longitude ?? 0)
    }

    private static func isClose(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Bool {
        abs(a.latitude - b.latitude) < 0.004 && abs(a.longitude - b.longitude) < 0.006
    }

    private static func nearestUserWaypoint(
        to target: CLLocationCoordinate2D,
        candidates: [RouteWaypoint]
    ) -> RouteWaypoint {
        candidates.min { lhs, rhs in
            NauticalRouter.haversineNm(coordinate(for: lhs), target)
                < NauticalRouter.haversineNm(coordinate(for: rhs), target)
        } ?? candidates[0]
    }
}

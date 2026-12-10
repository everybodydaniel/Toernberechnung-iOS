import SwiftUI
import MapKit
import CoreLocation
import UIKit

// MARK: - CompactMapView
//
// Seekarte mit zwei Kachelebenen:
//   1. OSM-Raster als Grundkarte (`canReplaceMapContent=true`).
//      Ersetzt Apples Grundkarte samt deren zusätzlichen Ortsmarkierungen.
//   2. Transparente OpenSeaMap-Kacheln mit Seezeichen über der Grundkarte.
//
// Die geplante Routenlinie verbindet die gewählten Stopps über
// `NauticalRouteService`. `PathSmoother` prüft die geglättete Route
// gegen die Wassermaske, bevor ihre Koordinaten gezeichnet werden.
//
// Schutzgebiete der Befahrensverordnung erscheinen als rote, durchscheinende
// Polygone. Die Routenführung verwendet dieselben Gebiete zur Umfahrung.
//
// Die OSMF begrenzt die Nutzung der OSM-Rasterkacheln. Bei größerem
// Abrufvolumen muss ein geeigneter Kachelanbieter verwendet werden.

struct CompactMapView: UIViewRepresentable {

    let start: HarbourOption?
    let destination: HarbourOption?
    var routePlan: RoutePlan?
    var waypointResults: [WaypointCalculationResult]?
    /// `true` während der Törnaufzeichnung mit `ActiveVoyageManager`.
    /// Die Karte folgt der Position und Kompassrichtung und zeigt den Standortpunkt.
    var voyageActive: Bool = false
    /// Aktueller Fahrtverlauf des aufgezeichneten Törns.
    /// Liegt als dünne orange Linie über der geplanten Route.
    var breadcrumbCoordinates: [CLLocationCoordinate2D] = []
    /// Optionale Koordinate zum Zentrieren und Hervorheben, z. B. aus einer nautischen Warnung.
    var focusCoordinate: CLLocationCoordinate2D?
    var focusWarning: MaritimeWarning?
    var onSelectWarning: ((MaritimeWarning) -> Void)?
    /// Wählbare Alternativrouten (z. B. Borkumer Wattfahrwasser vs. Außenrum über Westerems/Osterems).
    var alternativeRoutes: [RouteAlternativeOption] = []
    var selectedAlternativeID: String?
    var onSelectAlternative: ((String) -> Void)?

    // MARK: - UIViewRepresentable

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.mapType = .mutedStandard
        map.showsBuildings = false
        map.pointOfInterestFilter = .excludingAll
        map.isRotateEnabled = true
        map.isPitchEnabled = false

        Self.installBaseAndSeamarkOverlays(on: map)
        Self.installProtectedZoneOverlays(on: map)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleMapTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = context.coordinator
        map.addGestureRecognizer(tap)

        // Anfänglicher Mittelpunkt.
        let center: CLLocationCoordinate2D
        if let start, let destination {
            center = CLLocationCoordinate2D(
                latitude: (start.latitude + destination.latitude) / 2,
                longitude: (start.longitude + destination.longitude) / 2
            )
        } else {
            center = CLLocationCoordinate2D(latitude: 53.66, longitude: 7.32)
        }
        let span = MKCoordinateSpan(latitudeDelta: 0.6, longitudeDelta: 0.9)
        map.setRegion(MKCoordinateRegion(center: center, span: span), animated: false)

        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.update(
            map: map,
            start: start,
            destination: destination,
            routePlan: routePlan,
            waypointResults: waypointResults,
            voyageActive: voyageActive,
            breadcrumbCoordinates: breadcrumbCoordinates,
            focusCoordinate: focusCoordinate,
            focusWarning: focusWarning,
            onSelectWarning: onSelectWarning,
            alternativeRoutes: alternativeRoutes,
            selectedAlternativeID: selectedAlternativeID,
            onSelectAlternative: onSelectAlternative
        )
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    // MARK: - Gemeinsamer Aufbau der Kachel- und Gebietsebenen

    fileprivate static func installBaseAndSeamarkOverlays(on map: MKMapView) {
        // OSM-Raster ersetzt Apples Grundkarte samt Ortsmarkierungen
        // und entspricht dadurch der OpenSeaMap-Darstellung im Web.
        let base = IdentifiedMapTileOverlay(urlTemplate: "https://tile.openstreetmap.org/{z}/{x}/{y}.png")
        base.canReplaceMapContent = true
        base.maximumZ = 19
        base.minimumZ = 0
        map.addOverlay(base, level: .aboveRoads)

        // OpenSeaMap-Seezeichen darüber anzeigen.
        let seamark = IdentifiedMapTileOverlay(urlTemplate: "https://tiles.openseamap.org/seamark/{z}/{x}/{y}.png")
        seamark.canReplaceMapContent = false
        seamark.maximumZ = 18
        seamark.minimumZ = 0
        map.addOverlay(seamark, level: .aboveLabels)
    }

    fileprivate static func installProtectedZoneOverlays(on map: MKMapView) {
        for zone in ProtectedZoneCatalog.zones {
            var coords = zone.outerRing
            let polygon = MKPolygon(coordinates: &coords, count: coords.count)
            polygon.title = zone.name
            polygon.subtitle = zone.seasonal ? "seasonal" : "year_round"
            // Oberhalb von Straßen, damit die Grundkarte durch die Füllung sichtbar bleibt,
            // aber unterhalb der Beschriftungen. Die Route auf .aboveLabels bleibt
            // so klar über dem Gebiet erkennbar.
            map.addOverlay(polygon, level: .aboveRoads)
        }
    }

    // MARK: - Koordinator (MKMapViewDelegate)

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {

        private var lastRouteKey: String = ""
        private var lastEndpointKey: String = ""
        private var lastFocusCoordinate: CLLocationCoordinate2D?
        var onSelectWarning: ((MaritimeWarning) -> Void)?
        var onSelectAlternative: ((String) -> Void)?
        private var activeTrackForHitTest: [CLLocationCoordinate2D] = []
        private var inactiveAlternativesForHitTest: [(id: String, coords: [CLLocationCoordinate2D])] = []

        /// Gespeichert, damit nach Fertigstellung der SeaMask die letzte Route neu gezeichnet werden kann.
        private weak var lastMap: MKMapView?
        private var lastInputs: DrawInputs?

        private struct DrawInputs {
            let start: HarbourOption?
            let destination: HarbourOption?
            let routePlan: RoutePlan?
            let waypointResults: [WaypointCalculationResult]?
            let voyageActive: Bool
            let breadcrumbCoordinates: [CLLocationCoordinate2D]
            let focusCoordinate: CLLocationCoordinate2D?
            let focusWarning: MaritimeWarning?
            let alternativeRoutes: [RouteAlternativeOption]
            let selectedAlternativeID: String?
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handleMapTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let map = lastMap,
                  let inputs = lastInputs,
                  !inputs.voyageActive,
                  !inactiveAlternativesForHitTest.isEmpty else { return }

            let tapPoint = recognizer.location(in: map)
            let activeDistance = Self.screenDistance(from: tapPoint, to: activeTrackForHitTest, on: map)
            var bestAlt: (id: String, dist: CGFloat)?
            for alt in inactiveAlternativesForHitTest {
                let d = Self.screenDistance(from: tapPoint, to: alt.coords, on: map)
                if d <= 26, (bestAlt == nil || d < bestAlt!.dist) {
                    bestAlt = (alt.id, d)
                }
            }
            if let bestAlt, bestAlt.dist + 4 < activeDistance {
                onSelectAlternative?(bestAlt.id)
            }
        }

        override init() {
            super.init()
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(seaMaskDidBecomeReady),
                name: .seaMaskDidBecomeReady,
                object: nil
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        /// Zeichnet die letzte Route nach Aufbau der SeaMask erneut. Zuvor kann
        /// `calculateMultiStopRoute` ersatzweise gerade Verbindungen `[start, end]`
        /// liefern. Die Aktualisierung ersetzt sie durch die A*-Route.
        @objc private func seaMaskDidBecomeReady() {
            // Wird von `NauticalRouteService.buildSeaMask` auf dem Hauptthread gemeldet.
            MainActor.assumeIsolated {
                guard let map = lastMap, let inputs = lastInputs else { return }
                lastRouteKey = "" // Neubau der Routenlinie auslösen
                update(
                    map: map,
                    start: inputs.start,
                    destination: inputs.destination,
                    routePlan: inputs.routePlan,
                    waypointResults: inputs.waypointResults,
                    voyageActive: inputs.voyageActive,
                    breadcrumbCoordinates: inputs.breadcrumbCoordinates,
                    focusCoordinate: inputs.focusCoordinate,
                    focusWarning: inputs.focusWarning,
                    onSelectWarning: onSelectWarning,
                    alternativeRoutes: inputs.alternativeRoutes,
                    selectedAlternativeID: inputs.selectedAlternativeID,
                    onSelectAlternative: onSelectAlternative
                )
            }
        }

        // MARK: Darstellung

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay {
                let renderer = MKTileOverlayRenderer(tileOverlay: tile)
                renderer.alpha = 1.0
                return renderer
            }
            if let polygon = overlay as? MKPolygon {
                // Schutzgebiete mit roter Füllung, damit die Sperrfläche erkennbar bleibt.
                // Saisonale allgemeine Schutzgebiete erhalten einen gestrichelten Rand,
                // ganzjährige Sperrungen einen durchgezogenen Rand.
                let renderer = MKPolygonRenderer(polygon: polygon)
                let isSeasonal = polygon.subtitle == "seasonal"
                renderer.fillColor = UIColor.systemRed.withAlphaComponent(isSeasonal ? 0.10 : 0.18)
                renderer.strokeColor = UIColor.systemRed.withAlphaComponent(0.85)
                renderer.lineWidth = 1
                if isSeasonal { renderer.lineDashPattern = [4, 3] }
                return renderer
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                // Der Abschnittsstatus wird über `title` der Routenlinie weitergegeben.
                // MKPolyline erfüllt MKAnnotation und lässt sich in Swift nicht
                // zuverlässig durch eine eigene Unterklasse erweitern.
                if polyline.title == "breadcrumb" {
                    renderer.strokeColor = UIColor.systemOrange.withAlphaComponent(0.85)
                    renderer.lineWidth = 3
                    renderer.lineDashPattern = [2, 4] // gestrichelte Fahrtspur
                } else if polyline.title?.hasPrefix("alternative:") == true {
                    renderer.strokeColor = UIColor(red: 0.28, green: 0.48, blue: 0.82, alpha: 0.52)
                    renderer.lineWidth = 4.5
                } else {
                    let status: WaypointStatus = polyline.title.flatMap(WaypointStatus.init(rawValue:)) ?? .go
                    renderer.strokeColor = Self.routeUIColor(for: status)
                    renderer.lineWidth = 5.5
                }
                renderer.lineCap = .round
                renderer.lineJoin = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        // MARK: Ansichten für Kartenmarkierungen

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            if let warningPin = annotation as? WarningPinAnnotation {
                let reuseID = "pin-warning"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                    ?? MKAnnotationView(annotation: warningPin, reuseIdentifier: reuseID)
                view.annotation = warningPin
                let config = UIImage.SymbolConfiguration(pointSize: 26, weight: .bold)
                let iconName = warningPin.warning?.severity.systemImage ?? "exclamationmark.triangle.fill"
                let tintColor: UIColor = {
                    guard let sev = warningPin.warning?.severity else { return .systemOrange }
                    switch sev {
                    case .hazard: return .systemRed
                    case .warning: return .systemOrange
                    case .notice: return .systemTeal
                    }
                }()
                view.image = UIImage(systemName: iconName, withConfiguration: config)?
                    .withTintColor(tintColor, renderingMode: .alwaysOriginal)
                view.canShowCallout = false
                view.centerOffset = CGPoint(x: 0, y: -12)
                return view
            }
            if let altPin = annotation as? RouteAlternativeAnnotation {
                let reuseID = "pin-route-alternative"
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                    ?? MKAnnotationView(annotation: altPin, reuseIdentifier: reuseID)
                view.annotation = altPin
                view.image = Self.alternativePillImage(text: altPin.labelText)
                view.canShowCallout = false
                view.centerOffset = CGPoint(x: 0, y: -(view.image?.size.height ?? 24) / 2)
                return view
            }
            guard let pin = annotation as? RoutePinAnnotation else { return nil }

            let reuseID = "pin-\(pin.kind.rawValue)"
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: reuseID)
                ?? MKAnnotationView(annotation: pin, reuseIdentifier: reuseID)
            view.annotation = pin
            view.image = Self.markerImage(for: pin.kind, status: pin.status, wukText: pin.wukText)
            view.canShowCallout = true
            view.centerOffset = CGPoint(x: 0, y: -view.image!.size.height / 2)
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let warningPin = view.annotation as? WarningPinAnnotation, let warning = warningPin.warning {
                onSelectWarning?(warning)
                mapView.deselectAnnotation(warningPin, animated: false)
            } else if let altPin = view.annotation as? RouteAlternativeAnnotation {
                onSelectAlternative?(altPin.alternativeID)
                mapView.deselectAnnotation(altPin, animated: false)
            }
        }

        // MARK: Einstieg zur Aktualisierung

        @MainActor
        func update(
            map: MKMapView,
            start: HarbourOption?,
            destination: HarbourOption?,
            routePlan: RoutePlan?,
            waypointResults: [WaypointCalculationResult]?,
            voyageActive: Bool,
            breadcrumbCoordinates: [CLLocationCoordinate2D],
            focusCoordinate: CLLocationCoordinate2D? = nil,
            focusWarning: MaritimeWarning? = nil,
            onSelectWarning: ((MaritimeWarning) -> Void)? = nil,
            alternativeRoutes: [RouteAlternativeOption] = [],
            selectedAlternativeID: String? = nil,
            onSelectAlternative: ((String) -> Void)? = nil
        ) {
            self.onSelectWarning = onSelectWarning
            self.onSelectAlternative = onSelectAlternative
            // Letzte Eingaben speichern, damit die Route nach Fertigstellung
            // der SeaMask erneut gezeichnet werden kann.
            lastMap = map
            lastInputs = DrawInputs(
                start: start,
                destination: destination,
                routePlan: routePlan,
                waypointResults: waypointResults,
                voyageActive: voyageActive,
                breadcrumbCoordinates: breadcrumbCoordinates,
                focusCoordinate: focusCoordinate,
                focusWarning: focusWarning,
                alternativeRoutes: alternativeRoutes,
                selectedAlternativeID: selectedAlternativeID
            )

            // Falls vorhanden, auf die Koordinate der Warnung zentrieren
            if let focus = focusCoordinate, focusWarning != nil {
                let isNew = lastFocusCoordinate == nil ||
                    abs(lastFocusCoordinate!.latitude - focus.latitude) > 0.0001 ||
                    abs(lastFocusCoordinate!.longitude - focus.longitude) > 0.0001
                if isNew {
                    lastFocusCoordinate = focus
                    let span = MKCoordinateSpan(latitudeDelta: 0.15, longitudeDelta: 0.22)
                    map.setRegion(MKCoordinateRegion(center: focus, span: span), animated: true)
                }

                let currentPin = map.annotations.compactMap { $0 as? WarningPinAnnotation }.first
                let pinNeedsUpdate = currentPin == nil || currentPin?.warning?.id != focusWarning?.id
                if pinNeedsUpdate {
                    let oldPins = map.annotations.compactMap { $0 as? WarningPinAnnotation }
                    map.removeAnnotations(oldPins)
                    let pin = WarningPinAnnotation(
                        coordinate: focus,
                        title: focusWarning?.title ?? "Nautische Warnung",
                        subtitle: focusWarning?.areaName,
                        warning: focusWarning
                    )
                    map.addAnnotation(pin)
                }
            } else {
                lastFocusCoordinate = nil
                let oldPins = map.annotations.compactMap { $0 as? WarningPinAnnotation }
                if !oldPins.isEmpty {
                    map.removeAnnotations(oldPins)
                }
            }

            // Den vom Törn bestimmten Kartenzustand bei jeder Aktualisierung anwenden,
            // damit Änderungen während der Sitzung sofort sichtbar werden.
            map.showsUserLocation = voyageActive
            let hasReliableUserLocation = map.userLocation.location.map {
                $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 100
            } ?? false
            let targetMode: MKUserTrackingMode = voyageActive && hasReliableUserLocation ? .followWithHeading : .none
            if map.userTrackingMode != targetMode {
                map.setUserTrackingMode(targetMode, animated: true)
            }

            // Der Fahrtverlauf wächst während des aktiven Törns. Seine Linie bei jeder
            // Aktualisierung neu zeichnen. Die aufwendigere Neuzeichnung der geplanten
            // Route nur auslassen, wenn ihre Eingaben unverändert sind.
            let wpKey = routePlan?.waypoints
                .map { "\($0.name):\($0.latitude ?? 0):\($0.longitude ?? 0)" }
                .joined(separator: "|") ?? ""
            let geomCount = routePlan?.legs.reduce(0) { $0 + ($1.geometry?.count ?? 0) } ?? 0
            let resultKey = waypointResults?
                .map { "\($0.waypoint.name):\($0.status.rawValue)" }
                .joined(separator: "|") ?? ""
            let breadcrumbKey = "bc:\(breadcrumbCoordinates.count)"
            let altKey = "\(selectedAlternativeID ?? "none"):\(alternativeRoutes.map(\.id).joined(separator: ","))"
            let key = "\(start?.id ?? "none")|\(destination?.id ?? "none")|\(wpKey)|g:\(geomCount)|\(altKey)|\(resultKey)|voyage:\(voyageActive)|\(breadcrumbKey)|mask:\(SeaMask.shared.isReady)"
            guard key != lastRouteKey else { return }
            lastRouteKey = key

            // Bisherige Linien und Markierungen entfernen; Kachel- und Gebietsebenen behalten.
            let tileOverlays = map.overlays.compactMap { $0 as? MKTileOverlay }
            let polylines    = map.overlays.compactMap { $0 as? MKPolyline }
            map.removeOverlays(polylines)
            let preservedWarningPins = focusWarning != nil
                ? map.annotations.compactMap { $0 as? WarningPinAnnotation }
                : []
            map.removeAnnotations(map.annotations)
            if !preservedWarningPins.isEmpty {
                map.addAnnotations(preservedWarningPins)
            }

            // Kachelebenen nur erneut ergänzen, wenn MapKit sie entfernt hat.
            if tileOverlays.count < 2 {
                map.removeOverlays(tileOverlays)
                CompactMapView.installBaseAndSeamarkOverlays(on: map)
            }
            // Schutzgebietspolygone erhalten. Sie liegen über der Grundkarte
            // und unter den übrigen Ebenen.
            let hasZones = map.overlays.contains { $0 is MKPolygon }
            if !hasZones {
                CompactMapView.installProtectedZoneOverlays(on: map)
            }

            guard let start, let destination else {
                activeTrackForHitTest = []
                inactiveAlternativesForHitTest = []
                return
            }

            // 1. Routenlinie aus der vollständigen Pricken-Wegpunktliste aufbauen.
            let routeCoords = Self.routeCoordinates(
                for: routePlan,
                start: start,
                destination: destination
            )
            guard !routeCoords.isEmpty else { return }
            activeTrackForHitTest = routeCoords

            // 1b. Inaktive Alternativrouten (wie bei Google Maps) zuerst darunter zeichnen
            //     und mit schwebendem Tipp-Label versehen.
            var allBoundsCoords = routeCoords
            var hitTestAlternatives: [(id: String, coords: [CLLocationCoordinate2D])] = []
            var alternativePins: [RouteAlternativeAnnotation] = []
            if !voyageActive, alternativeRoutes.count > 1 {
                let activeDist = alternativeRoutes.first(where: { $0.id == selectedAlternativeID })?.distanceNm
                    ?? (routePlan?.legs.reduce(0.0) { $0 + $1.distanceNm } ?? 0)
                for option in alternativeRoutes where option.id != selectedAlternativeID {
                    let altCoords = option.plan.trackCoordinates
                    guard altCoords.count >= 2 else { continue }
                    var mutableAlt = altCoords
                    let altLine = MKPolyline(coordinates: &mutableAlt, count: mutableAlt.count)
                    altLine.title = "alternative:\(option.id)"
                    map.addOverlay(altLine, level: .aboveLabels)
                    hitTestAlternatives.append((option.id, altCoords))
                    allBoundsCoords.append(contentsOf: altCoords)

                    let delta = option.distanceNm - activeDist
                    let deltaText = String(format: "%+.1f sm", delta).replacingOccurrences(of: ".", with: ",")
                    alternativePins.append(RouteAlternativeAnnotation(
                        coordinate: option.labelCoordinate.clCoordinate,
                        alternativeID: option.id,
                        labelText: "\(option.title) · \(deltaText)"
                    ))
                }
            }
            inactiveAlternativesForHitTest = hitTestAlternatives

            // 2. Aktive Routenlinie nach Wegpunktstatus aufbauen (liegt klar über Alternativen).
            let segments = Self.colouredSegments(
                routeCoords: routeCoords,
                routePlan: routePlan,
                waypointResults: waypointResults
            )
            for segment in segments {
                var coords = segment.coords
                let line = MKPolyline(coordinates: &coords, count: coords.count)
                line.title = segment.status.rawValue
                map.addOverlay(line, level: .aboveLabels)
            }

            // 3. Tatsächlich aufgezeichneten Fahrtverlauf zeichnen.
            if breadcrumbCoordinates.count > 1 {
                var crumbs = breadcrumbCoordinates
                let trail = MKPolyline(coordinates: &crumbs, count: crumbs.count)
                trail.title = "breadcrumb"
                map.addOverlay(trail, level: .aboveLabels)
            }

            // 4. Häfen, Wattenhochs und schwebende Alternativ-Labels markieren.
            map.addAnnotations(Self.harbourPins(
                start: start,
                destination: destination,
                routePlan: routePlan,
                waypointResults: waypointResults
            ))
            if !alternativePins.isEmpty {
                map.addAnnotations(alternativePins)
            }

            // 5. Sichtbaren Bereich anpassen, wenn sich die gewählte Route (Start/Stopps/Ziel)
            //    ändert; beim reinen Umschalten zwischen sichtbaren Alternativen nicht wegzoomen.
            let endpointKey = "\(start.id)|\(destination.id)|\(alternativeRoutes.map(\.id).joined(separator: ","))"
            if (!voyageActive || !hasReliableUserLocation) && endpointKey != lastEndpointKey {
                lastEndpointKey = endpointKey
                let polyline = MKPolyline(coordinates: allBoundsCoords, count: allBoundsCoords.count)
                let padding = voyageActive
                    ? UIEdgeInsets(top: 96, left: 34, bottom: 250, right: 34)
                    : UIEdgeInsets(top: 40, left: 28, bottom: 40, right: 28)
                map.setVisibleMapRect(
                    polyline.boundingMapRect.insetBy(dx: -2000, dy: -2000),
                    edgePadding: padding,
                    animated: true
                )
            }
        }

        // MARK: - Routenkoordinaten

        /// Erstellt die dargestellte Linie aus den gewählten Häfen.
        /// `NauticalRouteService` verbindet sie mit A* im SeaMask-Raster,
        /// Vereinfachung nach Douglas-Peucker, Glättung nach Chaikin und Prüfung auf
        /// Landkontakt. Die daraus entstandenen Koordinaten werden unverändert gezeichnet.
        ///
        /// Es folgt keine weitere Vereinfachung oder Glättung. Die frühere Kette
        /// (`NauticalRouter.route` → `simplify(epsilon: 100)` → `smooth(2×)`)
        /// kürzte bereits geprüfte Kurven erneut ab und konnte Land oder Schutzgebiete kreuzen.
        private static func routeCoordinates(
            for routePlan: RoutePlan?,
            start: HarbourOption,
            destination: HarbourOption
        ) -> [CLLocationCoordinate2D] {
            if let routePlan {
                let track = routePlan.trackCoordinates
                if track.count >= 2, routePlan.legs.contains(where: { ($0.geometry?.count ?? 0) >= 2 }) {
                    return track
                }
            }
            var stops: [CLLocationCoordinate2D] = [
                CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude)
            ]
            if let routePlan {
                let intermediates = routePlan.waypoints.dropFirst().dropLast().filter {
                    $0.category != "Fahrwasser" && $0.category != "Wattenhoch"
                }
                for wp in intermediates {
                    guard let lat = wp.latitude, let lon = wp.longitude else { continue }
                    stops.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
                }
            }
            stops.append(CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude))

            return NauticalRouteService.shared.calculateMultiStopRoute(stops: stops).coordinates
        }

        // MARK: - Farbige Abschnitte

        private struct Segment {
            var coords: [CLLocationCoordinate2D]
            var status: WaypointStatus
        }

        private static func colouredSegments(
            routeCoords: [CLLocationCoordinate2D],
            routePlan: RoutePlan?,
            waypointResults: [WaypointCalculationResult]?
        ) -> [Segment] {
            let resultsByWPID = Dictionary(
                uniqueKeysWithValues: (waypointResults ?? []).map { ($0.waypoint.id, $0) }
            )
            // Direkt aus den Pricken-Geometrien der RouteLegs einfärben (exakte 1:1-Zuordnung).
            if let routePlan, routePlan.legs.contains(where: { ($0.geometry?.count ?? 0) >= 2 }) {
                let legSegments: [Segment] = routePlan.legs.compactMap { leg in
                    guard let geometry = leg.geometry, geometry.count >= 2 else { return nil }
                    let status = resultsByWPID[leg.toWaypointID]?.status ?? .go
                    return Segment(coords: geometry.map(\.clCoordinate), status: status)
                }
                if !legSegments.isEmpty {
                    return legSegments
                }
            }

            guard let waypointResults, !waypointResults.isEmpty else {
                return [Segment(coords: routeCoords, status: .go)]
            }
            let wpCoordsWithStatus: [(CLLocationCoordinate2D, WaypointStatus)] =
                waypointResults.compactMap { wp in
                    guard let lat = wp.waypoint.latitude, let lon = wp.waypoint.longitude
                    else { return nil }
                    return (CLLocationCoordinate2D(latitude: lat, longitude: lon), wp.status)
                }
            guard wpCoordsWithStatus.count >= 2 else {
                return [Segment(coords: routeCoords, status: .go)]
            }
            let breakpoints: [(index: Int, status: WaypointStatus)] = wpCoordsWithStatus.map { coord, status in
                let idx = routeCoords.indices.min { lhs, rhs in
                    distSq(routeCoords[lhs], coord) < distSq(routeCoords[rhs], coord)
                } ?? 0
                return (idx, status)
            }

            var segments: [Segment] = []
            for i in 1 ..< breakpoints.count {
                let lo = min(breakpoints[i - 1].index, breakpoints[i].index)
                let hi = max(breakpoints[i - 1].index, breakpoints[i].index)
                guard lo != hi, hi < routeCoords.count else { continue }
                let slice = Array(routeCoords[lo ... hi])
                segments.append(Segment(coords: slice, status: breakpoints[i].status))
            }
            return segments.isEmpty
                ? [Segment(coords: routeCoords, status: .go)]
                : segments
        }

        // MARK: - Kartenmarkierungen

        private static func harbourPins(
            start: HarbourOption,
            destination: HarbourOption,
            routePlan: RoutePlan?,
            waypointResults: [WaypointCalculationResult]?
        ) -> [RoutePinAnnotation] {
            var pins: [RoutePinAnnotation] = []
            let resultsByWPID = Dictionary(
                uniqueKeysWithValues: (waypointResults ?? []).map { ($0.waypoint.id, $0) }
            )

            // 1. Startmarkierung
            let startSub: String? = {
                if let plan = routePlan {
                    return "Abfahrt: \(AppDateFormatters.hourMinute.string(from: plan.plannedStartTime)) Uhr"
                }
                return nil
            }()
            pins.append(RoutePinAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: start.latitude, longitude: start.longitude),
                title: "Start: \(start.name)",
                subtitle: startSub,
                kind: .start,
                status: .go
            ))

            // 2. Zielmarkierung
            let destResult = routePlan?.waypoints.last.flatMap { resultsByWPID[$0.id] }
            let destSub: String? = {
                var parts: [String] = []
                if let eta = destResult?.arrivalTime {
                    parts.append("Ankunft: \(AppDateFormatters.hourMinute.string(from: eta)) Uhr")
                }
                if let wuk = destResult?.clearanceUnderKeelWuKMeters {
                    parts.append(String(format: "WuK: %+.2f m", wuk))
                }
                return parts.isEmpty ? nil : parts.joined(separator: " · ")
            }()
            pins.append(RoutePinAnnotation(
                coordinate: CLLocationCoordinate2D(latitude: destination.latitude, longitude: destination.longitude),
                title: "Ziel: \(destination.name)",
                subtitle: destSub,
                kind: .destination,
                status: destResult?.status ?? .go
            ))

            guard let routePlan, routePlan.waypoints.count > 2 else { return pins }

            // 3. Nur gewählte Zwischenstopps (Hafen) und benannte Wattenhochs anzeigen.
            let intermediates = routePlan.waypoints.dropFirst().dropLast()
            for wp in intermediates {
                guard let lat = wp.latitude, let lon = wp.longitude else { continue }
                let isSelectedStop = wp.category == "Hafen"
                let isBottleneck = wp.category == "Wattenhoch"
                    || (wp.category != "Hafen" && wp.category != "Fahrwasser" && (wp.chartDepthMeters?.value ?? 10) < 2.5)
                guard isSelectedStop || isBottleneck else { continue }

                let result = resultsByWPID[wp.id]
                let wuk = result?.clearanceUnderKeelWuKMeters
                let depth = result?.availableWaterDepthWTMeters
                let eta = result?.arrivalTime

                var parts: [String] = []
                if let wuk {
                    parts.append(String(format: "WuK: %+.2f m", wuk))
                }
                if let depth {
                    parts.append(String(format: "Tiefe: %.2f m", depth))
                }
                if let eta {
                    parts.append(AppDateFormatters.hourMinute.string(from: eta) + " Uhr")
                }

                let wukBadge: String? = wuk.map { String(format: "%+.1fm", $0) }
                let readableTitle = SurveyedDepthCatalog.displayName(for: wp.name)

                pins.append(RoutePinAnnotation(
                    coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
                    title: readableTitle,
                    subtitle: parts.isEmpty ? nil : parts.joined(separator: " · "),
                    kind: isBottleneck ? .bottleneck : .stop,
                    status: result?.status ?? .incomplete,
                    wukText: isBottleneck ? wukBadge : nil
                ))
            }
            return pins
        }

        // MARK: - Hilfsfunktionen zum Zeichnen

        private static func screenDistance(
            from point: CGPoint,
            to coords: [CLLocationCoordinate2D],
            on map: MKMapView
        ) -> CGFloat {
            guard coords.count >= 2 else { return .greatestFiniteMagnitude }
            var best = CGFloat.greatestFiniteMagnitude
            var prev = map.convert(coords[0], toPointTo: map)
            for coord in coords.dropFirst() {
                let cur = map.convert(coord, toPointTo: map)
                let d = pointToSegmentDistance(point, prev, cur)
                if d < best { best = d }
                prev = cur
            }
            return best
        }

        private static func pointToSegmentDistance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
            let dx = b.x - a.x
            let dy = b.y - a.y
            let lenSq = dx * dx + dy * dy
            guard lenSq > 0 else { return hypot(p.x - a.x, p.y - a.y) }
            let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
            return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
        }

        private static func alternativePillImage(text: String) -> UIImage {
            let font = UIFont.systemFont(ofSize: 11, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: UIColor(red: 0.12, green: 0.25, blue: 0.48, alpha: 1)
            ]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let pillW = max(textSize.width + 18, 72)
            let pillH: CGFloat = 24
            let arrowH: CGFloat = 6
            let pad: CGFloat = 3
            let size = CGSize(width: pillW + pad * 2, height: pillH + arrowH + pad * 2)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                let cg = ctx.cgContext
                cg.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 3, color: UIColor.black.withAlphaComponent(0.22).cgColor)
                let rect = CGRect(x: pad, y: pad, width: pillW, height: pillH)
                let path = UIBezierPath(roundedRect: rect, cornerRadius: pillH / 2)
                UIColor.white.withAlphaComponent(0.96).setFill()
                path.fill()
                UIColor(red: 0.25, green: 0.45, blue: 0.78, alpha: 0.9).setStroke()
                path.lineWidth = 1.4
                path.stroke()

                let arrow = UIBezierPath()
                arrow.move(to: CGPoint(x: size.width / 2 - 4, y: pad + pillH - 0.5))
                arrow.addLine(to: CGPoint(x: size.width / 2, y: pad + pillH + arrowH))
                arrow.addLine(to: CGPoint(x: size.width / 2 + 4, y: pad + pillH - 0.5))
                arrow.close()
                UIColor.white.withAlphaComponent(0.96).setFill()
                arrow.fill()

                cg.setShadow(offset: .zero, blur: 0, color: nil)
                let textRect = CGRect(
                    x: pad + (pillW - textSize.width) / 2,
                    y: pad + (pillH - textSize.height) / 2,
                    width: textSize.width,
                    height: textSize.height
                )
                (text as NSString).draw(in: textRect, withAttributes: attrs)
            }
        }

        private static func distSq(
            _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D
        ) -> Double {
            let dLat = a.latitude - b.latitude
            let dLon = (a.longitude - b.longitude) * cos(a.latitude * .pi / 180)
            return dLat * dLat + dLon * dLon
        }

        private static func routeUIColor(for status: WaypointStatus) -> UIColor {
            switch status {
            case .go:         return UIColor.systemGreen
            case .warning:    return UIColor.systemOrange
            case .noGo:       return UIColor.systemRed
            case .incomplete: return UIColor.systemGray
            case .invalid:    return UIColor.systemRed
            }
        }

        private static func markerImage(
            for kind: RoutePinAnnotation.Kind,
            status: WaypointStatus,
            wukText: String? = nil
        ) -> UIImage {
            let baseColor: UIColor
            switch kind {
            case .start:       baseColor = .systemGreen
            case .destination: baseColor = .systemBlue
            case .stop:        baseColor = routeUIColor(for: status)
            case .bottleneck:  baseColor = routeUIColor(for: status)
            }

            if kind == .bottleneck, let wukText {
                let font = UIFont.systemFont(ofSize: 10, weight: .heavy)
                let textAttr: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: UIColor.white
                ]
                let textSize = (wukText as NSString).size(withAttributes: textAttr)
                let badgeWidth = max(textSize.width + 12, 38)
                let badgeHeight: CGFloat = 20
                let totalHeight: CGFloat = badgeHeight + 6
                let size = CGSize(width: badgeWidth, height: totalHeight)
                let renderer = UIGraphicsImageRenderer(size: size)
                return renderer.image { _ in
                    baseColor.setFill()
                    let rect = CGRect(x: 0, y: 0, width: badgeWidth, height: badgeHeight)
                    let path = UIBezierPath(roundedRect: rect, cornerRadius: badgeHeight / 2)
                    path.fill()
                    let arrow = UIBezierPath()
                    arrow.move(to: CGPoint(x: badgeWidth / 2 - 4, y: badgeHeight - 1))
                    arrow.addLine(to: CGPoint(x: badgeWidth / 2, y: totalHeight))
                    arrow.addLine(to: CGPoint(x: badgeWidth / 2 + 4, y: badgeHeight - 1))
                    arrow.close()
                    arrow.fill()
                    let textRect = CGRect(
                        x: (badgeWidth - textSize.width) / 2,
                        y: (badgeHeight - textSize.height) / 2,
                        width: textSize.width,
                        height: textSize.height
                    )
                    (wukText as NSString).draw(in: textRect, withAttributes: textAttr)
                }
            }

            let size = kind == .stop
                ? CGSize(width: 20, height: 24)
                : CGSize(width: 28, height: 34)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                baseColor.setFill()
                if kind == .stop {
                    ctx.cgContext.fillEllipse(in: CGRect(x: 3, y: 1, width: 14, height: 14))
                    ctx.cgContext.move(to: CGPoint(x: 10, y: 23))
                    ctx.cgContext.addLine(to: CGPoint(x: 5, y: 13))
                    ctx.cgContext.addLine(to: CGPoint(x: 15, y: 13))
                    ctx.cgContext.closePath()
                    ctx.cgContext.fillPath()
                    UIColor.white.setFill()
                    ctx.cgContext.fillEllipse(in: CGRect(x: 7, y: 5, width: 6, height: 6))
                } else {
                    ctx.cgContext.fillEllipse(in: CGRect(x: 5, y: 2, width: 18, height: 18))
                    ctx.cgContext.move(to: CGPoint(x: 14, y: 32))
                    ctx.cgContext.addLine(to: CGPoint(x: 8, y: 17))
                    ctx.cgContext.addLine(to: CGPoint(x: 20, y: 17))
                    ctx.cgContext.closePath()
                    ctx.cgContext.fillPath()
                    UIColor.white.setFill()
                    ctx.cgContext.fillEllipse(in: CGRect(x: 11, y: 8, width: 6, height: 6))
                }
            }
        }
    }
}

// MARK: - Routenmarkierung

final class RoutePinAnnotation: NSObject, MKAnnotation {
    enum Kind: String { case start, destination, stop, bottleneck }

    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?
    let kind: Kind
    let status: WaypointStatus
    let wukText: String?

    init(
        coordinate: CLLocationCoordinate2D,
        title: String?,
        subtitle: String? = nil,
        kind: Kind,
        status: WaypointStatus,
        wukText: String? = nil
    ) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.kind = kind
        self.status = status
        self.wukText = wukText
    }
}

// MARK: - Antippbares Alternativrouten-Label (Google-Maps-Stil)

final class RouteAlternativeAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let alternativeID: String
    let labelText: String

    init(coordinate: CLLocationCoordinate2D, alternativeID: String, labelText: String) {
        self.coordinate = coordinate
        self.alternativeID = alternativeID
        self.labelText = labelText
    }
}

// MARK: - Warnungsmarkierung

final class WarningPinAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let title: String?
    let subtitle: String?
    let warning: MaritimeWarning?

    init(
        coordinate: CLLocationCoordinate2D,
        title: String? = "Nautische Warnung",
        subtitle: String? = nil,
        warning: MaritimeWarning? = nil
    ) {
        self.coordinate = coordinate
        self.title = title
        self.subtitle = subtitle
        self.warning = warning
    }
}

/// Kennzeichnet TideNode gegenüber den Kachelservern und beachtet deren Vorgaben zum Zwischenspeichern.
private final class IdentifiedMapTileOverlay: MKTileOverlay {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(
            memoryCapacity: 32 * 1024 * 1024,
            diskCapacity: 256 * 1024 * 1024,
            diskPath: "TideNodeMapTiles"
        )
        configuration.requestCachePolicy = .useProtocolCachePolicy
        configuration.httpAdditionalHeaders = [
            "User-Agent": "TideNode/1.1 (+https://everybodydaniel.github.io/Toernberechnung-iOS/; contact: tidenode@gmx.de)"
        ]
        return URLSession(configuration: configuration)
    }()

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let request = URLRequest(url: url(forTilePath: path), cachePolicy: .useProtocolCachePolicy)
        Self.session.dataTask(with: request) { data, response, error in
            if let response = response as? HTTPURLResponse, !(200...299).contains(response.statusCode) {
                result(nil, NSError(domain: "TideNodeMapTiles", code: response.statusCode))
            } else {
                result(data, error)
            }
        }.resume()
    }
}

/// Kompakte, antippbare Quelleninformation. Lizenzangaben bleiben auf der Karte sichtbar.
struct MapAttributionView: View {
    @State private var showingSources = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                Text("© OpenStreetMap contributors")
                Text("© OpenSeaMap")
            }
            .font(.system(size: 8, weight: .medium))
            .foregroundStyle(.black.opacity(0.8))
            .lineLimit(1)

            Button {
                showingSources = true
            } label: {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Color.appPrimary, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Kartenquellen und Lizenzen anzeigen")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.82), in: Capsule())
        .sheet(isPresented: $showingSources) {
            NavigationStack {
                List {
                    Section("Kartenquellen") {
                        Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                        Link("© OpenSeaMap", destination: URL(string: "https://www.openseamap.org/index.php?id=faq")!)
                    }
                }
                .navigationTitle("Kartenquellen")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Schließen") { showingSources = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}

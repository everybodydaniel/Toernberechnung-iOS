import Foundation
import CoreLocation

/// Knoten des ostfriesischen Fahrwassernetzes (Hafen oder offizieller Tonnen-Abzweig).
struct FairwayNode: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let latitude: Double
    let longitude: Double
    let harbourID: String?

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// Benannter Tiefen- bzw. Wattenhoch-Prüfpunkt auf einer Fahrwasser-Kante.
struct FairwayCheckpoint: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let coordinateIndex: Int
    let chartDepthMeters: Double
    let isBottleneck: Bool
    let tideStationID: String
    let hwOffsetMinutes: Int
}

/// Fahrwasser-Kante entlang der realen OSM-Pricken und Lateraltonnen (IALA-A).
struct FairwayEdge: Codable, Equatable, Sendable {
    let id: String
    let name: String
    let fromNodeID: String
    let toNodeID: String
    let distanceNm: Double
    let maxCurrentKnots: Double
    let floodDirectionDegrees: Double
    let coordinates: [RouteCoordinate]
    let checkpoints: [FairwayCheckpoint]
}

struct FairwayDataset: Codable, Equatable, Sendable {
    let version: Int
    let source: String
    let nodes: [FairwayNode]
    let edges: [FairwayEdge]
}

/// Aufgelöster Prüfpunkt exakt auf der Pricken-Polylinie einer berechneten Route.
struct ResolvedFairwayCheckpoint: Equatable, Sendable {
    let id: String
    let name: String
    let coordinate: RouteCoordinate
    let distanceFromStartNm: Double
    let chartDepthMeters: Double
    let isBottleneck: Bool
    let tideStationID: String
    let hwOffsetMinutes: Int
}

/// Zusammenhängender Streckenabschnitt zwischen zwei Checkpoints bzw. Häfen
/// mit der exakten Pricken-Polylinie und dem revierrealistischen Stromprofil.
struct FairwaySegment: Equatable, Sendable {
    let coordinates: [RouteCoordinate]
    let distanceNm: Double
    let courseDegrees: Double
    let maxCurrentKnots: Double
    let floodDirectionDegrees: Double
    let endCheckpoint: ResolvedFairwayCheckpoint?
}

/// Vollständiges Ergebnis einer Dijkstra-Suche im ostfriesischen Fahrwassernetz.
struct FairwayRoute: Equatable, Sendable {
    let fromNodeID: String
    let toNodeID: String
    let edgeIDs: [String]
    let coordinates: [RouteCoordinate]
    let totalDistanceNm: Double
    let checkpoints: [ResolvedFairwayCheckpoint]
    let segments: [FairwaySegment]

    var clCoordinates: [CLLocationCoordinate2D] {
        coordinates.map(\.clCoordinate)
    }
}

/// Zentrale, offline gebündelte Fahrwasser-Datenbasis für Ostfriesland.
/// Karte (`MapView`), Tiden-/Distanzberechnung (`RouteExpander` / `RouteCalculationService`)
/// und aktive GPS-Navigation (`NavigationTracker`) beziehen dieselbe Pricken-Geometrie.
final class NauticalFairwayGraph: @unchecked Sendable {

    static let shared = NauticalFairwayGraph()
    static let borkumInshoreEdgeID = "borkumer_wfw"
    static let borkumOuterEdgeID = "borkum_north_osterems"

    let dataset: FairwayDataset
    let nodesByID: [String: FairwayNode]
    let harbourNodeIDs: Set<String>
    private let adjacency: [String: [(neighbor: String, edge: FairwayEdge, reversed: Bool)]]

    private final class BundleToken {}

    init(dataset: FairwayDataset? = nil) {
        let loaded = dataset ?? Self.loadBundledDataset()
        self.dataset = loaded

        var nodeMap: [String: FairwayNode] = [:]
        var harbours: Set<String> = []
        for node in loaded.nodes {
            nodeMap[node.id] = node
            if node.harbourID != nil {
                harbours.insert(node.id)
            }
        }
        self.nodesByID = nodeMap
        self.harbourNodeIDs = harbours

        var adj: [String: [(neighbor: String, edge: FairwayEdge, reversed: Bool)]] = [:]
        for edge in loaded.edges {
            adj[edge.fromNodeID, default: []].append((edge.toNodeID, edge, false))
            adj[edge.toNodeID, default: []].append((edge.fromNodeID, edge, true))
        }
        self.adjacency = adj
    }

    var isLoaded: Bool {
        !dataset.nodes.isEmpty && !dataset.edges.isEmpty
    }

    // MARK: - Öffentliche Routing-API

    /// Kürzeste Pricken-/Tonnen-Route zwischen zwei Knoten- oder Hafen-Kennungen.
    func route(
        fromHarbourID startID: String,
        toHarbourID endID: String,
        excludingEdgeIDs: Set<String> = []
    ) -> FairwayRoute? {
        guard nodesByID[startID] != nil, nodesByID[endID] != nil else { return nil }
        if startID == endID, let node = nodesByID[startID] {
            let coord = RouteCoordinate(latitude: node.latitude, longitude: node.longitude)
            return FairwayRoute(
                fromNodeID: startID,
                toNodeID: endID,
                edgeIDs: [],
                coordinates: [coord],
                totalDistanceNm: 0,
                checkpoints: [],
                segments: []
            )
        }
        guard let edgePath = shortestEdgePath(from: startID, to: endID, excludingEdgeIDs: excludingEdgeIDs) else { return nil }
        return buildRoute(from: startID, to: endID, edgePath: edgePath)
    }

    /// Kürzeste Pricken-/Tonnen-Route zwischen zwei Koordinaten innerhalb Ostfrieslands.
    /// Gibt `nil` zurück, wenn Start oder Ziel mehr als `maxSnapMeters` vom Fahrwassernetz entfernt liegen.
    func route(
        from start: CLLocationCoordinate2D,
        to end: CLLocationCoordinate2D,
        maxSnapMeters: Double = 3_500,
        excludingEdgeIDs: Set<String> = []
    ) -> FairwayRoute? {
        guard let startNode = nearestNode(to: start, maxMeters: maxSnapMeters),
              let endNode = nearestNode(to: end, maxMeters: maxSnapMeters) else {
            return nil
        }
        return route(fromHarbourID: startNode.id, toHarbourID: endNode.id, excludingEdgeIDs: excludingEdgeIDs)
    }

    func nearestNode(to coordinate: CLLocationCoordinate2D, maxMeters: Double = 3_500) -> FairwayNode? {
        var bestNode: FairwayNode?
        var bestDist = Double.infinity
        for node in dataset.nodes {
            let dist = Self.distanceMeters(coordinate, node.coordinate)
            if dist < bestDist {
                bestDist = dist
                bestNode = node
            }
        }
        return bestDist <= maxMeters ? bestNode : nil
    }

    // MARK: - Dijkstra

    private func shortestEdgePath(
        from startID: String,
        to endID: String,
        excludingEdgeIDs: Set<String> = []
    ) -> [(edge: FairwayEdge, reversed: Bool)]? {
        var dist: [String: Double] = [startID: 0]
        var prev: [String: (from: String, edge: FairwayEdge, reversed: Bool)] = [:]
        var visited: Set<String> = []
        var queue: [(id: String, cost: Double)] = [(startID, 0)]

        while !queue.isEmpty {
            queue.sort { $0.cost < $1.cost }
            let (current, _) = queue.removeFirst()
            if visited.contains(current) { continue }
            visited.insert(current)
            if current == endID { break }

            for step in adjacency[current] ?? [] {
                if excludingEdgeIDs.contains(step.edge.id) { continue }
                let next = step.neighbor
                if visited.contains(next) { continue }
                // Keine Stichkanäle in nicht gewählte Zwischenhäfen einbeziehen.
                if harbourNodeIDs.contains(next) && next != endID && next != startID {
                    continue
                }
                let alt = (dist[current] ?? .infinity) + step.edge.distanceNm
                if alt < (dist[next] ?? .infinity) {
                    dist[next] = alt
                    prev[next] = (current, step.edge, step.reversed)
                    queue.append((next, alt))
                }
            }
        }

        guard dist[endID] != nil else { return nil }
        var steps: [(edge: FairwayEdge, reversed: Bool)] = []
        var cursor = endID
        while cursor != startID {
            guard let link = prev[cursor] else { return nil }
            steps.append((link.edge, link.reversed))
            cursor = link.from
        }
        return steps.reversed()
    }

    // MARK: - Polylinie & Segmentaufbau

    private func buildRoute(
        from startID: String,
        to endID: String,
        edgePath: [(edge: FairwayEdge, reversed: Bool)]
    ) -> FairwayRoute {
        var fullCoords: [RouteCoordinate] = []
        var coordEdgeMeta: [(maxCurrent: Double, floodDeg: Double)] = []
        var resolvedCheckpoints: [(coordIndex: Int, checkpoint: FairwayCheckpoint)] = []

        for step in edgePath {
            let orderedCoords = step.reversed ? Array(step.edge.coordinates.reversed()) : step.edge.coordinates
            guard !orderedCoords.isEmpty else { continue }
            let baseIndex = fullCoords.isEmpty ? 0 : fullCoords.count - 1
            let startSlice = fullCoords.isEmpty ? 0 : 1
            for idx in startSlice ..< orderedCoords.count {
                fullCoords.append(orderedCoords[idx])
                coordEdgeMeta.append((step.edge.maxCurrentKnots, step.edge.floodDirectionDegrees))
            }
            let count = orderedCoords.count
            let orderedCPs: [(localIdx: Int, cp: FairwayCheckpoint)] = step.edge.checkpoints.map { cp in
                let localIdx = step.reversed ? max(0, count - 1 - cp.coordinateIndex) : min(count - 1, cp.coordinateIndex)
                return (localIdx, cp)
            }.sorted { $0.localIdx < $1.localIdx }

            for item in orderedCPs {
                let globalIdx = min(fullCoords.count - 1, baseIndex + item.localIdx)
                resolvedCheckpoints.append((globalIdx, item.cp))
            }
        }

        let cumulativeNm = Self.cumulativeDistancesNm(for: fullCoords)
        let totalNm = cumulativeNm.last ?? 0

        let checkpoints: [ResolvedFairwayCheckpoint] = resolvedCheckpoints.map { entry in
            let coord = fullCoords[entry.coordIndex]
            return ResolvedFairwayCheckpoint(
                id: entry.checkpoint.id,
                name: entry.checkpoint.name,
                coordinate: coord,
                distanceFromStartNm: cumulativeNm[entry.coordIndex],
                chartDepthMeters: entry.checkpoint.chartDepthMeters,
                isBottleneck: entry.checkpoint.isBottleneck,
                tideStationID: entry.checkpoint.tideStationID,
                hwOffsetMinutes: entry.checkpoint.hwOffsetMinutes
            )
        }

        var segments: [FairwaySegment] = []
        var segStartIdx = 0
        for (idx, entry) in resolvedCheckpoints.enumerated() {
            let segEndIdx = max(segStartIdx, entry.coordIndex)
            let segment = makeSegment(
                coords: fullCoords,
                edgeMeta: coordEdgeMeta,
                cumulativeNm: cumulativeNm,
                startIdx: segStartIdx,
                endIdx: segEndIdx,
                endCheckpoint: checkpoints[idx]
            )
            segments.append(segment)
            segStartIdx = segEndIdx
        }
        let finalEndIdx = max(0, fullCoords.count - 1)
        if !fullCoords.isEmpty {
            segments.append(
                makeSegment(
                    coords: fullCoords,
                    edgeMeta: coordEdgeMeta,
                    cumulativeNm: cumulativeNm,
                    startIdx: segStartIdx,
                    endIdx: finalEndIdx,
                    endCheckpoint: nil
                )
            )
        }

        return FairwayRoute(
            fromNodeID: startID,
            toNodeID: endID,
            edgeIDs: edgePath.map(\.edge.id),
            coordinates: fullCoords,
            totalDistanceNm: totalNm,
            checkpoints: checkpoints,
            segments: segments
        )
    }

    private func makeSegment(
        coords: [RouteCoordinate],
        edgeMeta: [(maxCurrent: Double, floodDeg: Double)],
        cumulativeNm: [Double],
        startIdx: Int,
        endIdx: Int,
        endCheckpoint: ResolvedFairwayCheckpoint?
    ) -> FairwaySegment {
        let slice = Array(coords[startIdx ... endIdx])
        let distNm = max(0, cumulativeNm[endIdx] - cumulativeNm[startIdx])
        let course = Self.bearingDegrees(from: slice.first ?? coords[startIdx], to: slice.last ?? coords[endIdx])

        var weightedCurrent = 0.0
        var sinSum = 0.0
        var cosSum = 0.0
        var totalWeight = 0.0

        if endIdx > startIdx {
            for i in startIdx ..< endIdx {
                let stepNm = max(0.0001, cumulativeNm[i + 1] - cumulativeNm[i])
                let metaIdx = min(i + 1, edgeMeta.count - 1)
                let meta = edgeMeta[metaIdx]
                weightedCurrent += meta.maxCurrent * stepNm
                let rad = meta.floodDeg * .pi / 180.0
                sinSum += sin(rad) * stepNm
                cosSum += cos(rad) * stepNm
                totalWeight += stepNm
            }
        } else if !edgeMeta.isEmpty {
            let meta = edgeMeta[min(startIdx, edgeMeta.count - 1)]
            weightedCurrent = meta.maxCurrent
            let rad = meta.floodDeg * .pi / 180.0
            sinSum = sin(rad)
            cosSum = cos(rad)
            totalWeight = 1.0
        }

        let avgCurrent = totalWeight > 0 ? weightedCurrent / totalWeight : 0.8
        let avgFlood = totalWeight > 0
            ? (atan2(sinSum, cosSum) * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
            : 90.0

        return FairwaySegment(
            coordinates: slice,
            distanceNm: distNm,
            courseDegrees: course,
            maxCurrentKnots: avgCurrent,
            floodDirectionDegrees: avgFlood,
            endCheckpoint: endCheckpoint
        )
    }

    // MARK: - Hilfsfunktionen

    private static func cumulativeDistancesNm(for coords: [RouteCoordinate]) -> [Double] {
        guard !coords.isEmpty else { return [] }
        var result = [0.0]
        result.reserveCapacity(coords.count)
        for i in 1 ..< coords.count {
            let prev = coords[i - 1].clCoordinate
            let cur = coords[i].clCoordinate
            result.append((result.last ?? 0) + NauticalRouter.haversineNm(prev, cur))
        }
        return result
    }

    static func distanceMeters(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        NauticalRouter.haversineNm(a, b) * 1852.0
    }

    static func bearingDegrees(from a: RouteCoordinate, to b: RouteCoordinate) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    private static func loadBundledDataset() -> FairwayDataset {
        let candidateBundles: [Bundle] = [
            .main,
            Bundle(for: BundleToken.self)
        ] + Bundle.allBundles

        for bundle in candidateBundles {
            if let url = bundle.url(forResource: "east_frisia_fairways", withExtension: "json"),
               let data = try? Data(contentsOf: url),
               let decoded = try? JSONDecoder().decode(FairwayDataset.self, from: data) {
                return decoded
            }
        }
        return FairwayDataset(version: 1, source: "empty", nodes: [], edges: [])
    }
}

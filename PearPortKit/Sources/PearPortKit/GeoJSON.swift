import Foundation

/// Reads and writes routes in the format of PearPort for the desktop.
public enum GeoJSON {
    public enum Problem: LocalizedError {
        case notGeoJSON, noRoute

        public var errorDescription: String? {
            switch self {
            case .notGeoJSON: "This isn't a GeoJSON file."
            case .noRoute: "This file contains no route."
            }
        }
    }

    /// Joins all lines in the file, in their order. The desktop version writes one line
    /// for every part of the route.
    public static func points(from data: Data) throws -> [Coordinate] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            root["type"] is String
        else { throw Problem.notGeoJSON }
        let points = lines(in: root).joined().compactMap(coordinate)
        guard Route(points) != nil else { throw Problem.noRoute }
        return points
    }

    private static func lines(in object: [String: Any]) -> [[Any]] {
        switch object["type"] as? String {
        case "FeatureCollection": children(of: object, "features")
        case "GeometryCollection": children(of: object, "geometries")
        case "Feature": (object["geometry"] as? [String: Any]).map(lines) ?? []
        case "LineString": (object["coordinates"] as? [Any]).map { [$0] } ?? []
        case "MultiLineString": object["coordinates"] as? [[Any]] ?? []
        default: []
        }
    }

    private static func children(of object: [String: Any], _ key: String) -> [[Any]] {
        (object[key] as? [[String: Any]] ?? []).flatMap(lines)
    }

    /// GeoJSON puts the longitude first, and sometimes a height at the end.
    private static func coordinate(_ value: Any) -> Coordinate? {
        guard let numbers = value as? [Double], numbers.count > 1 else { return nil }
        let coordinate = Coordinate(latitude: numbers[1], longitude: numbers[0])
        return coordinate.isValid ? coordinate : nil
    }

    // MARK: Whole trips

    /// Writes one line for every leg, so that any app shows the route. The rest is in the
    /// properties, which others ignore.
    public static func data(for parts: [SavedPart]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(File(features: parts.enumerated().flatMap { index, part in
            part.legs.map { leg in
                Feature(geometry: Line(leg.way), properties: Details(leg, of: part, number: index + 1))
            }
        }))
    }

    /// Reads a trip with its speeds, rounds and waits. Returns nil for a file that wasn't
    /// written by `data(for:)`, or was changed so that it doesn't fit any more.
    public static func parts(from data: Data) -> [SavedPart]? {
        guard let file = try? JSONDecoder().decode(File.self, from: data) else { return nil }
        var parts: [SavedPart] = []
        for feature in file.features {
            let details = feature.properties
            guard let leg = details.leg(along: feature.geometry) else { return nil }
            if details.part == parts.count + 1 {
                guard let part = details.emptyPart else { return nil }
                parts.append(part)
            }
            guard details.part == parts.count, !parts.isEmpty else { return nil }
            parts[parts.count - 1].legs.append(leg)
        }
        return parts.isEmpty ? nil : parts
    }

    private struct File: Codable {
        var type = "FeatureCollection"
        let features: [Feature]
    }

    private struct Feature: Codable {
        var type = "Feature"
        let geometry: Line
        let properties: Details
    }

    private struct Line: Codable {
        var type = "LineString"
        let coordinates: [[Double]]

        init(_ way: Way) {
            // A line needs two points.
            let path = way.path.count > 1 ? way.path : way.path + way.path
            coordinates = path.map(numbers)
        }
    }

    /// The turns and limits of a way.
    private struct Signs: Codable {
        let turns: [Int]
        /// The number of the point, and the kilometers per hour from there on.
        let limits: [[Int]]

        init(_ way: Way) {
            turns = way.turns
            limits = way.limits.map { [$0.point, Int(($0.speed * 3.6).rounded())] }
        }

        func way(along line: Line) -> Way? {
            let path = line.coordinates.compactMap(coordinate)
            let points = limits.compactMap(\.first)
            guard path.count == line.coordinates.count, path.count > 1,
                isAscending(turns, in: path.indices), isAscending(points, in: path.indices), points.first == 0,
                limits.allSatisfy({ $0.count == 2 && (5...300).contains($0[1]) })
            else { return nil }
            return Way(
                path: path, turns: turns,
                limits: limits.map { Limit(point: $0[0], speed: Double($0[1]) / 3.6) })
        }

        /// Two turns can be at the same point.
        private func isAscending(_ numbers: [Int], in range: Range<Int>) -> Bool {
            numbers.allSatisfy(range.contains) && zip(numbers, numbers.dropFirst()).allSatisfy(<=)
        }
    }

    private struct WayBack: Codable {
        let line: Line
        let signs: Signs
    }

    private struct Details: Codable {
        let part: Int
        let travel: Travel
        /// In kilometers per hour, if it was typed.
        let speed: Double?
        let keepsLimits: Bool
        let followsRoads: Bool
        /// Nothing means without end.
        let rounds: Int?
        /// In seconds.
        let wait: Double
        /// The points that were tapped, which can be beside the road.
        let start: [Double]
        let end: [Double]
        let isFixed: Bool
        let isFromFile: Bool
        let signs: Signs
        let wayBack: WayBack?

        init(_ leg: SavedPart.Leg, of part: SavedPart, number: Int) {
            self.part = number
            (travel, speed, rounds, wait) = (part.travel, part.customSpeed, part.rounds, part.stay)
            (keepsLimits, followsRoads) = (part.keepsLimits, part.followsRoads)
            (start, end) = (numbers(leg.start), numbers(leg.end))
            (isFixed, isFromFile) = (leg.isFixed, leg.isFromFile)
            signs = Signs(leg.way)
            wayBack = leg.wayBack.map { WayBack(line: Line($0), signs: Signs($0)) }
        }

        /// Nil if someone wrote something impossible into the file.
        var emptyPart: SavedPart? {
            guard speed.map(Travel.customSpeeds.contains) ?? true, rounds.map((1...999).contains) ?? true,
                (0...86_400).contains(wait)
            else { return nil }
            return SavedPart(
                legs: [], travel: travel, customSpeed: speed, keepsLimits: keepsLimits,
                followsRoads: followsRoads, rounds: rounds, stay: wait)
        }

        func leg(along line: Line) -> SavedPart.Leg? {
            guard let way = signs.way(along: line), let start = coordinate(start), let end = coordinate(end)
            else { return nil }
            let back = wayBack.map { $0.signs.way(along: $0.line) }
            if case .some(.none) = back { return nil }
            return SavedPart.Leg(
                start: start, end: end, way: way, wayBack: back ?? nil, isFixed: isFixed, isFromFile: isFromFile)
        }
    }

    private static func numbers(_ point: Coordinate) -> [Double] { [point.longitude, point.latitude] }
}

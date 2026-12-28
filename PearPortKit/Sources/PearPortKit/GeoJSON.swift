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

    /// Writes one line for every part of a trip.
    public static func data(for lines: [[Coordinate]]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(File(features: lines.map { line in
            .init(geometry: .init(coordinates: line.map { [$0.longitude, $0.latitude] }))
        }))
    }

    private struct File: Encodable {
        var type = "FeatureCollection"
        let features: [Feature]
    }

    private struct Feature: Encodable {
        var type = "Feature"
        let geometry: Geometry
        var properties: [String: String] = [:]
    }

    private struct Geometry: Encodable {
        var type = "LineString"
        let coordinates: [[Double]]
    }
}

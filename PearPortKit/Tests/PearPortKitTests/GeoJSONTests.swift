import Foundation
import Testing

@testable import PearPortKit

struct GeoJSONTests {
    /// As written by exportGeoJSON in the desktop version: one line for every part, and
    /// the marker that moved along the route.
    private let desktop = """
        {
          "type": "FeatureCollection",
          "features": [
            {"type": "Feature", "geometry": {"type": "LineString",
              "coordinates": [[2.2945, 48.8584], [2.295, 48.859], [2.296, 48.86]]}, "properties": {}},
            {"type": "Feature", "geometry": {"type": "Point", "coordinates": [2.2945, 48.8584]},
              "properties": {"name": "Start"}},
            {"type": "Feature", "geometry": {"type": "LineString",
              "coordinates": [[2.296, 48.86], [2, 49]]}, "properties": {}}
          ]
        }
        """

    @Test func readsDesktopFiles() throws {
        let points = try GeoJSON.points(from: Data(desktop.utf8))
        #expect(points.count == 5)
        #expect(points.first == Coordinate(latitude: 48.8584, longitude: 2.2945))
        #expect(points.last == Coordinate(latitude: 49, longitude: 2))
        #expect(Route(points)?.points.count == 4)
    }

    @Test(arguments: [
        #"{"type": "LineString", "coordinates": [[1, 2], [3, 4]]}"#,
        #"{"type": "Feature", "properties": null, "geometry": {"type": "LineString", "coordinates": [[1, 2, 80], [3, 4, 81.5]]}}"#,
        #"{"type": "MultiLineString", "coordinates": [[[1, 2]], [[3, 4]]]}"#,
        #"{"type": "GeometryCollection", "geometries": [{"type": "LineString", "coordinates": [[1, 2], [999, 0], [3, 4]]}]}"#,
    ])
    func readsOtherKinds(_ text: String) throws {
        let expected = [Coordinate(latitude: 2, longitude: 1), Coordinate(latitude: 4, longitude: 3)]
        #expect(try GeoJSON.points(from: Data(text.utf8)) == expected)
    }

    @Test(arguments: [
        #"{"type": "FeatureCollection", "features": []}"#,
        #"{"type": "Point", "coordinates": [1, 2]}"#,
        #"{"type": "LineString", "coordinates": [[1, 2]]}"#,
        #"{"type": "LineString", "coordinates": "none"}"#,
        #"{"type": "Feature", "geometry": null}"#,
    ])
    func saysWhenThereIsNoRoute(_ text: String) {
        #expect(throws: GeoJSON.Problem.noRoute) { try GeoJSON.points(from: Data(text.utf8)) }
    }

    @Test(arguments: ["", "hello", "[1, 2]", "{}"])
    func refusesOtherFiles(_ text: String) {
        #expect(throws: GeoJSON.Problem.notGeoJSON) { try GeoJSON.points(from: Data(text.utf8)) }
    }

    @Test func readsWhatItWrites() throws {
        let points = [Coordinate(latitude: 48.8584, longitude: 2.2945), Coordinate(latitude: -33.86, longitude: 151.21)]
        let data = try GeoJSON.data(for: [points])
        #expect(try GeoJSON.points(from: data) == points)
        // The parts of a trip come back as one line.
        let further = [points[1], Coordinate(latitude: 0, longitude: 10)]
        #expect(try GeoJSON.points(from: GeoJSON.data(for: [points, further])) == points + further)
        // The desktop version needs these parts.
        let text = String(decoding: data, as: UTF8.self)
        for part in ["FeatureCollection", "Feature", "LineString", "properties"] { #expect(text.contains(part)) }
    }
}

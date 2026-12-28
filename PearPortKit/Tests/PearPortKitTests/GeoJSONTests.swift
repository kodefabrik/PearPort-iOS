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

    /// Two legs that were driven, and a loop without end that begins where they end.
    private var trip: [SavedPart] {
        func point(_ east: Double, _ north: Double) -> Coordinate {
            Coordinate(latitude: 48.8 + north / 1000, longitude: 2.3 + east / 1000)
        }
        let (home, corner, shop) = (point(0, 0), point(3.1, 0.2), point(3, 5))
        let first = Way(
            path: [home, point(1, 0), corner], turns: [1, 1],
            limits: [Limit(point: 0, speed: 30 / 3.6), Limit(point: 1, speed: 70 / 3.6)])
        let second = Way(path: [corner, shop], limits: [Limit(point: 0, speed: 50 / 3.6)])
        let back = Way(path: [shop, point(9, 9), corner], turns: [1], limits: [Limit(point: 0, speed: 40 / 3.6)])
        let ring = Way(path: [shop, point(4, 5), point(4, 6), shop])
        return [
            SavedPart(
                legs: [
                    .init(start: home, end: corner, way: first),
                    .init(start: corner, end: point(3, 5.1), way: second, wayBack: back),
                ], travel: .drive, rounds: 3, stay: 300),
            SavedPart(
                legs: [.init(start: shop, end: shop, way: ring, isFixed: true, isFromFile: true)],
                travel: .walk, customSpeed: 4.828032, keepsLimits: false, followsRoads: false, rounds: nil),
        ]
    }

    @Test func readsWhatItWrites() throws {
        let data = try GeoJSON.data(for: trip)
        #expect(GeoJSON.parts(from: data) == trip)
        // Other apps, and the desktop version, only see the lines.
        let (points, expected) = (try GeoJSON.points(from: data), trip.flatMap { $0.legs.flatMap(\.way.path) })
        #expect(points.count == expected.count)
        // Foundation's other reader rounds the last digit differently.
        #expect(zip(points, expected).allSatisfy { $0.distance(to: $1) < 0.001 })
        let text = String(decoding: data, as: UTF8.self)
        for part in ["FeatureCollection", "Feature", "LineString", "properties"] { #expect(text.contains(part)) }
    }

    @Test func leavesOtherFilesToTheirLine() {
        #expect(GeoJSON.parts(from: Data(desktop.utf8)) == nil)
        #expect(GeoJSON.parts(from: Data()) == nil)
        #expect(GeoJSON.parts(from: Data(#"{"type": "FeatureCollection", "features": []}"#.utf8)) == nil)
    }

    /// Anyone can change a file. Nothing in it may crash the app.
    @Test(arguments: [
        (#""rounds":3"#, #""rounds":0"#), (#""rounds":3"#, #""rounds":5000"#), (#""wait":300"#, #""wait":-1"#),
        (#""speed":4.828032"#, #""speed":0"#), (#""turns":[1,1]"#, #""turns":[9]"#),
        (#""turns":[1,1]"#, #""turns":[-1]"#), (#""turns":[1,1]"#, #""turns":[1,0]"#), (#""limits":[[0,30],[1,70]]"#, #""limits":[]"#),
        (#""limits":[[0,30],[1,70]]"#, #""limits":[[0,30],[7,70]]"#),
        (#""limits":[[0,30],[1,70]]"#, #""limits":[[0,30],[2,50],[1,70]]"#),
        (#""limits":[[0,30],[1,70]]"#, #""limits":[[0,0]]"#), (#""limits":[[0,30],[1,70]]"#, #""limits":[[0]]"#),
        (#""part":2"#, #""part":7"#), (#""part":1"#, #""part":0"#), (#""travel":"drive""#, #""travel":"fly""#),
    ])
    func refusesImpossibleDetails(_ text: String, _ other: String) throws {
        let file = String(decoding: try GeoJSON.data(for: trip), as: UTF8.self)
        #expect(file.contains(text))
        let changed = Data(file.replacingOccurrences(of: text, with: other).utf8)
        #expect(GeoJSON.parts(from: changed) == nil)
        // The line is still good.
        #expect(try GeoJSON.points(from: changed).count == 9)
    }
}

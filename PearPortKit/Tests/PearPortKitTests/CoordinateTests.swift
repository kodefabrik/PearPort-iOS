import Testing

@testable import PearPortKit

private let paris = Coordinate(latitude: 48.8584, longitude: 2.2945)

struct CoordinateTests {
    @Test(arguments: [
        "48.8584, 2.2945", "48.8584,2.2945", " 48.8584 2.2945 ", "48.8584;2.2945",
        "48.85840° N, 2.29450° E", "48,85840° N, 2,29450° E", "48,8584 2,2945", "48,8584, 2,2945",
        "48.8584 n 2.2945 e",
    ])
    func readsText(_ text: String) {
        #expect(Coordinate(text) == paris)
    }

    @Test func readsSouthAndWest() {
        #expect(Coordinate("33,86° S, 70,5° W") == Coordinate(latitude: -33.86, longitude: -70.5))
        #expect(Coordinate("-33.86, -70.5") == Coordinate(latitude: -33.86, longitude: -70.5))
        #expect(Coordinate("10,20") == Coordinate(latitude: 10, longitude: 20))
    }

    @Test(arguments: [
        "", "Paris", "48.8584", "48,8584", "48,", "91, 0", "0, 181", "1, 2, 3", "5 Main",
        "10 Downing Street", "12 34th St", "12° E, 5° N",
    ])
    func refusesOtherText(_ text: String) {
        #expect(Coordinate(text) == nil)
    }

    @Test func measuresDistance() {
        let london = Coordinate(latitude: 51.5007, longitude: -0.1246)
        #expect(abs(paris.distance(to: london) - 340_900) < 1000)
        #expect(paris.distance(to: paris) == 0)
    }

    @Test func findsTheDirection() {
        let start = Coordinate(latitude: 0, longitude: 0)
        for (latitude, longitude, course) in [(1.0, 0.0, 0.0), (0, 1, 90), (-1, 0, 180), (0, -1, 270)] {
            let end = Coordinate(latitude: latitude, longitude: longitude)
            #expect(abs(start.course(to: end) - course) < 0.001)
        }
    }

    @Test func crossesTheDateLineTheShortWay() {
        let west = Coordinate(latitude: 0, longitude: 179)
        let east = Coordinate(latitude: 0, longitude: -179)
        #expect(west.distance(to: east) < 223_000)
        #expect(abs(west.point(at: 0.25, to: east).longitude - 179.5) < 1e-9)
        #expect(abs(west.point(at: 0.75, to: east).longitude + 179.5) < 1e-9)
    }
}

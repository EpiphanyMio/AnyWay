import XCTest
@testable import AnyWay

final class FaultTests: XCTestCase {
    let origin = try! Coordinate(latitude: 0, longitude: 0)

    func testSharedVectors() throws {
        for (mode, lat, lon) in [(FaultMode.spike, -0.00026941764945970724, -0.000014292366415702418),
                                 (FaultMode.coarse, 0.00013488745669855743, -0.00002450446714874488)] {
            let plan = try FaultPlan(mode: mode)
            let decision = try plan.decide(origin, previous: 2, elapsed: 5, deviceSeed: 42, finished: false)
            XCTAssertEqual(try XCTUnwrap(decision.attempted).latitude, lat, accuracy: 1e-12)
            XCTAssertEqual(try XCTUnwrap(decision.attempted).longitude, lon, accuracy: 1e-12)
            let last = try plan.decide(origin, previous: 2, elapsed: 5, deviceSeed: 42, finished: true)
            XCTAssertEqual(last.attempted, origin)
        }
    }

    func testTimeAndBoundaries() throws {
        let freeze = try FaultPlan(mode: .freeze, start: 1, duration: 2, count: 2)
        XCTAssertEqual([0, 1, 2.99, 3, 5, 7, 9].map(freeze.window), [nil, 0, 0, nil, 1, nil, nil])
        XCTAssertEqual(freeze.step(previous: 1.5, elapsed: 6), 2)
        XCTAssertEqual(freeze.step(previous: 0, elapsed: 9), 5)
        XCTAssertEqual(freeze.step(previous: 2.5, elapsed: 3.25), 0.25)
        let skip = try FaultPlan(mode: .skip, start: 1, duration: 2)
        XCTAssertEqual(skip.step(previous: 0, elapsed: 4), 4)
        let skipped = try skip.decide(origin, previous: 0, elapsed: 1, deviceSeed: 42, finished: true)
        XCTAssertNil(skipped.attempted)
        XCTAssertThrowsError(try FaultPlan(mode: .spike, seed: .max))
        XCTAssertThrowsError(try FaultPlan(duration: .infinity))
        var report = WriteLog()
        report.record(skipped, session: ObservationSession(alias: "A", mode: "route"), seed: 42, result: "skipped")
        let data = try JSONEncoder().encode(report)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("\"attempted\":null"))
    }

    func testSeededRoute() throws {
        let config = try RouteConfiguration(name: "Sample", point: origin,
            route: [origin, origin.moved(east: 200, north: 0)], speedMetersPerSecond: 2, jitterPercent: 30, passes: 3)
        func collect(_ seed: UInt64) -> [Coordinate] {
            var route = LiveRoute(configuration: config, seed: seed, index: 0, count: 1, reproducible: true)
            return (0..<120).map { _ in route.advance(seconds: 0.5) }
        }
        XCTAssertEqual(collect(42), collect(42))
        XCTAssertNotEqual(collect(42), collect(43))
    }
}

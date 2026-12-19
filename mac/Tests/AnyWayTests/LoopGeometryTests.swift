import XCTest
@testable import AnyWay

final class LoopGeometryTests: XCTestCase {
    func testTargetsAndPoles() throws {
        for start in try [Coordinate(latitude: 0, longitude: 179.9999),
                          Coordinate(latitude: 89.9999, longitude: 179.9),
                          Coordinate(latitude: -90, longitude: -160)] {
            let end = try start.moved(east: 60, north: 0)
            for length in [200.0, 400, 1000, 100_000] {
                for side in TrackSide.allCases {
                    let loop = try TrackTemplate.generate(from: start, to: end, side: side, targetMeters: length)
                    XCTAssertEqual(loop.points.first, loop.points.last)
                    XCTAssertEqual(loop.points[1], end)
                    XCTAssertTrue(loop.points.allSatisfy(\.isValid))
                    XCTAssertGreaterThan(loop.widthMeters, 0)
                    XCTAssertEqual(loop.lengthMeters, length, accuracy: 0.01)
                    if start.latitude == 0 { XCTAssertEqual(loop.points[50].latitude > 0, side == .left) }
                }
            }
        }
    }

    func testInvalidLengths() throws {
        let start = try Coordinate(latitude: 30, longitude: 40)
        let end = try start.moved(east: 100, north: 0)
        for length in [0.0, 100, 199.99, 200, 100_001, .infinity, .nan] {
            XCTAssertThrowsError(try TrackTemplate.generate(from: start, to: end, side: .right, targetMeters: length))
        }
    }
}

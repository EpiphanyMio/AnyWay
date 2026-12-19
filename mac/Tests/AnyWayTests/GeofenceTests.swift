import XCTest
@testable import AnyWay

final class GeofenceTests: XCTestCase {
    let center = try! Coordinate(latitude: 0, longitude: 179.99995)

    func testEdgesAndInvalidParameters() throws {
        let fence = try TestFence(id: "F", center: center, radius: 10, dwell: 5, hysteresis: 2)
        var visit = FenceVisit()
        let distances = [11.0, 10, 11, 12, 10, 11, 12, 12.001, 11, 10, 13]
        let events = distances.enumerated().map { visit.sample(fence, distance: $1, active: Double($0)) }
        XCTAssertEqual(events, [nil, "ENTER", nil, nil, nil, nil, "DWELL", "EXIT", nil, "ENTER", "EXIT"])
        XCTAssertThrowsError(try TestFence(id: "F", center: center, radius: 1, dwell: 5, hysteresis: 2))
        XCTAssertThrowsError(try TestFence(id: "F", center: center, radius: .nan, dwell: 5, hysteresis: 0))
    }

    func testSessionsPauseAndExport() throws {
        var book = LabJournal()
        let across = try center.moved(east: 8, north: 0)
        XCTAssertLessThan(across.longitude, -179)
        let key = try book.save(center: center, radius: 10, dwell: 5, hysteresis: 2)
        book.begin("a", alias: " =bad,\"Test\"", mode: "route")
        book.begin("b", alias: "Second", mode: "route")
        book.sent("a", point: across, now: 0, wall: Date(timeIntervalSince1970: 0))
        book.sent("b", point: try center.moved(east: 20, north: 0), now: 1)
        book.pause(true, now: 2)
        book.pause(false, now: 100)
        book.sent("a", point: across, now: 102)
        book.sent("b", point: center, now: 102)
        book.sent("a", point: across, now: 103)
        book.sent("a", point: across, now: 113)
        book.sent("b", point: try center.moved(east: 13, north: 0), now: 103)
        XCTAssertEqual(book.events.map(\.event), ["ENTER", "ENTER", "DWELL", "EXIT"])
        XCTAssertEqual(book.events.first?.timestamp, "1970-01-01T00:00:00.000Z")
        XCTAssertEqual(book.events[0].session, book.events[2].session)
        XCTAssertNotEqual(book.events[0].session, book.events[1].session)
        let dict = try JSONSerialization.jsonObject(with: book.export(csv: false)) as? [String: Any]
        XCTAssertEqual(dict?["formatVersion"] as? Int, 1)
        let csv = String(decoding: try book.export(csv: true), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"' =bad,\"\"Test\"\"\""))
        XCTAssertTrue(csv.contains("\"-179."))
        try book.save(center: center, radius: 11, dwell: 1, hysteresis: 1, key: key)
        book.sent("a", point: center, now: 114)
        XCTAssertEqual(book.events.last?.event, "ENTER")
        book.remove(key)
        book.clear("a")
        XCTAssertNil(book.positions["a"])
        XCTAssertNotNil(book.positions["b"])
    }
}

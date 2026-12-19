import XCTest
@testable import AnyWay

final class GPXTests: XCTestCase {
    func testSegmentSelectionAndRoundTrip() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let doc = try GPXCodec.decode(GPXCodec.readFile(root.appendingPathComponent("tests/fixtures/segments.gpx")))
        XCTAssertEqual(doc.segments.map(\.count), [1, 2, 3, 1])
        XCTAssertTrue(doc.hasMetadata)
        XCTAssertEqual(try doc.selected(0), [try Coordinate(latitude: -90, longitude: 180)])
        XCTAssertThrowsError(try doc.selected(1))
        XCTAssertEqual(try doc.selected(1, allowReturn: true).count, 2)
        XCTAssertEqual(try doc.selected(2).count, 3)
        XCTAssertEqual(try GPXCodec.decode(GPXCodec.encode(doc.segments)).segments, doc.segments)
    }

    func testInvalidInputAndLimits() throws {
        for xml in [#"<gpx><rte><rtept lat="91" lon="0"/></rte></gpx>"#,
                    #"<gpx><rte><rtept lat="0" lon="nan"/></rte></gpx>"#,
                    #"<gpx version="1.0"/>"#, "<gpx/>", "<gpx><rte><rtept/></rte></gpx>",
                    #"<gpx><wpt lat="0" lon="1"/></gpx>"#, "<gpx><rte/></gpx>",
                    #"<!DOCTYPE gpx [<!ENTITY test "no">]><gpx/>"#, "\0",
                    "<gpx><rte>" + String(repeating: #"<rtept lat="1" lon="2"/>"#, count: 10001) + "</rte></gpx>"] {
            XCTAssertThrowsError(try GPXCodec.decode(Data(xml.utf8)))
        }
        XCTAssertThrowsError(try GPXCodec.decode(Data(repeating: 65, count: GPXCodec.limit + 1)))
        let points = Array(repeating: try Coordinate(latitude: 1, longitude: 2), count: 10_000)
        XCTAssertEqual(try GPXCodec.decode(GPXCodec.encode([points])).segments.first?.count, 10000)
        XCTAssertThrowsError(try GPXCodec.encode([points, points]))
    }
}

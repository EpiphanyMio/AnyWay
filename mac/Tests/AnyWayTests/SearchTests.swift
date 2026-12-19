import XCTest
@testable import AnyWay

final class SearchTests: XCTestCase {
    func testOfflineCoordinates() throws {
        XCTAssertEqual(try PlaceQuery.coordinate(" -90 , 180 "), try Coordinate(latitude: -90, longitude: 180))
        XCTAssertEqual(try PlaceQuery.coordinate("+90， -180"), try Coordinate(latitude: 90, longitude: -180))
        XCTAssertEqual(try PlaceQuery.coordinate(".25, +1.5e1"), try Coordinate(latitude: 0.25, longitude: 15))
        for text in ["91,0", "116,39", "NaN, 0", "1, -Inf", ",", "2,3,4", "1.2 30", "3,",
                     "1e999,1", "-0.5,broken", "1,181", "45;7", "latitude=10"] {
            XCTAssertThrowsError(try PlaceQuery.coordinate(text), text)
        }
        XCTAssertNil(try PlaceQuery.coordinate("12 Main St, Boston"))
    }

    @MainActor func testProviderOrderHistoryFailureAndCancellation() async throws {
        let suite = "search-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coord = try Coordinate(latitude: 0, longitude: 0)
        let results = ["Museum", "University"].map { PlaceResult(name: $0, subtitle: "POI", coordinate: coord) }
        var calls: [String] = []
        var resume: CheckedContinuation<[PlaceResult], Never>?
        let service = PlaceSearchController(defaults: defaults) { query in
            calls.append(query)
            switch query {
            case "slow": return await withCheckedContinuation { resume = $0 }
            case "empty": return []
            case "failed": throw URLError(.timedOut)
            default: return results
            }
        }
        for input in ["0,0", "122,23"] {
            service.query = input
            XCTAssertNil(service.search())
        }
        XCTAssertTrue(calls.isEmpty)
        service.query = "slow"
        let first = service.search()
        while resume == nil { await Task.yield() }
        service.query = "city"
        await service.search()?.value
        resume?.resume(returning: [])
        await first?.value
        XCTAssertEqual(service.results.map(\.name), ["Museum", "University"])
        service.select(results[1])
        XCTAssertEqual(service.selected?.name, "University")
        XCTAssertEqual(calls, ["slow", "city"])
        XCTAssertEqual(service.history.first, "city")
        for query in ["empty", "failed"] {
            service.query = query
            await service.search()?.value
            XCTAssertTrue(service.results.isEmpty)
            XCTAssertNil(service.selected)
            XCTAssertFalse(service.isSearching)
            XCTAssertFalse(service.message.isEmpty)
        }
    }
}

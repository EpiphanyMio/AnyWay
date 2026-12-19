import XCTest
@testable import AnyWay

private final class DeviceRecorder: @unchecked Sendable {
    let lock = NSLock()
    private var locations = [String: [Coordinate]]()
    private var resets = [String]()
    var failingSet: String?
    var failingReset: String?

    func write(_ point: Coordinate, _ device: LocationDevice) throws {
        try lock.withLock {
            if failingSet == device.id { throw SimctlError.failed("offline") }
            locations[device.id, default: []].append(point)
        }
    }

    func clear(_ device: LocationDevice) throws {
        try lock.withLock {
            if failingReset == device.id { throw SimctlError.failed("offline") }
            resets.append(device.id)
        }
    }

    func samples(_ device: LocationDevice) -> [Coordinate] { lock.withLock { locations[device.id] ?? [] } }
    var restored: [String] { lock.withLock { resets } }
}

final class PlaybackTests: XCTestCase {
    let a = LocationDevice(name: "Test A", udid: "A", kind: .simulator)
    let b = LocationDevice(name: "Test B", udid: "B", kind: .simulator)

    func testClockAndRoles() throws {
        var clock = PlaybackClock(now: 100)
        clock.change(102, paused: true)
        clock.change(120, rate: 4)
        XCTAssertEqual(clock.sample(130).scaled, 2)
        clock.change(131, paused: false)
        clock.change(132, rate: 0.5)
        XCTAssertEqual(clock.sample(134).scaled, 7)
        XCTAssertEqual(clock.sample(134).wall, 5)
        XCTAssertThrowsError(try RolePair(enabled: true, a: "a", b: "a").validate(available: ["a", "b"]))
        XCTAssertThrowsError(try RolePair(enabled: true, a: "a", b: "b").validate(available: ["a"]))
        var starts = FirstWrites(["a", "b"])
        starts.record("a", at: 10)
        starts.record("a", at: 20)
        starts.record("b", at: 10.125)
        XCTAssertEqual(starts.spread, 125)
    }

    @MainActor
    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<300 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTFail("Timed out waiting for device state")
    }

    @MainActor
    private func start(_ log: DeviceRecorder) throws -> SimulatorController {
        let controller = SimulatorController(write: { try log.write($0, $1) }, reset: { try log.clear($0) })
        controller.devices = [a, b]
        try controller.configurePair(RolePair(enabled: true, a: a.id, b: b.id))
        let origin = try Coordinate(latitude: 0, longitude: 0)
        let config = try RouteConfiguration(name: "QA", point: origin, route: [origin, origin.moved(east: 200, north: 0)],
                                            speedMetersPerSecond: 2, jitterPercent: 0, passes: 1)
        controller.start(configurations: [a.id: config], held: [b.id: try Coordinate(latitude: 1, longitude: 2)])
        return controller
    }

    @MainActor
    func testPauseAndRestoreAfterWrites() async throws {
        let log = DeviceRecorder()
        log.failingReset = a.id
        let controller = try start(log)
        try await wait { controller.starts.spread != nil }
        XCTAssertEqual(log.samples(b).count, 1)
        XCTAssertEqual(controller.journal.positions[b.id]?.point.latitude, 1)
        controller.togglePause()
        try await Task.sleep(nanoseconds: 110_000_000)
        let n = log.samples(a).count
        try await Task.sleep(nanoseconds: 650_000_000)
        XCTAssertEqual(log.samples(a).count, n)
        controller.changeRate(4)
        controller.togglePause()
        try await wait { log.samples(a).count > n }
        controller.restoreAll()
        try await wait { !controller.isBusy }
        XCTAssertEqual(Array(controller.owned.keys), [a.id])
        XCTAssertEqual(log.restored, [b.id])
        log.failingReset = nil
        controller.restoreAll()
        try await wait { !controller.isBusy }
        XCTAssertTrue(controller.journal.positions.isEmpty)
        XCTAssertEqual(log.restored, [b.id, a.id])
    }

    @MainActor
    func testFailureDoesNotCancelPeer() async throws {
        let log = DeviceRecorder()
        log.failingSet = b.id
        let controller = try start(log)
        try await wait { log.samples(a).count >= 2 }
        XCTAssertTrue(controller.isRunning)
        XCTAssertNil(controller.journal.positions[b.id])
        controller.stop()
        try await wait { !controller.isBusy }
        XCTAssertTrue(log.restored.isEmpty)
        XCTAssertTrue(controller.status.contains("offline"))
        XCTAssertNotNil(controller.journal.positions[a.id])
    }
}

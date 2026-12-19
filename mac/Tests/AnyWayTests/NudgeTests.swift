import AppKit
import XCTest
@testable import AnyWay

final class NudgeTests: XCTestCase {
    func testThrottleReleaseDiagonalAccelerationAndFocusLoss() throws {
        var keys = NudgeKeys()
        keys.press(13)
        let up = try XCTUnwrap(keys.next(at: 0, step: 2, fast: false))
        XCTAssertEqual(up.north, 2)
        XCTAssertEqual(up.east, 0)
        XCTAssertNil(keys.next(at: 0.19, step: 2, fast: false))
        keys.press(124)
        keys.press(2)
        let diagonal = try XCTUnwrap(keys.next(at: 0.21, step: 3, fast: true))
        XCTAssertEqual(hypot(diagonal.east, diagonal.north), 15, accuracy: 0.0001)
        XCTAssertEqual(diagonal.east, diagonal.north)
        keys.release(2)
        keys.release(124)
        keys.press(125)
        XCTAssertNil(keys.next(at: 0.6, step: 1, fast: false))
        keys.release(13)
        let down = try XCTUnwrap(keys.next(at: 1, step: 1, fast: false))
        XCTAssertEqual(down.north, -1)
        keys.clear()
        XCTAssertNil(keys.next(at: 2, step: 1, fast: false))
        keys.press(24)
        XCTAssertNil(keys.next(at: 3, step: 1, fast: false))
    }

    @MainActor
    func testPadIsOptInAndProgressTracksMotion() throws {
        let pad = NudgeKeyView()
        XCTAssertFalse(pad.acceptsFirstResponder)
        pad.enabled = true
        XCTAssertTrue(pad.acceptsFirstResponder)
        var sent = false
        pad.send = { _, _ in sent = true }
        let press = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "w", charactersIgnoringModifiers: "w",
            isARepeat: false, keyCode: 13))
        pad.keyDown(with: press)
        XCTAssertFalse(sent)
        let zero = try Coordinate(latitude: 0, longitude: 0)
        let config = try RouteConfiguration(name: "QA", point: zero, route: [zero, zero.moved(east: 10, north: 0)],
                                            speedMetersPerSecond: 2, jitterPercent: 0, passes: 2)
        var route = LiveRoute(configuration: config, seed: 42, index: 0, count: 1)
        XCTAssertEqual(route.fractionCompleted, 0)
        _ = route.advance(seconds: 5)
        XCTAssertEqual(route.fractionCompleted, 0.25, accuracy: 0.002)
        _ = route.advance(seconds: 100)
        XCTAssertEqual(route.fractionCompleted, 0.5)
        _ = route.advance(seconds: 100)
        XCTAssertEqual(route.fractionCompleted, 1)
    }
}

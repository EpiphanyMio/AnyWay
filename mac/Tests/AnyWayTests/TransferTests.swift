import XCTest
@testable import AnyWay

final class TransferTests: XCTestCase {
    let nonce = String(repeating: "ab", count: 16)
    let content = Data("{\"schemaVersion\":1}".utf8)

    func testCanonicalCodesAndValidation() throws {
        let token = String(repeating: "ab", count: 32)
        let link = ShareLink(host: "192.168.0.3", port: 52000, size: content.count,
                             token: token, hash: ShareLink.digest(content))
        XCTAssertEqual(try ShareLink.parse(link.code), link)
        for host in ["127.0.0.1", "127.1", "10.01.1.1", "localhost", "::1", "8.8.8.8", "0.0.0.0",
                     "192.0.2.1", "169.254.1.1", "172.32.0.1", "192.168.1.2/path"] {
            XCTAssertThrowsError(try ShareLink.parse(link.code.replacingOccurrences(of: link.host, with: host)))
        }
        XCTAssertThrowsError(try ShareLink.parse(link.code.replacingOccurrences(of: ":52000:", with: ":80:")))
        XCTAssertThrowsError(try ShareLink.parse(link.code + ":"))
        XCTAssertThrowsError(try ShareLink.parse(link.code.replacingOccurrences(of: token, with: "../../")))
        XCTAssertThrowsError(try ShareLink.parse(link.code.replacingOccurrences(of: ":\(content.count):", with: ":4194305:")))
        let response = "HTTP/1.1 200 OK\r\nContent-Length: \(content.count)\r\nContent-Type: application/json\r\n\r\n"
        XCTAssertEqual(try link.check(Data(response.utf8) + content, confirm: false), content)
        for bad in [response, response.replacingOccurrences(of: "200 OK", with: "302 Found"),
                    response.replacingOccurrences(of: "application/json", with: "text/html")] {
            XCTAssertThrowsError(try link.check(Data(bad.utf8) + Data(repeating: 0, count: content.count), confirm: false))
        }
    }

    #if DEBUG
    func testRetryAcknowledgeAndClose() throws {
        let server = try SnapshotServer.localTest(content)
        defer { server.close() }
        let link = server.link
        XCTAssertThrowsError(try LocalSocket.loopback(link, client: nonce, confirm: true))
        XCTAssertEqual(try LocalSocket.loopback(link, client: nonce, confirm: false), content)
        XCTAssertThrowsError(try LocalSocket.loopback(link, client: String(repeating: "ce", count: 16), confirm: false))
        XCTAssertEqual(try LocalSocket.loopback(link, client: nonce, confirm: false), content)
        XCTAssertEqual(try LocalSocket.loopback(link, client: nonce, confirm: true), Data())
        server.close()
        XCTAssertEqual(server.status, .complete)
        XCTAssertThrowsError(try LocalSocket.loopback(link, client: nonce, confirm: false))
    }

    func testExpireCancelAndFailure() throws {
        let expired = try SnapshotServer.localTest(content, lifetime: 0.1)
        Thread.sleep(forTimeInterval: 0.35)
        XCTAssertEqual(expired.status, .expired)
        expired.close()
        let canceled = try SnapshotServer.localTest(content)
        canceled.close()
        XCTAssertEqual(canceled.status, .canceled)
        XCTAssertThrowsError(try LocalSocket.loopback(canceled.link, client: nonce, confirm: false))
        let failed = try SnapshotServer.localTest(content)
        for _ in 1...4 { XCTAssertEqual(try LocalSocket.loopback(failed.link, client: nonce, confirm: false), content) }
        XCTAssertThrowsError(try LocalSocket.loopback(failed.link, client: nonce, confirm: false))
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(failed.status, .failed)
        failed.close()
    }
    #endif
}

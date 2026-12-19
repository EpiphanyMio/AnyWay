import Foundation

@main struct Interop {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        #if DEBUG
        let source = try ShareLink.parse(String(contentsOf: directory.appendingPathComponent("share.txt"), encoding: .ascii))
        let link = ShareLink(host: "127.0.0.1", port: source.port, size: source.size, token: source.token, hash: source.hash)
        let client = ShareLink.randomHex(bytes: 16)
        let first = try LocalSocket.loopback(link, client: client, confirm: false)
        let retry = try LocalSocket.loopback(link, client: client, confirm: false)
        let downloaded = try ConfigurationCodec.decode(retry)
        precondition(first == retry && downloaded.dynamicSpeedPlan.preset.rawValue == "easy")
        _ = try LocalSocket.loopback(link, client: client, confirm: true)
        #endif
        let gpx = try GPXCodec.decode(GPXCodec.readFile(directory.appendingPathComponent("from-python.gpx")))
        precondition(gpx.segments.map(\.count) == [1, 2, 3, 1])
        try GPXCodec.encode(gpx.segments).write(to: directory.appendingPathComponent("from-swift.gpx"))
        let suite = "AnyWay-interop-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for (index, wire) in ["campus", "campus", "easy", "endurance"].enumerated() {
            let original = try ConfigurationCodec.decode(Data(contentsOf: directory.appendingPathComponent("from-python-\(index).json")))
            precondition(original.dynamicSpeedPlan.preset.rawValue == wire)
            var editor = RouteOptions()
            editor.apply(original)
            let draft = RouteDraft(name: editor.name, latitude: "22.2862", longitude: "114.1495",
                                   points: original.route, routeText: "pending", textPending: true,
                                   speed: editor.speed, jitter: editor.jitter, passes: editor.passes,
                                   pathVariation: editor.variation, dynamicSpeed: editor.dynamic,
                                   dynamicSpeedDraft: editor.planDraft, editorMode: 1)
            let store = RouteDraftStore(defaults: defaults)
            let old = try JSONEncoder().encode(draft)
            precondition(String(decoding: old, as: UTF8.self).contains("\"\(wire)\""))
            defaults.set(old, forKey: "lastRouteDraft.v1")
            guard let copy = store.load(), copy == draft else { fatalError("draft lost") }
            var reopened = RouteOptions()
            reopened.apply(copy)
            let config = try reopened.configuration(point: original.point, route: copy.points, forRun: false)
            precondition(config == original && reopened.editorMode == 1)
            try ConfigurationCodec.encode(config).write(to: directory.appendingPathComponent("from-swift-\(index).json"))
        }
    }
}

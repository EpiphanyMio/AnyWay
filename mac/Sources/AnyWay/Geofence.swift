import Foundation

struct TestFence: Identifiable, Equatable {
    let id: String
    let center: Coordinate
    let radius: Double
    let dwell: Double
    let hysteresis: Double

    init(id: String, center: Coordinate, radius: Double, dwell: Double, hysteresis: Double) throws {
        guard center.isValid, (1...100000).contains(radius), (1...86400).contains(dwell),
              (0...min(radius, 1000)).contains(hysteresis) else {
            throw SimctlError.failed(L("半径 1～100000 米，停留 1～86400 秒。滞回需在 0 到半径之间，最多 1000 米。"))
        }
        self.id = id
        self.center = center
        self.radius = radius
        self.dwell = dwell
        self.hysteresis = hysteresis
    }
}

struct FenceVisit {
    private var entered: TimeInterval?
    private var dwelt = false

    mutating func sample(_ fence: TestFence, distance: Double, active: TimeInterval) -> String? {
        guard let entered else {
            if distance <= fence.radius {
                self.entered = active
                dwelt = false
                return "ENTER"
            }
            return nil
        }
        if distance > fence.radius + fence.hysteresis {
            self.entered = nil
            return "EXIT"
        }
        if !dwelt && active - entered >= fence.dwell {
            dwelt = true
            return "DWELL"
        }
        return nil
    }
}

struct ObservationSession {
    let alias: String
    let mode: String
    let id = UUID().uuidString
    var visits = [String: FenceVisit]()
    var paused: TimeInterval?
    var excluded: TimeInterval = 0
    var lastTick = -Double.infinity

    mutating func setPaused(_ value: Bool, now: TimeInterval) {
        if value && paused == nil { paused = now }
        if !value, let paused {
            excluded += max(0, now - paused)
            self.paused = nil
        }
    }
}

struct SentPosition: Equatable {
    let alias: String
    let point: Coordinate
}

struct FenceReference: Encodable, Identifiable {
    let id = UUID()
    let event, device, session, fence, timestamp: String
    let latitude, longitude, centerLatitude, centerLongitude: Double
    let radiusMeters, dwellSeconds, hysteresisMeters, distanceMeters: Double
    let source = "local-reference/bridge-set"

    enum CodingKeys: String, CodingKey, CaseIterable {
        case event, device, session, fence, timestamp, latitude, longitude, centerLatitude, centerLongitude
        case radiusMeters, dwellSeconds, hysteresisMeters, distanceMeters, source
    }
}

enum SheetCSV {
    static func cell(_ text: String, numeric: Bool = false) -> String {
        let trimmed = text.drop(while: { $0.isWhitespace || $0 == "\u{feff}" })
        let risky = trimmed.first.map { "=+-@＝＋－＠".contains($0) } == true || text.hasPrefix("\n")
            || text.hasPrefix("\r") || text.hasPrefix("\t")
        let prefix = !numeric && risky ? "'" : ""
        return "\"" + prefix + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func encode<T: Encodable>(_ fields: [String], rows: [T]) throws -> Data {
        let objects = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows)) as? [[String: Any]] ?? []
        var lines = [fields.map { cell($0) }.joined(separator: ",")]
        for row in objects {
            lines.append(fields.map { key in
                let value = row[key] ?? ""
                return cell(String(describing: value), numeric: value is NSNumber)
            }.joined(separator: ","))
        }
        return Data((lines.joined(separator: "\r\n") + "\r\n").utf8)
    }
}

struct LabJournal {
    private(set) var fences = [TestFence]()
    private(set) var sessions = [String: ObservationSession]()
    private(set) var positions = [String: SentPosition]()
    private(set) var events = [FenceReference]()
    private(set) var dropped = 0
    private var nextID = 1

    @discardableResult
    mutating func save(center: Coordinate, radius: Double, dwell: Double, hysteresis: Double,
                       key: String? = nil) throws -> String {
        let id = key ?? "F\(nextID)"
        let fence = try TestFence(id: id, center: center, radius: radius, dwell: dwell, hysteresis: hysteresis)
        if let index = fences.firstIndex(where: { $0.id == id }) {
            fences[index] = fence
        } else {
            guard key == nil else { throw SimctlError.failed(L("此围栏已移除。")) }
            guard fences.count < 32 else { throw SimctlError.failed(L("最多同时设置 32 个围栏。")) }
            nextID += 1
            fences.append(fence)
        }
        resetVisits(id)
        return id
    }

    private mutating func resetVisits(_ id: String) {
        for key in Array(sessions.keys) { sessions[key]?.visits[id] = nil }
    }

    mutating func remove(_ id: String) {
        fences.removeAll { $0.id == id }
        resetVisits(id)
    }

    mutating func begin(_ device: String, alias: String, mode: String) {
        sessions[device] = ObservationSession(alias: alias, mode: mode)
    }

    mutating func clear(_ device: String) {
        positions[device] = nil
        sessions[device] = nil
    }

    mutating func pause(_ value: Bool, now: TimeInterval) {
        for key in Array(sessions.keys) where sessions[key]?.mode == "route" {
            sessions[key]?.setPaused(value, now: now)
        }
    }

    mutating func sent(_ device: String, point: Coordinate, now: TimeInterval, wall: Date = Date()) {
        guard var session = sessions[device], now >= session.lastTick else { return }
        session.lastTick = now
        positions[device] = SentPosition(alias: session.alias, point: point)
        let active = (session.paused ?? now) - session.excluded
        for fence in fences {
            let distance = point.distance(to: fence.center)
            if let event = session.visits[fence.id, default: FenceVisit()].sample(fence, distance: distance, active: active) {
                if events.count == 10_000 { events.removeFirst(); dropped += 1 }
                events.append(FenceReference(event: event, device: session.alias, session: session.id,
                    fence: fence.id, timestamp: wall.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)),
                    latitude: point.latitude, longitude: point.longitude,
                    centerLatitude: fence.center.latitude, centerLongitude: fence.center.longitude,
                    radiusMeters: fence.radius, dwellSeconds: fence.dwell, hysteresisMeters: fence.hysteresis,
                    distanceMeters: distance))
            }
        }
        sessions[device] = session
    }

    func export(csv: Bool) throws -> Data {
        if csv { return try SheetCSV.encode(FenceReference.CodingKeys.allCases.map(\.rawValue), rows: events) }
        struct Report: Encodable {
            let formatVersion = 1
            let dropped: Int
            let events: [FenceReference]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(Report(dropped: dropped, events: events))
    }
}

import Foundation

struct PlaybackClock {
    static let rates = [0.25, 0.5, 1, 2, 4]
    private var anchor: Double
    private var wall = 0.0
    private var scaled = 0.0
    private(set) var paused = false
    private(set) var rate: Double

    init(now: Double = ProcessInfo.processInfo.systemUptime, rate: Double = 1) {
        self.anchor = now
        self.rate = rate
    }

    func sample(_ now: Double) -> (wall: Double, scaled: Double, paused: Bool) {
        let delta = paused ? 0 : max(0, now - anchor)
        return (wall + delta, scaled + delta * rate, paused)
    }

    mutating func change(_ now: Double, paused: Bool? = nil, rate: Double? = nil) {
        let current = sample(now)
        wall = current.wall
        scaled = current.scaled
        anchor = now
        if let paused { self.paused = paused }
        if let rate, Self.rates.contains(rate) { self.rate = rate }
    }
}

struct RolePair {
    var enabled = false
    var a = ""
    var b = ""
    var holdA = false
    var holdB = true

    func validate(available: Set<String>) throws {
        if enabled && (a == b || !available.contains(a) || !available.contains(b)) {
            throw SimctlError.failed(L("请选择两台不同且已连接的设备。"))
        }
    }

    func hold(_ id: String) -> Bool { enabled && ((id == a && holdA) || (id == b && holdB)) }

    func prefix(_ id: String) -> String {
        guard enabled else { return "" }
        return id == a ? "A · " : (id == b ? "B · " : "")
    }
}

struct FirstWrites {
    let targets: Set<String>
    private(set) var times = [String: Double]()

    init(_ targets: Set<String> = []) { self.targets = targets }

    mutating func record(_ id: String, at time: Double) {
        if targets.contains(id), times[id] == nil { times[id] = time }
    }

    var spread: Double? {
        guard times.count > 1, times.count == targets.count,
              let first = times.values.min(), let last = times.values.max() else { return nil }
        return (last - first) * 1000
    }
}

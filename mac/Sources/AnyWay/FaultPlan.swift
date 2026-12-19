import Foundation

enum FaultMode: String, CaseIterable {
    case off, skip, freeze, spike, coarse
    var title: String {
        switch self {
        case .off: return L("关闭")
        case .skip: return L("跳过发送，路线继续")
        case .freeze: return L("冻结路线时钟")
        case .spike: return L("位置毛刺")
        case .coarse: return L("低精度预设")
        }
    }
}

struct WriteDecision {
    let elapsed: Double
    let theoretical: Coordinate
    let attempted: Coordinate?
    let effect: String
}

struct FaultPlan {
    let mode: FaultMode
    let seed: UInt64
    let start, duration: Double
    let count: Int
    let offset, interval: Double

    static let off = try! FaultPlan()

    init(mode: FaultMode = .off, seed: UInt64 = 42, start: Double = 5, duration: Double = 3,
         count: Int = 1, offset: Double = 30, interval: Double = 3) throws {
        guard seed <= UInt32.max, (1...3600).contains(start), (0.5...300).contains(duration),
              (1...20).contains(count), (1...1000).contains(offset), (1...10).contains(interval) else {
            throw SimctlError.failed(L("参数无效。种子 0～4294967295，开始 1～3600 秒，持续 0.5～300 秒，次数 1～20，偏移 1～1000 米，更新间隔 1～10 秒。"))
        }
        self.mode = mode
        self.seed = seed
        self.start = start
        self.duration = duration
        self.count = count
        self.offset = offset
        self.interval = interval
    }

    func window(_ elapsed: Double) -> Int? {
        guard mode != .off && mode != .coarse, elapsed >= start,
              elapsed < start + Double(count) * (duration + 2) else { return nil }
        let index = Int((elapsed - start) / (duration + 2))
        return index < count && elapsed < start + Double(index) * (duration + 2) + duration ? index : nil
    }

    func step(previous: Double, elapsed: Double) -> Double {
        var delta = max(0, elapsed - previous)
        if mode == .freeze {
            for index in 0..<count {
                let from = start + Double(index) * (duration + 2)
                delta -= max(0, min(from + duration, elapsed) - max(previous, from))
            }
        }
        return max(0, delta)
    }

    func decide(_ point: Coordinate, previous: Double, elapsed: Double, deviceSeed: UInt64,
                finished: Bool) throws -> WriteDecision {
        var slot = window(elapsed)
        func choice(_ attempted: Coordinate?, _ effect: String) -> WriteDecision {
            WriteDecision(elapsed: elapsed, theoretical: point, attempted: attempted, effect: effect)
        }
        if slot != nil && (mode == .skip || mode == .freeze) { return choice(nil, mode.rawValue) }
        if elapsed <= 0 || finished { return choice(point, "normal") }
        if mode == .coarse {
            slot = Int(elapsed / interval)
            if slot == Int(previous / interval) { return choice(nil, "coarse") }
        }
        guard let slot else { return choice(point, "normal") }
        var rng = MotionRandom(seed: deviceSeed &+ (UInt64(slot) &* 2 &* 0x9e3779b97f4a7c15))
        let angle = rng.unit() * 2 * Double.pi
        let distance = mode == .spike ? offset : offset * (0.25 + 0.75 * rng.unit())
        return try choice(point.moved(east: distance * cos(angle), north: distance * sin(angle)), mode.rawValue)
    }
}

struct WriteLog: Encodable {
    struct Entry: Encodable {
        let device, session, seed, timestamp, effect, result: String
        let elapsed: Double
        let theoretical: Coordinate
        let attempted: Coordinate?
        enum CodingKeys: String, CodingKey {
            case device, session, seed, timestamp, effect, result, elapsed, theoretical, attempted
        }
        func encode(to encoder: Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            try box.encode(device, forKey: .device)
            try box.encode(session, forKey: .session)
            try box.encode(seed, forKey: .seed)
            try box.encode(timestamp, forKey: .timestamp)
            try box.encode(effect, forKey: .effect)
            try box.encode(result, forKey: .result)
            try box.encode(elapsed, forKey: .elapsed)
            try box.encode(theoretical, forKey: .theoretical)
            try box.encode(attempted, forKey: .attempted)
        }
    }
    let formatVersion = 1
    private(set) var writes = [Entry]()
    private(set) var dropped = 0

    mutating func record(_ decision: WriteDecision, session: ObservationSession, seed: UInt64, result: String) {
        if writes.count == 10_000 { writes.removeFirst(); dropped += 1 }
        writes.append(Entry(device: session.alias, session: session.id, seed: String(seed),
            timestamp: Date().ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true, timeZone: .gmt)),
            effect: decision.effect, result: result, elapsed: decision.elapsed, theoretical: decision.theoretical,
            attempted: decision.attempted))
    }
}

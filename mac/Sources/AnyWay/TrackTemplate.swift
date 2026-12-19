import Foundation

enum TrackSide: String, CaseIterable, Identifiable {
    case left
    case right

    var id: Self { self }
    var title: String { self == .left ? L("左侧") : L("右侧") }
}

enum TrackTemplateError: LocalizedError {
    case invalidStraight
    case invalidLocation
    case invalidLength

    var errorDescription: String? {
        switch self {
        case .invalidStraight: L("直边至少 0.1 米，周长需比两倍直边至少多 0.01 米。")
        case .invalidLocation: L("无法在指定位置生成所选周长的环路。")
        case .invalidLength: L("目标周长须为 10～100000 米。")
        }
    }
}

struct GeneratedTrack {
    let points: [Coordinate]
    let lengthMeters: Double
    let widthMeters: Double
}

extension Coordinate {
    /// Geodesic displacement in the local east/north frame, including at the poles.
    func moved(east: Double, north: Double) throws -> Coordinate {
        let length = hypot(east, north)
        guard length.isFinite else { throw RouteError.invalidCoordinate }
        guard length > 0 else { return self }
        let angle = length / 6_371_000
        let lat = latitude * .pi / 180
        let scale = sin(angle) / length
        let x = cos(lat) * cos(angle) - sin(lat) * north * scale
        let y = east * scale
        let z = sin(lat) * cos(angle) + cos(lat) * north * scale
        let lon = longitude + atan2(y, x) * 180 / .pi
        return try Coordinate(latitude: atan2(z, hypot(x, y)) * 180 / .pi,
                              longitude: (lon + 540).truncatingRemainder(dividingBy: 360) - 180)
    }
}

enum TrackTemplate {
    private static let arcSegments = 48

    static func generate(from start: Coordinate, to end: Coordinate,
                         side: TrackSide, targetMeters: Double = 400) throws -> GeneratedTrack {
        guard targetMeters.isFinite, (10...100_000).contains(targetMeters) else {
            throw TrackTemplateError.invalidLength
        }
        let straight = start.distance(to: end)
        guard straight >= 0.1, targetMeters - 2 * straight >= 0.01 else {
            throw TrackTemplateError.invalidStraight
        }
        let lat1 = start.latitude * .pi / 180, lat2 = end.latitude * .pi / 180
        let delta = (end.longitude - start.longitude) * .pi / 180
        let bearing = atan2(sin(delta) * cos(lat2),
                            cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(delta))
        let alongEast = sin(bearing), alongNorth = cos(bearing)
        let acrossEast = side == .left ? -alongNorth : alongNorth
        let acrossNorth = side == .left ? alongEast : -alongEast

        func coordinate(along: Double, across: Double) throws -> Coordinate {
            try start.moved(east: along * alongEast + across * acrossEast,
                            north: along * alongNorth + across * acrossNorth)
        }

        func path(radius: Double) throws -> [Coordinate] {
            var points = [start, end]
            for index in 1...arcSegments {
                let angle = -.pi / 2 + .pi * Double(index) / Double(arcSegments)
                points.append(try coordinate(along: straight + radius * cos(angle),
                                             across: radius + radius * sin(angle)))
            }
            points.append(try coordinate(along: 0, across: 2 * radius))
            for index in 1..<arcSegments {
                let angle = .pi / 2 + .pi * Double(index) / Double(arcSegments)
                points.append(try coordinate(along: radius * cos(angle),
                                             across: radius + radius * sin(angle)))
            }
            points.append(start)
            return points
        }

        func length(_ points: [Coordinate]) -> Double {
            zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
        }

        var lower = 0.0
        var upper = targetMeters / 2
        // Fit the actual spherical chord sum, including the selected straight.
        for _ in 0..<36 {
            let radius = (lower + upper) / 2
            if length(try path(radius: radius)) < targetMeters {
                lower = radius
            } else {
                upper = radius
            }
        }
        let radius = (lower + upper) / 2
        let points = try path(radius: radius)
        let measured = length(points)
        guard radius > 0, abs(measured - targetMeters) <= 0.01 else {
            throw TrackTemplateError.invalidLocation
        }
        return GeneratedTrack(points: points, lengthMeters: measured, widthMeters: 2 * radius)
    }
}

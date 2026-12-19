import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

struct SpatialGPX: Sendable {
    let segments: [[Coordinate]]
    let hasMetadata: Bool

    func selected(_ index: Int, allowReturn: Bool = false) throws -> [Coordinate] {
        guard segments.indices.contains(index) else { throw GPXError.invalid }
        let points = segments[index]
        guard points.first == points.last || allowReturn else { throw GPXError.open }
        return points
    }
}

enum GPXError: LocalizedError {
    case invalid, limits, open, empty, unsupported

    var errorDescription: String? {
        switch self {
        case .invalid: L("请检查 GPX 1.1 格式和经纬度。仅支持不含 DTD 和实体声明的 UTF-8 文件。")
        case .limits: L("GPX 最大 8 MiB，最多 256 个分段、10000 个坐标点。")
        case .open: L("开放轨迹需要确认播放时从终点返回起点。")
        case .empty: L("GPX 缺少轨迹点或包含空分段。")
        case .unsupported: L("仅支持标准 GPX 轨迹段或路线中的坐标点。")
        }
    }
}

enum GPXCodec {
    static let limit = 8 * 1024 * 1024
    static let namespace = "http://www.topografix.com/GPX/1/1"

    static func readFile(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        while let chunk = try file.read(upToCount: min(65_536, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= limit else { throw GPXError.limits }
        }
        return data
    }

    static func decode(_ data: Data) throws -> SpatialGPX {
        guard data.count <= limit else { throw GPXError.limits }
        guard !data.isEmpty, !data.contains(0), let text = String(data: data, encoding: .utf8),
              text.range(of: #"<!\s*(DOCTYPE|ENTITY)\b"#, options: [.regularExpression, .caseInsensitive]) == nil else {
            throw GPXError.invalid
        }
        let reader = GPXReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = reader
        let ok = parser.parse()
        if let error = reader.failure { throw error }
        guard ok, parser.parserError == nil, reader.stack.isEmpty else { throw GPXError.invalid }
        guard reader.count > 0, reader.segments.allSatisfy({ !$0.isEmpty }) else { throw GPXError.empty }
        return SpatialGPX(segments: reader.segments, hasMetadata: reader.extra)
    }

    static func encode(_ segments: [[Coordinate]]) throws -> Data {
        guard !segments.isEmpty, segments.allSatisfy({ !$0.isEmpty }) else { throw GPXError.empty }
        guard segments.count <= 256, segments.reduce(0, { $0 + $1.count }) <= 10_000 else { throw GPXError.limits }
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx xmlns=\"\(namespace)\" version=\"1.1\" creator=\"AnyWay\">\n<trk>\n"
        let locale = Locale(identifier: "en_US_POSIX")
        for segment in segments {
            xml += "<trkseg>\n"
            for point in segment {
                guard point.isValid else { throw GPXError.invalid }
                xml += String(format: "<trkpt lat=\"%.10f\" lon=\"%.10f\"/>\n", locale: locale,
                              point.latitude, point.longitude)
            }
            xml += "</trkseg>\n"
        }
        return Data((xml + "</trk>\n</gpx>\n").utf8)
    }
}

private final class GPXReader: NSObject, XMLParserDelegate {
    var segments: [[Coordinate]] = []
    var stack: [String] = []
    var count = 0
    var extra = false
    var failure: GPXError?
    private var namespace = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attrs: [String: String] = [:]) {
        func reject(_ reason: GPXError) {
            if failure == nil { failure = reason }
            parser.abortParsing()
        }
        guard failure == nil else { return }
        let uri = namespaceURI ?? ""
        guard stack.count < 32 else { return reject(.limits) }
        if stack.isEmpty {
            guard name == "gpx", uri.isEmpty || uri == GPXCodec.namespace, (attrs["version"] ?? "1.1") == "1.1" else {
                return reject(.invalid)
            }
            namespace = uri
        }
        stack.append(uri == namespace ? name : "?")
        switch stack {
        case ["gpx", "rte"], ["gpx", "trk", "trkseg"]:
            guard segments.count < 256 else { return reject(.limits) }
            segments.append([])
        case ["gpx", "rte", "rtept"], ["gpx", "trk", "trkseg", "trkpt"]:
            count += 1
            guard count <= 10_000 else { return reject(.limits) }
            let numbers = ["lat", "lon"].compactMap { key -> Double? in
                guard let value = attrs[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      value.range(of: #"^[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)$"#, options: .regularExpression) != nil
                else { return nil }
                return Double(value)
            }
            guard numbers.count == 2, let point = try? Coordinate(latitude: numbers[0], longitude: numbers[1]) else {
                return reject(.invalid)
            }
            segments[segments.count - 1].append(point)
        case ["gpx"], ["gpx", "trk"]:
            break
        default:
            if ["trkpt", "rtept", "wpt"].contains(name) { return reject(.unsupported) }
            extra = true
        }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName qName: String?) {
        if !stack.isEmpty { stack.removeLast() }
    }
}

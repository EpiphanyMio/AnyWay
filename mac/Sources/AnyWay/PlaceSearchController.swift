import Combine
import Foundation
import MapKit

enum PlaceQuery {
    private static let decimal = #"[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][-+]?[0-9]+)?"#
    private static func matches(_ text: String, _ pattern: String) -> Bool {
        text.range(of: "^(?:\(pattern))$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func coordinate(_ query: String) throws -> Coordinate? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "，", with: ",")
        let parts = text.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parts.count == 2, parts.allSatisfy({ matches($0, decimal) }),
           let latitude = Double(parts[0]), let longitude = Double(parts[1]) {
            return try Coordinate(latitude: latitude, longitude: longitude)
        }
        let component = decimal + #"|[-+]?(?:nan|inf(?:inity)?)"#
        if (parts.count > 1 && (parts.contains { matches($0, component) } || parts.allSatisfy(\.isEmpty)))
            || (matches(text, #"[-+.,;；°0-9eE\s]+"#) && text.contains(where: \.isNumber))
            || matches(text, #"(?:lat(?:itude)?|纬度)\s*[:=].*"#) {
            throw RouteError.invalidCoordinate
        }
        return nil
    }
}

struct PlaceResult: Identifiable, Sendable {
    let id = UUID()
    let name: String
    let subtitle: String
    let coordinate: Coordinate

    init(name: String, subtitle: String, coordinate: Coordinate) {
        self.name = name
        self.subtitle = subtitle
        self.coordinate = coordinate
    }

    init?(mapItem: MKMapItem) {
        #if os(iOS)
        let location = mapItem.location.coordinate
        let address = mapItem.addressRepresentations?.fullAddress(includingRegion: false, singleLine: true)
            ?? mapItem.address?.fullAddress ?? ""
        #else
        let location = mapItem.placemark.coordinate
        let address = mapItem.placemark.title ?? ""
        #endif
        guard let coordinate = try? Coordinate(latitude: location.latitude, longitude: location.longitude) else { return nil }
        let category = mapItem.pointOfInterestCategory?.rawValue.replacingOccurrences(of: "MKPOICategory", with: "") ?? ""
        self.init(name: mapItem.name ?? L("未命名地点"), subtitle: [category, address].filter { !$0.isEmpty }.joined(separator: " · "),
                  coordinate: coordinate)
    }
}

@MainActor
final class PlaceSearchController: ObservableObject {
    typealias Lookup = @MainActor (String) async throws -> [PlaceResult]
    @Published var query = ""
    @Published private(set) var results: [PlaceResult] = []
    @Published private(set) var selected: PlaceResult?
    @Published private(set) var message = L("城市、地址、地标或 WGS-84 纬度, 经度")
    @Published private(set) var isSearching = false
    @Published private(set) var focusRevision = 0
    @Published private(set) var history: [String]

    private let defaults: UserDefaults
    private let lookup: Lookup
    private static let historyKey = "placeSearchHistory.v1"
    private var requestNumber = 0
    private var typingTask: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var historySelection: String?

    init(defaults: UserDefaults = .standard, lookup: Lookup? = nil) {
        self.defaults = defaults
        self.lookup = lookup ?? { text in
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.compactMap(PlaceResult.init(mapItem:))
        }
        history = SearchHistory(entries: defaults.stringArray(forKey: Self.historyKey) ?? []).entries
    }

    private func invalidate() {
        requestNumber += 1
        typingTask?.cancel()
        active?.cancel()
        isSearching = false
        results = []
        selected = nil
    }

    func queryChanged() {
        let fromHistory = historySelection == query
        historySelection = nil
        if fromHistory { return }
        invalidate()
        message = L("城市、地址、地标或 WGS-84 纬度, 经度")
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        typingTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            self?.search(recordHistory: false)
        }
    }

    @discardableResult
    func search(recordHistory: Bool = true) -> Task<Void, Never>? {
        invalidate()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            message = L("请输入地点或 WGS-84 纬度, 经度。")
            return nil
        }
        do {
            if let point = try PlaceQuery.coordinate(text) {
                if recordHistory { remember(text) }
                display([PlaceResult(name: text, subtitle: "WGS-84", coordinate: point)])
                return nil
            }
        } catch {
            message = L("坐标格式为 WGS-84 纬度, 经度。{0}", "\(error.localizedDescription)")
            return nil
        }
        if recordHistory { remember(text) }
        let request = requestNumber
        isSearching = true
        message = L("正在搜索“{0}”…", "\(text)")
        active = Task { [weak self, lookup] in
            do {
                let found = try await lookup(text)
                guard let self, request == self.requestNumber else { return }
                self.display(Array(found.prefix(8)))
            } catch {
                guard let self, request == self.requestNumber else { return }
                self.isSearching = false
                self.message = L("搜索失败：{0}", "\(error.localizedDescription)")
            }
        }
        return active
    }

    private func display(_ found: [PlaceResult]) {
        results = found
        selected = found.first
        if selected != nil { focusRevision += 1 }
        isSearching = false
        message = found.isEmpty ? L("没有找到匹配地点。") : L("找到 {0} 个地点。", "\(found.count)")
    }

    func select(_ result: PlaceResult) {
        remember(query)
        selected = result
        focusRevision += 1
        message = L("已选择“{0}”。", "\(result.name)")
    }

    func searchHistoryItem(_ item: String) {
        if query != item { historySelection = item }
        query = item
        search()
    }

    func rememberCurrentQuery() { remember(query) }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: Self.historyKey)
    }

    private func remember(_ text: String) {
        var updated = SearchHistory(entries: history)
        updated.record(text)
        history = updated.entries
        defaults.set(history, forKey: Self.historyKey)
    }
}

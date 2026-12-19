import SwiftUI

struct PlaceSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var search: PlaceSearchController
    let canSetPoint: Bool
    let canAppend: Bool
    let usePoint: (Coordinate) -> Void
    let append: (Coordinate) -> Void
    let focus: (Coordinate) -> Void

    private var listMotion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }

    var body: some View {
        NavigationStack {
            List {
                if let selected = search.selected {
                    Section {
                        Text(selected.name).font(.headline)
                            .contentTransition(.opacity)
                        if !selected.subtitle.isEmpty {
                            Text(selected.subtitle).font(.subheadline).foregroundStyle(.secondary)
                                .contentTransition(.opacity)
                        }
                        Button(L("在地图中查看"), systemImage: "map") {
                            search.rememberCurrentQuery()
                            focus(selected.coordinate)
                            dismiss()
                        }
                        Button(L("设为单点"), systemImage: "scope") {
                            search.rememberCurrentQuery()
                            usePoint(selected.coordinate)
                            dismiss()
                        }
                        .disabled(!canSetPoint)
                        Button(L("加入路线"), systemImage: "plus") {
                            search.rememberCurrentQuery()
                            append(selected.coordinate)
                            dismiss()
                        }
                        .disabled(!canAppend)
                    }
                }
                if !search.results.isEmpty {
                    Section(L("搜索结果")) {
                        ForEach(search.results) { result in
                            Button { search.select(result) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.name).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle)
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if search.isSearching || search.results.isEmpty {
                    HStack(spacing: 8) {
                        if search.isSearching { ProgressView() }
                        Text(search.message)
                            .foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                }
                if !search.history.isEmpty {
                    Section {
                        ForEach(search.history, id: \.self) { item in
                            Button(item, systemImage: "clock") { search.searchHistoryItem(item) }
                        }
                        Button(L("清除历史"), role: .destructive) { search.clearHistory() }
                    } header: { Text(L("最近搜索")) }
                }
            }
            .animation(listMotion, value: search.selected?.id)
            .animation(listMotion, value: search.results.map(\.id))
            .animation(listMotion, value: search.isSearching)
            .animation(listMotion, value: search.history)
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: L("地点或 WGS-84 纬度, 经度"))
            .onSubmit(of: .search) { search.search() }
            .onChange(of: search.query) { _, _ in search.queryChanged() }
            .navigationTitle(L("搜索地点"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
        }
    }
}

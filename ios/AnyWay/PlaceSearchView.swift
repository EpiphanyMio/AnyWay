import SwiftUI

struct PlaceSearchView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var search: PlaceSearchController
    let canSetPoint: Bool
    let canAppend: Bool
    let usePoint: (Coordinate) -> Void
    let append: (Coordinate) -> Void
    let focus: (Coordinate) -> Void

    var body: some View {
        NavigationStack {
            List {
                if let selected = search.selected {
                    Section {
                        Text(selected.name).font(.headline)
                        if !selected.subtitle.isEmpty {
                            Text(selected.subtitle).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Button("在地图中查看", systemImage: "map") {
                            search.rememberCurrentQuery()
                            focus(selected.coordinate)
                            dismiss()
                        }
                        Button("设为单点", systemImage: "scope") {
                            search.rememberCurrentQuery()
                            usePoint(selected.coordinate)
                            dismiss()
                        }
                        .disabled(!canSetPoint)
                        Button("加入路线", systemImage: "plus") {
                            search.rememberCurrentQuery()
                            append(selected.coordinate)
                            dismiss()
                        }
                        .disabled(!canAppend)
                    }
                }
                if !search.results.isEmpty {
                    Section("搜索结果") {
                        ForEach(search.results) { result in
                            Button { search.select(result) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(result.name).foregroundStyle(.primary)
                                    if result.isSchool || result.isSportsGround || !result.subtitle.isEmpty {
                                        Text(result.isSchool ? "学校" : result.isSportsGround ? "运动场地" : result.subtitle)
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                if search.isSearching || search.results.isEmpty {
                    HStack {
                        if search.isSearching { ProgressView() }
                        Text(search.message).foregroundStyle(.secondary)
                    }
                }
                if !search.history.isEmpty {
                    Section {
                        ForEach(search.history, id: \.self) { item in
                            Button(item, systemImage: "clock") { search.searchHistoryItem(item) }
                        }
                        Button("清除历史", role: .destructive) { search.clearHistory() }
                    } header: { Text("最近搜索") }
                }
            }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "地点、学校或运动场地")
            .onSubmit(of: .search) { search.search() }
            .onChange(of: search.query) { _, _ in search.queryChanged() }
            .navigationTitle("搜索地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

import SwiftUI

extension ReleaseNotes {
    static func loadIOS(currentVersion: String) -> ReleaseNotes? {
        struct BundleNotes: Decodable {
            let version: String
            let ios: Notes
        }
        struct Notes: Decodable {
            let highlights: [String]
            let fixes: [String]
        }
        guard let url = Bundle.main.url(forResource: "RELEASE_NOTES", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode(BundleNotes.self, from: data),
              notes.version == currentVersion else { return nil }
        return ReleaseNotes(version: notes.version, highlights: notes.ios.highlights, fixes: notes.ios.fixes)
    }
}

struct ReleaseNotesView: View {
    @Environment(\.dismiss) private var dismiss
    let version: String

    var body: some View {
        NavigationStack {
            List {
                if let notes = ReleaseNotes.loadIOS(currentVersion: version) {
                    if !notes.highlights.isEmpty {
                        Section(L("重大更新")) {
                            ForEach(notes.highlights, id: \.self) { Text($0) }
                        }
                    }
                    if !notes.fixes.isEmpty {
                        Section(L("问题修复")) {
                            ForEach(notes.fixes, id: \.self) { Text($0) }
                        }
                    }
                }
            }
            .navigationTitle("AnyWay \(version)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
        }
    }
}

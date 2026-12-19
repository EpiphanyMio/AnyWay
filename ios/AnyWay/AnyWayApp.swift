import SwiftUI

@main
struct AnyWayApp: App {
    var body: some Scene {
        WindowGroup { WorkbenchView().environment(\.locale, AppLanguage.locale) }
    }
}

import SwiftUI

@main
struct DuckCastApp: App {
    @StateObject private var store = RecentConnectionsStore()
    @StateObject private var session = DuckCastSession()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(session)
        }
    }
}

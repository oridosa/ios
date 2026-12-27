import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var session: DuckCastSession
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if session.connection != nil {
                PlayerScreen()
            } else {
                HomeView()
            }
        }
        .animation(.easeInOut(duration: 0.2), value: session.connection?.id)
        .onAppear {
            session.refreshExternalDisplay()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                session.refreshExternalDisplay()
                UIApplication.shared.isIdleTimerDisabled = (session.connection != nil && session.status.isConnected)
            }
        }
    }
}

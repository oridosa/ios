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
            // v0.3.2 — 키보드가 올라와 있을 때 입력 칸 바깥을 탭하면 바로 내린다.
            KeyboardDismisser.shared.install()
            // v0.3.4 (#787) — 키체인에 남은 밖 주소 세션이 있으면 바로 다시 붙는다.
            session.restoreOutsideIfNeeded()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                session.refreshExternalDisplay()
                UIApplication.shared.isIdleTimerDisabled = (session.connection != nil && session.status.isConnected)
                KeyboardDismisser.shared.install()
            }
        }
    }
}

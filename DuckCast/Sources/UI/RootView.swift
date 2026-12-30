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
            if phase == .background {
                // v0.3.9 · 클로드 #842 — 복귀 때 소켓을 새로 열면 `why=back` 으로 알린다.
                session.handleAppBackground()
            }
            if phase == .active {
                session.refreshExternalDisplay()
                // v0.3.8 · 클로드 #837-4 — 재연결 중에 앱으로 돌아와도 화면이 안 꺼지게 한다(이어진 뒤 didOpen 이 다시 막는다).
                UIApplication.shared.isIdleTimerDisabled = (session.connection != nil)
                KeyboardDismisser.shared.install()
                session.handleAppActive()
            }
        }
    }
}

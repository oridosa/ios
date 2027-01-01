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
        // v0.3.12 빌드 22 — iOS 27 외부 디스플레이 씬(`UISceneAccessory`) 등록을 맡는 숨은 호스트.
        .background(
            ExternalSceneAccessoryHost(manager: session.externalDisplay)
                .frame(width: 1, height: 1)
                .opacity(0.02)
                .allowsHitTesting(false)
        )
        .animation(.easeInOut(duration: 0.2), value: session.connection?.id)
        // v0.3.13 빌드 25/26 — 연결이 없을 때(홈 화면)도 안내 토스트를 보여 준다.
        // (예: [중지 후 시스템 종료] 뒤 PC 가 꺼져 연결이 끝날 때 → 세션을 정리해 홈으로 돌아간 뒤 "PC가 꺼져 연결이 끝났어요")
        // 연결 중에는 PlayerScreen 이 자기 위치(상단 바 아래)에 뜨게 하므로 여기서는 띄우지 않는다.
        .overlay(alignment: .top) {
            if session.connection == nil, let notice = session.notice {
                NoticeToast(text: notice)
                    .padding(.top, 8)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: session.notice)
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

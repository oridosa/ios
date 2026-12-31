import SwiftUI
import UIKit

/// 영상 화면 + 도구.
/// - 아이패드: 왼쪽 영상 + 오른쪽(우측) 접고 펼 수 있는 사이드바
/// - 아이폰: 영상 위 플로팅 버튼 + 도구 시트
///
/// v0.3.4
/// - 왼쪽 위에 **숨김 메뉴**(`새로고침 · 제어모드 · 마우스패드 · 잠금모드 · 대기모드 · 연결끊기`) 하나만 둔다.
///   예전에는 이 버튼들이 화면·사이드바에 흩어져 있었다(#14·#16·#17).
/// - 글자 입력 바는 화면 **아래 가운데**에 뜬다. PC 입력칸을 누르면(`typing:true`) 키보드는 안 올리고
///   그 칸에 적혀 있던 글을 채운 입력바만 띄운다(블루투스 키보드가 붙어 있으면 바로 쳐진다).
struct PlayerScreen: View {
    @EnvironmentObject var session: DuckCastSession
    @Environment(\.scenePhase) private var scenePhase

    @State private var sidebarOpen = true
    @State private var showTools = false
    /// v0.3.4 — 아래 가운데 글자 입력 바가 보이는지, 그 입력칸이 첫 응답자(키보드 연결)인지.
    @State private var inputBarVisible = false
    @State private var keyboardFocused = false
    /// 자동으로 띄운 입력바인지(PC 가 글 쓰는 곳을 눌렀다고 알려 줄 때).
    @State private var keyboardAuto = false
    /// v0.3.12 빌드 21 — PC 화면에서 제어 모드가 켜져 있는 동안 블루투스 키보드 입력을 늘 받는 숨은 입력칸.
    @State private var backgroundKeyText = ""
    /// v0.3.12 빌드 21 — 앱이 다시 앞으로 나올 때 +1 → 숨은 입력칸이 첫 응답자를 다시 잡는다.
    @State private var keyRegrabTick = 0
    /// v0.3.5 (#801-5) — 밖 주소일 때 [연결 끊기] 확인 알림.
    @State private var showOutsideDisconnectConfirm = false
    /// v0.3.9 — 영상 플레이어 하단 컨트롤 바 보임/숨김. 하단바가 숨으면 접힌 사이드바의 [도구 열기] 도 같이 숨는다.
    @State private var mediaBarsVisible = true

    private var usesPadSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// v0.3.9 — 왼쪽 위 `≡ 메뉴` 버튼 폭(제어 표시·마우스패드 표시가 붙으면 넓어진다).
    private var topMenuWidth: CGFloat {
        48 + (session.controlEnabled ? 13 : 0) + (session.touchpadMode ? 18 : 0)
    }

    /// v0.3.9 — 영상 플레이어 제목 캡슐이 `≡ 메뉴` 와 겹치지 않도록 비워 둘 왼쪽 여백(메뉴 폭 + 14pt 간격).
    private var mediaHeaderLeading: CGFloat {
        12 + topMenuWidth + 14
    }

    /// v0.3.12 빌드 21 — 숨은 하드웨어 키 수신 칸이 지금 첫 응답자여야 하는지.
    /// - 제어 모드가 켜져 있으면 입력바가 닫혀 있어도, 입력바가 떠 있어도(그 입력칸이 포커스를 못 잡았을 때)
    ///   블루투스 키보드로 친 키가 PC로 가게 한다.
    /// - 입력바 입력칸이 포커스를 잡았을 때·잠금모드·링크 영상 재생 중에는 물러난다.
    private var wantsBackgroundKeyFocus: Bool {
        guard session.controlEnabled, !session.uiLocked, !session.mediaActive else { return false }
        if session.pcState.mode == "media" { return false }
        if inputBarVisible && keyboardFocused { return false }
        return true
    }

    /// 숨은 키 수신 칸에 넘기는 포커스 바인딩(값은 위 계산식을 그대로 읽고, 쓰기는 하지 않는다).
    private var backgroundKeyFocusBinding: Binding<Bool> {
        Binding(get: { self.wantsBackgroundKeyFocus }, set: { _ in })
    }

    /// v0.3.9 — 아이폰 위쪽 안전 영역(노치·다이나믹 아일랜드).
    private var topSafeInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?.safeAreaInsets.top ?? 0
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if usesPadSidebar {
                    padLayout(width: geometry.size.width)
                } else {
                    phoneLayout
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            // v0.3.12 빌드 21 — PC 화면에서 제어 모드가 켜져 있는 동안 하드웨어(블루투스) 키보드 입력을
            // 늘 받아 PC로 보내는 숨은 입력칸. 화면에는 보이지 않고 가상키보드도 올리지 않는다.
            .background(
                SystemKeyboardField(session: session, focused: backgroundKeyFocusBinding,
                                    text: $backgroundKeyText, placeholder: "",
                                    backgroundKeyCatcher: true, regrabTick: keyRegrabTick)
                    .frame(width: 1, height: 1)
                    .opacity(0.02)
                    .allowsHitTesting(false)
            )
            // v0.3.3 — 잠금모드 동안에는 아래 UI·영상 표면이 어떤 터치도 받지 않는다.
            .allowsHitTesting(!session.uiLocked)
            // v0.3.4 — 글자 입력 바는 화면 아래 가운데.
            .overlay(alignment: .bottom) {
                if inputBarVisible {
                    KeyboardInputBar(session: session, fieldFocused: $keyboardFocused,
                                     forceVirtualKeyboardOff: keyboardAuto && !keyboardFocused,
                                     regrabTick: keyRegrabTick,
                                     onClose: { closeInputBar() })
                        .frame(maxWidth: usesPadSidebar ? 520 : .infinity)
                        .padding(.horizontal, 12)
                        .padding(.bottom, usesPadSidebar ? 14 : 84)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { noticeOverlay }
        // v0.3.3 — 잠금모드: 화면 구석에 작은 자물쇠를 띄우고, 옆으로 밀어야 풀린다.
        .overlay {
            if session.uiLocked {
                LockShieldView(onUnlock: { session.unlockScreen() })
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.refreshExternalDisplay()
        }
        .onChange(of: scenePhase) { phase in
            // v0.3.8 · 클로드 #837-4 — 다시 연결 중에 앱으로 돌아와도 화면이 안 꺼지게(이어지면 didOpen 이 다시 막는다).
            if phase == .active {
                if session.connection != nil {
                    UIApplication.shared.isIdleTimerDisabled = true
                }
                // v0.3.12 빌드 21 — 다른 앱·잠금화면·주소창에 다녀와도 하드웨어 키보드 포커스를 다시 잡는다.
                keyRegrabTick += 1
            }
        }
        .onReceive(session.$autoKeyboardShowTick) { _ in
            // PC 커서가 글 쓰는 곳(IDC_IBEAM)이라 {"typing": true} 가 왔다 —
            // v0.3.4 · PC v0.10.3 — 키보드는 자동으로 올리지 않고, 아래 가운데 입력바에 적혀 있던 글을 채워 띄운다.
            // v0.3.10 — 입력칸을 누를 때마다 사용자가 접어 둔 도구상자(사이드바)를 자동으로 다시 펴지 않는다.
            // (테두리 탭으로 접어 둔 사이드바가 글자 칸 탭·키보드 신호 때문에 튀어나오던 문제. 입력바만 띄운다.)
            guard session.controlEnabled else { return }
            keyboardAuto = true
            withAnimation(.easeInOut(duration: 0.15)) { inputBarVisible = true }
            // 블루투스 키보드가 붙어 있거나 가상키보드를 꺼 두었을 때만 입력칸에 포커스를 준다(하드웨어 키 입력용).
            keyboardFocused = session.suppressVirtualKeyboard
        }
        .onReceive(session.$sidebarCollapseTick) { _ in
            // v0.3.9 — 아이패드: 레터박스 검은 여백 탭 · 제어 꺼짐 상태의 화면 탭 → 도구 사이드바를 접는다.
            guard usesPadSidebar, sidebarOpen, !session.uiLocked else { return }
            withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = false }
        }
        .onReceive(session.$autoKeyboardHideTick) { _ in
            // 글 쓰는 곳을 벗어났다 — 자동으로 띄운 입력바일 때만 닫는다.
            if keyboardAuto {
                keyboardAuto = false
                withAnimation(.easeInOut(duration: 0.15)) { inputBarVisible = false }
                keyboardFocused = false
            }
        }
        .onChange(of: session.hardwareKeyboardConnected) { connected in
            // 입력바가 떠 있을 때 블루투스 키보드가 붙으면 바로 하드웨어 키를 받게 한다.
            if connected && inputBarVisible && !session.uiLocked {
                keyboardFocused = true
            }
        }
        // v0.3.5 (#801-5) — 밖 주소는 끊으면 PC 앞에서 새 코드를 열어야 다시 들어온다. 한 번 묻고 끊는다.
        .alert("밖 연결 끊기", isPresented: $showOutsideDisconnectConfirm) {
            Button("끊기", role: .destructive) {
                closeInputBar()
                session.disconnect()
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("끊으면 PC에서 새 코드를 열어야 다시 들어올 수 있어요.")
        }
    }

    // MARK: - 입력바 · 잠금 · 메뉴

    private func toggleInputBar() {
        if inputBarVisible {
            closeInputBar()
            return
        }
        keyboardAuto = false
        session.clearTypingPrefill()
        withAnimation(.easeInOut(duration: 0.15)) { inputBarVisible = true }
        keyboardFocused = true
    }

    private func closeInputBar() {
        keyboardAuto = false
        withAnimation(.easeInOut(duration: 0.15)) { inputBarVisible = false }
        keyboardFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func lockNow() {
        closeInputBar()
        if showTools { showTools = false }
        session.lockScreen()
    }

    /// v0.3.4 — 왼쪽 위 숨김 메뉴. 평소에는 작은 메뉴 버튼 하나만 보이고, 누르면 목록이 뜬다.
    private var topMenu: some View {
        Menu {
            Button {
                session.refreshAll()
            } label: {
                Label("새로고침", systemImage: "arrow.clockwise")
            }
            Button {
                session.requestControl(on: !session.controlEnabled)
            } label: {
                Label(session.controlEnabled ? "제어 모드 끄기" : "제어 모드 켜기",
                      systemImage: session.controlEnabled ? "hand.tap.fill" : "hand.tap")
            }
            Button {
                session.touchpadMode.toggle()
            } label: {
                Label(session.touchpadMode ? "마우스 패드 끄기" : "마우스 패드 켜기",
                      systemImage: "cursorarrow")
            }
            // v0.3.12 · PC v0.10.10 (클로드 #867 규격 가) — 마우스 휠 클릭(가운데 단추).
            if session.touchpadMode {
                Button {
                    session.middleClick(x: Double(session.cursorPoint.x), y: Double(session.cursorPoint.y))
                } label: {
                    Label("휠 클릭 (가운데 단추)", systemImage: "cursorarrow.rays")
                }
            }
            Button {
                lockNow()
            } label: {
                Label("잠금모드", systemImage: "lock.fill")
            }
            // v0.3.6 · PC v0.10.4 (#807-5) — 대기모드 → 절전모드(PC 화면 어두워짐).
            // 구버전 PC(`/state.api.power != 1`)는 기존 대기모드(goResting)로 폴백한다.
            Button {
                closeInputBar()
                session.togglePowerSleeping()
            } label: {
                Label(session.pcState.sleeping ? "절전 해제 (PC 화면 어두워짐)" : "절전모드",
                      systemImage: session.pcState.sleeping ? "sun.max.fill" : "moon.zzz.fill")
            }
            Divider()
            Button(role: .destructive) {
                closeInputBar()
                // v0.3.5 (#801-5) — 밖 주소는 끊기 전에 한 번 묻는다.
                if session.connection?.isOutside == true {
                    showOutsideDisconnectConfirm = true
                } else {
                    session.disconnect()
                }
            } label: {
                Label("연결 끊기", systemImage: "xmark.circle")
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 17, weight: .semibold))
                if session.controlEnabled {
                    Circle().fill(Color.green).frame(width: 7, height: 7)
                }
                if session.touchpadMode {
                    Image(systemName: "cursorarrow")
                        .font(.caption2.weight(.semibold))
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Capsule().fill(Color.black.opacity(0.55)))
            .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1))
        }
        .accessibilityLabel("메뉴")
    }

    // MARK: - 알림 문구

    private var noticeOverlay: some View {
        Group {
            if let notice = session.notice {
                NoticeToast(text: notice)
                    .padding(.top, usesPadSidebar ? 10 : 58)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: session.notice)
    }

    // MARK: - 아이패드: 우측 사이드바

    private func padLayout(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            VideoArea(showsTrackpadButtons: true,
                      mediaHeaderLeading: mediaHeaderLeading,
                      mediaHeaderTop: 0,
                      mediaKeyboardEnabled: !inputBarVisible,
                      mediaBarsVisible: $mediaBarsVisible)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    topMenu.padding(12)
                }

            if sidebarOpen {
                Divider()
                ControlPanelView(inputBarVisible: $inputBarVisible,
                                 onKeyboardButton: { toggleInputBar() },
                                 onCollapse: {
                                     withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = false }
                                 })
                .frame(width: min(360, max(300, width * 0.36)))
                .background(Color(.secondarySystemBackground))
                .transition(.move(edge: .trailing))
            }
        }
        .overlay(alignment: .topTrailing) {
            if !sidebarOpen {
                // v0.3.9 — 영상 재생 중에는 하단 컨트롤 바가 숨을 때 [도구 열기] 도 같이 숨고,
                // 하단바가 뜨 있을 때는 그 오른쪽 줄(AirPlay·가리기)과 같은 높이에 가지런히 선다.
                if !session.mediaActive || mediaBarsVisible {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = true }
                    } label: {
                        Label("도구 열기", systemImage: "chevron.left")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, session.mediaActive ? 10 : 20)
                    .padding(.trailing, 12)
                }
            }
        }
    }

    // MARK: - 아이폰: 플로팅 + 시트

    private var phoneLayout: some View {
        ZStack {
            VideoArea(showsTrackpadButtons: false,
                      mediaHeaderLeading: mediaHeaderLeading,
                      mediaHeaderTop: topSafeInset + 52,
                      mediaKeyboardEnabled: !inputBarVisible,
                      mediaBarsVisible: $mediaBarsVisible)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                phoneTopBar
                Spacer(minLength: 0)
                phoneBottomBar
            }
        }
        .sheet(isPresented: $showTools, onDismiss: { }) {
            NavigationStack {
                ControlPanelView(inputBarVisible: $inputBarVisible,
                                 onKeyboardButton: {
                                     showTools = false
                                     DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                         toggleInputBar()
                                     }
                                 })
                    .background(Color(.secondarySystemBackground))
                    .navigationTitle("덕캐스트 도구")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("닫기") { showTools = false }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var phoneTopBar: some View {
        HStack(spacing: 8) {
            topMenu
            Spacer(minLength: 0)
            if session.status.isConnected {
                Text(session.status.text)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var phoneBottomBar: some View {
        VStack(spacing: 8) {
            if session.touchpadMode {
                TrackpadClickButtons()
            }
            HStack(spacing: 8) {
                if !session.touchpadMode {
                    FloatingIconButton(systemName: "cursorarrow.click",
                                       label: session.rightClickMode ? "우클릭 ON" : "우클릭",
                                       active: session.rightClickMode) {
                        session.rightClickMode.toggle()
                    }
                }
                Spacer(minLength: 0)
                FloatingIconButton(systemName: "slider.horizontal.3", label: "도구", active: showTools) {
                    showTools = true
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Color.black.opacity(0.0), Color.black.opacity(0.6)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
        )
    }
}

/// 네이티브 영상 표면 + 연결 상태 표시.
struct VideoArea: View {
    @EnvironmentObject var session: DuckCastSession
    var showsTrackpadButtons: Bool = false
    /// v0.3.9 — 영상 플레이어 제목 줄이 비워 둘 왼쪽·위 여백(≡ 메뉴·상태 막대 자리).
    var mediaHeaderLeading: CGFloat = 86
    var mediaHeaderTop: CGFloat = 0
    /// v0.3.9 — 글자 입력 바가 떠 있으면 영상 단축키를 잡지 않는다.
    var mediaKeyboardEnabled: Bool = true
    /// v0.3.9 — 하단 컨트롤 바 보임/숨김(PlayerScreen 의 [도구 열기] 도 이 값을 본다).
    @Binding var mediaBarsVisible: Bool

    var body: some View {
        ZStack {
            Color.black
            VideoSurfaceView(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if session.externalDisplayConnected {
                ExternalDisplayHint()
            }
            statusOverlay
            if session.pcState.sleeping && session.status.isConnected {
                // v0.3.6 · PC v0.10.4 (#807-5) — PC 화면이 절전모드로 어두워진 상태.
                SleepingBanner()
            } else if session.pcState.resting && session.status.isConnected {
                RestingBanner()
            }
            if session.zoomScale > 1.01 {
                zoomBadge
            }
            if showsTrackpadButtons && session.touchpadMode {
                VStack {
                    Spacer()
                    TrackpadClickButtons()
                        .padding(.bottom, 14)
                }
            }
            if session.mediaActive {
                MediaPlayerOverlay(controller: session.mediaPlayer,
                                   headerLeading: mediaHeaderLeading,
                                   headerTop: mediaHeaderTop,
                                   keyboardEnabled: mediaKeyboardEnabled,
                                   barsVisible: $mediaBarsVisible)
                    .transition(.opacity)
            }
        }
    }

    private var zoomBadge: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                Button {
                    session.resetZoom()
                } label: {
                    Text(String(format: "%.1f× · 1배로", session.zoomScale))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.black.opacity(0.6)))
                        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .padding(12)
            }
        }
    }

    @ViewBuilder
    private var statusOverlay: some View {
        switch session.status {
        case .connecting:
            LoadingOverlay(text: "PC에 연결하는 중…")
        case .reconnecting(let attempt):
            LoadingOverlay(text: "다시 연결하는 중… (\(attempt))")
        case .failed(let message):
            FailureOverlay(message: message, onRetry: { session.retry() },
                           // v0.3.5 (#801-5) — 실패 화면의 돌아가기는 키체인의 밖 token 을 남겨 둔다.
                           onBack: { session.disconnect(clearOutsideSession: false) })
        case .idle, .connected:
            EmptyView()
        }
    }
}

/// 외부 TV 로 영상을 보내는 동안 아이패드 화면에 띄우는 안내(터치는 뒤 표면으로 전달).
private struct ExternalDisplayHint: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "tv")
                .font(.system(size: 30, weight: .semibold))
            Text("TV로 보내는 중")
                .font(.subheadline.weight(.semibold))
            Text("이 화면을 마우스 패드처럼 써 주세요")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.8))
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.55)))
        .allowsHitTesting(false)
    }
}

/// v0.3.3 — 잠금모드 막. 화면 전체를 덮어 영상 터치·사이드바·버튼을 모두 막고,
/// 화면 구석의 작은 자물쇠를 옆 방향으로 밀어야(±70pt) 풀린다.
struct LockShieldView: View {
    let onUnlock: () -> Void
    @State private var dragOffset: CGFloat = 0
    private let unlockDistance: CGFloat = 70

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            // 뒤로 터치가 새지 않게 화면 전체를 덮고 모든 터치를 잡는다.
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { _ in }
                        .onEnded { _ in }
                )

            VStack(alignment: .trailing, spacing: 8) {
                Text("🔒 잠금 중 · 자물쇠를 옆으로 밀어 해제")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.black.opacity(0.6)))

                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.5))
                    ZStack {
                        Capsule()
                            .fill(Color.black.opacity(0.6))
                            .frame(width: 104, height: 48)
                            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                        HStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Image(systemName: "lock.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .background(Circle().fill(Color.blue.opacity(0.9)))
                                .offset(x: dragOffset)
                        }
                        .frame(width: 104, height: 48)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            dragOffset = value.translation.width
                        }
                        .onEnded { value in
                            if abs(value.translation.width) >= unlockDistance {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                dragOffset = 0
                                onUnlock()
                            } else {
                                withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                                    dragOffset = 0
                                }
                            }
                        }
                )
            }
            .padding(18)
        }
    }
}

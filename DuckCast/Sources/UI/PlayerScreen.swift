import SwiftUI
import UIKit
import Combine

/// 영상 화면 + 도구.
///
/// v0.3.13 (빌드 23) — **2번 미니멀 엣지 바(다크 모노크롬)** 개편:
/// - 아이패드: 위·아래 검은 여백에 **커스텀 단축모음 바**(상단: 상태 + 커스텀 단축 버튼 + 도구창 토글,
///   하단: 3그룹 단축 버튼 + `편집`). 왼쪽 위 `≡` 메뉴에 `단축모음 꺼내기/숨기기`·`키보드 열기`.
/// - **PC 화면 100% 가로 폭 유지**: 도구창(`덕캐스트 도구`)을 열어도 영상 레이아웃이 줄거나 밀리지 않고,
///   오른쪽에 **반투명 블러 오버레이**(`.ultraThinMaterial` + 어두운 틴트)로 뜬다.
/// - 아이폰: 예전처럼 영상 위 플로팅 버튼 + 도구 시트.
/// - 글자 입력 바는 화면 아래 가운데(블루투스 키보드가 붙어 있으면 가상키보드는 자동으로 꺼진다).
struct PlayerScreen: View {
    @EnvironmentObject var session: DuckCastSession
    @Environment(\.scenePhase) private var scenePhase

    /// v0.3.13 — 상·하단 커스텀 단축모음 바 구성(UserDefaults 저장).
    @StateObject private var barStore = ShortcutBarStore()
    /// v0.3.13 — 하단 바 `편집` 시트.
    @State private var showBarEditor = false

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
    /// v0.3.13 빌드 25 — `≡` 메뉴 [중지 후 시스템 종료] 확인 팝업.
    @State private var showShutdownConfirm = false
    /// v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 카운트다운 배너를 1초마다 다시 그리기 위한 현재 시각.
    @State private var shutdownNow = Date()
    private let shutdownTicker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    /// v0.3.13 빌드 25 — 링크 재생 중 재생 컨트롤(하단 재생바)이 자동으로 숨겨지면
    /// 상단의 영상 이름(MediaPlayerOverlay 제목 캡슐)과 왼쪽 위 `≡` 메뉴(상단 바)도 함께 숨긴다.
    /// v0.3.14 — 아이패드 상·하단 커스텀 `단축모음 바`도 같은 값으로 함께 숨고, 화면을 탭하면 함께 돌아온다.
    /// 화면을 탭해 재생바가 다시 보이면 같은 값이 풀려 위·아래가 함께 돌아온다.
    private var hidesPlaybackChrome: Bool {
        session.mediaActive && !mediaBarsVisible
    }

    /// 숨은 상단 막대(또는 그 자리)를 탭했을 때 위·아래 재생 컨트롤을 다시 보여 준다.
    /// (MediaPlayerOverlay 가 barsVisible 변화를 보고 자동 숨김을 다시 건다.)
    private func revealMediaBars() {
        withAnimation(.easeInOut(duration: 0.18)) { mediaBarsVisible = true }
    }

    private var usesPadSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// v0.3.13 — 왼쪽 위 `≡` 메뉴 버튼 폭(40pt 아이콘 버튼).
    private var topMenuWidth: CGFloat { 40 }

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

    /// v0.3.14 빌드 29 — 아이패드 아래쪽 안전 영역(홈 인디케이터). 영상 가득 채우기에서 오버레이 여백에 쓴다.
    private var bottomSafeInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })?.safeAreaInsets.bottom ?? 0
    }

    /// v0.3.14 빌드 29 — 아이패드 상·하단 단축모음 바 높이(겹침 여백 계산에 쓴다).
    /// 상단: 버튼 38 + 위아래 8+8 = 54 (안전 영역 위에 내려 앉은 불투명 바 그대로).
    private var padTopBarHeight: CGFloat { 54 }
    /// v0.3.14 빌드 30 — 하단 단축모음 바: 버튼 38 + 위 6 + 맨 아래 여백 14(홈 인디케이터와 겹치지 않는 최소 여백) = 58.
    /// 불투명 밑판(`DuckTheme.bar`)·박스 테두리를 없애고 버튼 캡슐만 화면 맨 아래로 내렸다.
    private let padBottomBarTopPadding: CGFloat = 6
    private let padBottomBarBottomGap: CGFloat = 14
    private var padBottomBarHeight: CGFloat { padBottomBarTopPadding + 38 + padBottomBarBottomGap }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if usesPadSidebar {
                    padLayout(width: geometry.size.width, height: geometry.size.height)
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
                        .padding(.bottom, inputBarBottomPadding)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .background(DuckTheme.screen.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // v0.3.13 — 하단 바 `편집` 시트(상단 바 / 하단 바에 넣기 · 빼기 · 순서 변경).
        .sheet(isPresented: $showBarEditor) {
            ShortcutEditorSheet(store: barStore)
        }
        // v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 카운트다운 배너(연결을 둔 채 `/state.shutdown.left > 0` 동안).
        .overlay(alignment: .top) { shutdownBannerOverlay }
        .overlay(alignment: .top) { noticeOverlay }
        // v0.3.3 — 잠금모드: 화면 구석에 작은 자물쇠를 띄우고, 옆으로 밀어야 풀린다.
        .overlay {
            if session.uiLocked {
                LockShieldView(onUnlock: { session.unlockScreen() })
            }
        }
        // v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 잠시 멈추면(`paused`) 대기 막을 띄운다.
        // 로그아웃·연결 끊김이 아니라 재개를 기다리는 표시다 — 재개되면 저절로 사라진다.
        .overlay {
            if session.pcPaused && session.status.isConnected {
                PausedShieldView(onDisconnect: {
                    closeInputBar()
                    session.disconnect()
                })
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: session.pcPaused)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            session.refreshExternalDisplay()
        }
        .onReceive(shutdownTicker) { date in
            // v0.3.13 빌드 26 — PC 끄기 카운트다운 배너(“N초 뒤 PC를 꺼요”)를 1초마다 줄여 그린다.
            shutdownNow = date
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
            guard session.controlEnabled else { return }
            keyboardAuto = true
            withAnimation(.easeInOut(duration: 0.15)) { inputBarVisible = true }
            // 블루투스 키보드가 붙어 있으면 입력칸에 포커스를 준다(하드웨어 키 입력용 · 가상키보드는 자동으로 꺼짐).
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
        .onReceive(session.$toolCardRequestTick.dropFirst()) { _ in
            // v0.3.13 — 단축바의 카드 바로가기(클립보드·재생목록·파일·외부 연결·창 선택) → 도구창을 펼친다.
            guard usesPadSidebar, !session.uiLocked else { return }
            if !sidebarOpen { withAnimation(.easeInOut(duration: 0.18)) { sidebarOpen = true } }
        }
        .onChange(of: session.hardwareKeyboardConnected) { connected in
            // 입력바가 떠 있을 때 블루투스 키보드가 붙으면 바로 하드웨어 키를 받게 한다.
            if connected && inputBarVisible && !session.uiLocked {
                keyboardFocused = true
            }
        }
        // v0.3.5 (#801-5) — 밖 주소는 끊으면 PC 앞에서 새 코드를 열어야 다시 들어온다. 한 번 묻고 끊는다.
        .alert("외부 연결 끊기", isPresented: $showOutsideDisconnectConfirm) {
            Button("끊기", role: .destructive) {
                closeInputBar()
                session.disconnect()
            }
            Button("취소", role: .cancel) {}
        } message: {
            Text("끊으면 PC에서 새 코드를 열어야 다시 들어올 수 있어요.")
        }
        // v0.3.13 빌드 25 — `≡` 메뉴 [중지 후 시스템 종료] 확인(실수 방지).
        // v0.3.13 빌드 26 · 클로드 #890 — 10초를 세는 동안 [취소]할 수 있고, 저장 안 한 프로그램이 있으면
        // 윈도우가 종료를 잠깐 붙잡고 기다릴 수 있다는 한 줄을 더했다.
        .alert("송출을 중지하고 PC를 종료할까요?", isPresented: $showShutdownConfirm) {
            Button("취소", role: .cancel) {}
            Button("시스템 종료", role: .destructive) {
                closeInputBar()
                session.shutdownPC()
            }
        } message: {
            Text("PC 덕캐스트 송출을 멈추고 10초 뒤 PC 전원이 꺼져요.\n저장 안 한 프로그램이 있으면 PC가 안 꺼지고 기다릴 수 있어요.\n그동안 화면 위의 [취소]로 그만둘 수 있어요.")
        }
    }

    /// v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 남은 초(화면에서 1초마다 센다). 0 이면 배너를 숨긴다.
    private var shutdownRemaining: Int {
        session.shutdownRemaining(now: shutdownNow)
    }

    /// 화면 위쪽 가운데에 눈에 띄게 띄우는 PC 끄기 카운트다운 배너(“N초 뒤 PC를 꺼요” + [취소]).
    @ViewBuilder
    private var shutdownBannerOverlay: some View {
        if shutdownRemaining > 0 {
            ShutdownCountdownBanner(seconds: shutdownRemaining, busy: session.shutdownBusy) {
                session.cancelShutdown()
            }
            .padding(.top, usesPadSidebar ? (barStore.visible ? 66 : 64) : (topSafeInset + 52))
            .padding(.horizontal, 16)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// 입력 바가 하단 단축모음 바(또는 아이폰 플로팅 버튼) 위에 뜨도록 비워 둘 아래 여백.
    private var inputBarBottomPadding: CGFloat {
        if usesPadSidebar {
            // v0.3.14 빌드 30 — 하단 단축모음 바가 화면 맨 아래(안전 영역 안)로 내려가서 입력바는 안전 영역 맨 아래에 바로 붙인다.
            return barStore.visible ? 4 : 14
        }
        return 84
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

    /// v0.3.13 — 왼쪽 위 `≡` 메뉴. 맨 위에 `단축모음 꺼내기/숨기기`·`키보드 열기` 를 두고 기존 항목 유지.
    private var topMenu: some View {
        Menu {
            if usesPadSidebar {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { barStore.toggleVisible() }
                } label: {
                    Label(barStore.visible ? "단축모음 숨기기" : "단축모음 꺼내기",
                          systemImage: barStore.visible ? "rectangle.bottomthird.inset.filled" : "rectangle.bottomthird.inset.filled")
                }
            }
            Button {
                toggleInputBar()
            } label: {
                Label(inputBarVisible ? "키보드 닫기" : "키보드 열기", systemImage: "keyboard")
            }
            Divider()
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
                session.toggleTouchpadMode()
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
            Button {
                closeInputBar()
                session.disconnect(requestScan: true)
            } label: {
                Label("QR 다시 찍기", systemImage: "qrcode.viewfinder")
            }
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
            // v0.3.13 빌드 25 — 맨 아래: 송출을 중지하고 PC를 종료한다(실수 방지 위해 메뉴 전용 · 단축모음 후보 아님).
            Divider()
            shutdownMenuItems
        } label: {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DuckTheme.text)
                .frame(width: 40, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DuckTheme.control)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(DuckTheme.controlStroke, lineWidth: 1)
                )
        }
        .accessibilityLabel("메뉴")
    }

    /// v0.3.13 빌드 25 — `중지 후 시스템 종료`(destructive: role, 빨간색).
    /// PC v0.10.12+ (`/state.api.shutdown == 1`)면 활성, 아직 구버전 PC 면 비활성 + 작은 안내.
    private var shutdownSupported: Bool { session.pcState.hasShutdownAPI }

    @ViewBuilder
    private var shutdownMenuItems: some View {
        Button(role: .destructive) {
            // 메뉴가 닫히는 애니메이션 뒤에 확인 팝업을 띄운다(동시에 띄우면 메뉴에 가려 안 뜰 수 있다).
            if shutdownSupported {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showShutdownConfirm = true }
            }
        } label: {
            Label("중지 후 시스템 종료", systemImage: "power")
        }
        .disabled(!shutdownSupported)
        if !shutdownSupported {
            Text("PC 업데이트 후 사용 가능")
                .font(.caption2)
        }
    }

    /// v0.3.13 — 상단 바 왼쪽 상태(`● 56fps · 즉각`).
    private var statusBadge: some View {
        let connected = session.status.isConnected
        let fps = session.receivedFPS > 0 ? session.receivedFPS : session.pcState.fps
        let text: String
        if connected {
            text = fps > 0 ? "\(fps)fps · \(session.streamMode.shortLabel)" : "연결됨 · \(session.streamMode.shortLabel)"
        } else {
            text = session.status.text
        }
        return HStack(spacing: 6) {
            Circle()
                .fill(connected ? DuckTheme.green : Color.gray)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(connected ? DuckTheme.green : DuckTheme.text2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .accessibilityElement(children: .combine)
    }

    /// v0.3.13 — 도구창 열기/닫기 아이콘(상단 바 오른쪽 끝 · 바 숨김일 때는 영상 위에 띄운다).
    private func panelToggleButton(floating: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { sidebarOpen.toggle() }
        } label: {
            Image(systemName: "sidebar.right")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DuckTheme.text)
                .frame(width: 40, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(sidebarOpen ? Color.blue.opacity(0.22)
                              : (floating ? Color.black.opacity(0.55) : DuckTheme.control))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(sidebarOpen ? DuckTheme.accentStroke : DuckTheme.controlStroke, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(sidebarOpen ? "도구창 닫기" : "도구창 열기")
    }

    // MARK: - 알림 문구

    private var noticeOverlay: some View {
        Group {
            if let notice = session.notice {
                NoticeToast(text: notice)
                    .padding(.top, usesPadSidebar ? (barStore.visible ? 8 : 60) : 58)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: session.notice)
    }

    // MARK: - 아이패드: 상·하단 단축모음 바 + 100% 영상 + 오른쪽 반투명 도구창

    private func padLayout(width: CGFloat, height: CGFloat) -> some View {
        // v0.3.14 빌드 30 — 아이패드 레이아웃은 화면 전체 좌표(0…화면 높이)로 직접 잡는다.
        // · 상단 단축모음 바: 안전 영역 위에 내려 앉은 불투명 바(그대로).
        // · 하단 단축모음 바: 불투명 밑판·박스 테두리 없이 버튼 캡슐만, 홈 인디케이터 위 최소 여백만 남기고 화면 맨 아래로 내린다.
        // · 원본 비율(`aspectFit`)이고 확대 전이면 PC 영상(맨 아래 윈도우 작업표시줄까지)이 상·하단 바 사이에 다 들어가게 맞추고,
        //   가득 채우기·늘리기·확대(핀치)/이동 중에는 빌드 29처럼 단축모음 바 뒤·화면 끝까지 가득 채운다.
        // 오른쪽 반투명 도구창은 예전처럼 바 사이(가운데 밴드)에 겹쳐 둔다.
        let safeTop = topSafeInset
        let safeBottom = bottomSafeInset
        let topOverlay = safeTop + (barStore.visible ? padTopBarHeight : 46)
        let bottomOverlay = barStore.visible ? padBottomBarHeight : safeBottom
        return GeometryReader { full in
            let screenWidth = full.size.width
            ZStack(alignment: .topLeading) {
                // PC 영상 표면(화면 전체 bounds). 원본 비율·미확대일 때는 위·아래 바 사이 안전 밴드에 맞춰 그린다(VideoSurfaceView).
                VideoArea(showsTrackpadButtons: true,
                          mediaHeaderLeading: 12,
                          mediaHeaderTop: topOverlay,
                          mediaKeyboardEnabled: !inputBarVisible,
                          mediaBarsVisible: $mediaBarsVisible,
                          mediaBottomInset: bottomOverlay,
                          bottomOverlayInset: bottomOverlay,
                          barTopInset: topOverlay,
                          barBottomInset: bottomOverlay)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                // 가운데 밴드 — 오른쪽 반투명 도구창만 겹쳐 두고 나머지 영역 터치는 바닥 영상으로 그대로 내려간다.
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if sidebarOpen {
                        panelOverlay(width: screenWidth)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .padding(.top, topOverlay)
                .padding(.bottom, bottomOverlay)
                .frame(width: full.size.width, height: full.size.height, alignment: .top)

                if barStore.visible {
                    VStack(spacing: 0) {
                        // v0.3.13 빌드 25 — 링크 재생 중 재생바가 숨으면 상단 바(≡·상태·단축·도구 토글)도 함께 숨는다.
                        // v0.3.14 — 위·아래 커스텀 단축모음 바가 함께 숨고, 화면을 탭하면 함께 돌아온다.
                        // (레이아웃을 그대로 두고 투명도만 바꿔 영상 크기가 튀지 않게 한다.)
                        padTopBar(showTitle: screenWidth >= 980)
                            .padding(.top, safeTop)
                            .frame(maxWidth: .infinity)
                            .background(DuckTheme.bar)
                            .opacity(hidesPlaybackChrome ? 0 : 1)
                            .overlay {
                                if hidesPlaybackChrome {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture { revealMediaBars() }
                                }
                            }
                        Spacer(minLength: 0)
                        // v0.3.14 — 링크 재생 중 재생바가 숨으면 위·아래 커스텀 단축모음 바도 함께 숨는다.
                        // (레이아웃은 그대로 두고 투명도만 바꿔 영상 크기가 튀지 않게 한다.
                        //  숨은 아래 막대 자리를 탭해도 화면 탭과 같이 재생 컨트롤과 함께 돌아온다.)
                        padBottomBar
                            .opacity(hidesPlaybackChrome ? 0 : 1)
                            .overlay {
                                if hidesPlaybackChrome {
                                    Color.clear
                                        .contentShape(Rectangle())
                                        .onTapGesture { revealMediaBars() }
                                }
                            }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // 단축모음 바를 숨겼을 때: 왼쪽 위 `≡` 메뉴와 오른쪽 위 도구창 토글만 영상 위에 띄운다.
                // v0.3.13 빌드 25 — 링크 재생 중 재생바가 숨으면 이 플로팅 메뉴도 함께 숨는다
                // (터치는 아래 영상 탭 받이로 전달돼 탭 한 번에 다시 나타난다).
                if !barStore.visible {
                    HStack(spacing: 0) {
                        topMenu
                        Spacer(minLength: 0)
                        panelToggleButton(floating: true)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, safeTop + 8)
                    .opacity(hidesPlaybackChrome ? 0 : 1)
                    .allowsHitTesting(!hidesPlaybackChrome)
                    .zIndex(3)
                }
            }
            .frame(width: full.size.width, height: full.size.height)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.18), value: sidebarOpen)
        .animation(.easeInOut(duration: 0.18), value: barStore.visible)
        .animation(.easeInOut(duration: 0.18), value: hidesPlaybackChrome)
    }

    /// v0.3.14 빌드 30 — 상단 바: 배경은 `padLayout` 에서 안전 영역(상태 표시줄 자리)까지 `DuckTheme.bar` 로 채운다.
    private func padTopBar(showTitle: Bool) -> some View {
        ZStack {
            if showTitle {
                Text("DuckCast v\(DuckCastAPI.appVersion)")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(DuckTheme.text2)
                    .allowsHitTesting(false)
            }
            HStack(spacing: 10) {
                topMenu
                statusBadge
                if session.pcState.viewOnly { viewOnlyBadge }
                Spacer(minLength: 8)
                TopShortcutItemsView(store: barStore, session: session)
                panelToggleButton(floating: false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.black.opacity(0.65)).frame(height: 1)
        }
    }

    /// v0.3.14 빌드 30 — 하단 단축모음 바: 불투명 밑판(`DuckTheme.bar`)·박스 테두리 없이 버튼 캡슐만 떠 있고,
    /// 홈 인디케이터 위 최소 여백(14pt)만 남기고 화면 맨 아래로 내렸다.
    private var padBottomBar: some View {
        BottomShortcutBarView(store: barStore, session: session) {
            showBarEditor = true
        }
        .padding(.top, padBottomBarTopPadding)
        .padding(.bottom, padBottomBarBottomGap)
        .frame(maxWidth: .infinity)
        // 빈 틈(버튼 사이·위아래 여백)을 눌렀을 때 아래 PC 화면이 클릭되지 않도록 이 줄만 터치를 막는다(투명).
        .background(Color.black.opacity(0.001))
    }

    /// 오른쪽 반투명 블러 오버레이 도구창 — 영상 위에 겹쳐 뜬다(영상 크기·위치 그대로).
    private func panelOverlay(width: CGFloat) -> some View {
        let panelWidth = min(400, max(300, width * 0.32))
        return ControlPanelView(barStore: barStore, dedupeWithBars: true,
                                inputBarVisible: $inputBarVisible)
            .frame(width: panelWidth)
            .frame(maxHeight: .infinity)
            .background(
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    Rectangle().fill(Color(red: 0.055, green: 0.055, blue: 0.065).opacity(0.58))
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 8)
            .padding(.trailing, 10)
            .padding(.vertical, 10)
    }

    // MARK: - 아이폰: 플로팅 + 시트

    private var phoneLayout: some View {
        ZStack {
            VideoArea(showsTrackpadButtons: false,
                      mediaHeaderLeading: mediaHeaderLeading,
                      mediaHeaderTop: topSafeInset + 52,
                      mediaKeyboardEnabled: !inputBarVisible,
                      mediaControlsPinned: showTools,
                      mediaBarsVisible: $mediaBarsVisible)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // v0.3.13 빌드 25 — 링크 재생 중 재생바가 숨으면 왼쪽 위 ≡ 메뉴·상태 표시도 함께 숨는다.
                phoneTopBar
                    .opacity(hidesPlaybackChrome ? 0 : 1)
                    .overlay {
                        if hidesPlaybackChrome {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { revealMediaBars() }
                        }
                    }
                Spacer(minLength: 0)
                phoneBottomBar
            }
        }
        .animation(.easeInOut(duration: 0.18), value: hidesPlaybackChrome)
        .sheet(isPresented: $showTools, onDismiss: { }) {
            NavigationStack {
                ControlPanelView(barStore: barStore, dedupeWithBars: false,
                                 inputBarVisible: $inputBarVisible)
                    .background(DuckTheme.screen)
                    .navigationTitle("덕캐스트 도구")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("닫기") { showTools = false }
                        }
                    }
            }
            .preferredColorScheme(.dark)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private var phoneTopBar: some View {
        HStack(spacing: 8) {
            topMenu
            statusBadge
            if session.pcState.viewOnly { viewOnlyBadge }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    /// v0.3.15 빌드 32 · PC v0.10.15 — 이 앱이 보기만(`403 view_only`)으로 묶였을 때 상단 바에 붙는 짧은 배지.
    private var viewOnlyBadge: some View {
        Text("보기만")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.orange.opacity(0.18)))
            .fixedSize()
            .accessibilityLabel("보기만 모드")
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
    /// v0.3.13 빌드 25 — 도구창(아이폰 도구 시트)이 열려 있는 동안은 재생 컨트롤 자동 숨김을 멈춘다.
    var mediaControlsPinned: Bool = false
    /// v0.3.9 — 하단 컨트롤 바 보임/숨김(PlayerScreen 의 [도구 열기] 도 이 값을 본다).
    @Binding var mediaBarsVisible: Bool
    /// v0.3.14 빌드 29 — 화면 가득 채운 영상 위의 링크 재생 하단바가 아래 단축모음 바(·홈 인디케이터)를 피할 여백.
    var mediaBottomInset: CGFloat = 0
    /// v0.3.14 빌드 29 — 영상 위에 뜨는 조작 배지(`zoomBadge`·마우스 패드 버튼)가 아래 단축모음 바(·홈 인디케이터)를 피할 여백.
    var bottomOverlayInset: CGFloat = 0
    /// v0.3.14 빌드 30 — 아이패드 상·하단 단축모음 바가 덮는 높이(화면 좌표). 원본 비율·미확대일 때 영상을 이 사이에 맞춘다.
    var barTopInset: CGFloat = 0
    var barBottomInset: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black
            VideoSurfaceView(session: session, barTopInset: barTopInset, barBottomInset: barBottomInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if session.externalTakesOverIPad {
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
                        .padding(.bottom, 14 + bottomOverlayInset)
                }
            }
            if session.mediaActive {
                MediaPlayerOverlay(controller: session.mediaPlayer,
                                   headerLeading: mediaHeaderLeading,
                                   headerTop: mediaHeaderTop,
                                   keyboardEnabled: mediaKeyboardEnabled,
                                   barsVisible: $mediaBarsVisible,
                                   controlsPinned: mediaControlsPinned,
                                   bottomInset: mediaBottomInset)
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
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 12 + bottomOverlayInset)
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

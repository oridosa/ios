import SwiftUI
import UIKit

/// 영상 화면 + 도구.
/// - 아이패드: 왼쪽 영상 + 오른쪽(우측) 접고 펼 수 있는 사이드바
/// - 아이폰: 영상 위 컴팩트한 플로팅 버튼 + 도구 시트
struct PlayerScreen: View {
    @EnvironmentObject var session: DuckCastSession
    @Environment(\.scenePhase) private var scenePhase

    @State private var sidebarOpen = true
    @State private var showTools = false
    @State private var keyboardFocused = false
    /// 자동으로 띄운 키보드인지(사용자가 직접 연 키보드는 `typing:false` 에 닫지 않는다).
    @State private var keyboardAuto = false

    private var usesPadSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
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
            // v0.3.3 — 잠금모드 동안에는 아래 UI·영상 표면이 어떤 터치도 받지 않는다.
            .allowsHitTesting(!session.uiLocked)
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
            if phase == .active && session.status.isConnected {
                UIApplication.shared.isIdleTimerDisabled = true
            }
        }
        .onReceive(session.$autoKeyboardShowTick) { _ in
            // PC 커서가 글 쓰는 곳(IDC_IBEAM)이라 {"typing": true} 가 왔다 — 키보드를 자동으로 띄운다.
            guard session.controlEnabled else { return }
            if usesPadSidebar && !sidebarOpen {
                withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = true }
            }
            keyboardAuto = true
            DispatchQueue.main.async {
                keyboardFocused = true
            }
        }
        .onReceive(session.$autoKeyboardHideTick) { _ in
            // 글 쓰는 곳을 벗어났다 — 자동으로 띄운 키보드일 때만 닫는다.
            if keyboardAuto && keyboardFocused {
                keyboardAuto = false
                keyboardFocused = false
            }
        }
        .onChange(of: keyboardFocused) { focused in
            if !focused { keyboardAuto = false }
        }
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
            VideoArea(showsTrackpadButtons: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { padTopButtons }

            if sidebarOpen {
                Divider()
                ControlPanelView(keyboardFocused: $keyboardFocused,
                                 onManualKeyboard: { keyboardAuto = false },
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
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { sidebarOpen = true }
                } label: {
                    Label("도구 열기", systemImage: "chevron.left")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .padding(12)
            }
        }
    }

    private var padTopButtons: some View {
        HStack(spacing: 8) {
            FloatingIconButton(systemName: "chevron.left", label: "연결 끊기") {
                keyboardFocused = false
                session.disconnect()
            }
            FloatingIconButton(systemName: "arrow.clockwise", label: "새로고침") {
                session.refreshAll()
            }
            FloatingIconButton(systemName: "hand.tap",
                               label: session.controlPending ? "허락 기다리는 중…" : (session.controlEnabled ? "제어 ON" : "제어 OFF"),
                               active: session.controlEnabled) {
                session.requestControl(on: !session.controlEnabled)
            }
            FloatingIconButton(systemName: "cursorarrow",
                               label: session.touchpadMode ? "마우스 패드 ON" : "마우스 패드",
                               active: session.touchpadMode) {
                session.touchpadMode.toggle()
            }
        }
        .padding(12)
    }

    // MARK: - 아이폰: 플로팅 + 시트

    private var phoneLayout: some View {
        ZStack {
            VideoArea(showsTrackpadButtons: false)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                phoneTopBar
                Spacer(minLength: 0)
                phoneBottomBar
            }
        }
        .sheet(isPresented: $showTools, onDismiss: { keyboardFocused = false }) {
            NavigationStack {
                ControlPanelView(keyboardFocused: $keyboardFocused,
                                 onManualKeyboard: { keyboardAuto = false },
                                 onLockRequested: { showTools = false })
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
            FloatingIconButton(systemName: "chevron.left", label: "연결 끊기") {
                keyboardFocused = false
                session.disconnect()
            }
            FloatingIconButton(systemName: "arrow.clockwise", label: "새로고침") {
                session.refreshAll()
            }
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
            // v0.3.3 — 글자 입력 칸은 키보드 바로 위 입력 바(ControlPanelView 의 safeAreaInset)로 옮겼다.
            HStack(spacing: 8) {
                FloatingIconButton(systemName: "hand.tap",
                                   label: session.controlPending ? "허락 기다리는 중…" : (session.controlEnabled ? "제어 ON" : "제어 OFF"),
                                   active: session.controlEnabled) {
                    session.requestControl(on: !session.controlEnabled)
                }
                FloatingIconButton(systemName: "cursorarrow",
                                   label: session.touchpadMode ? "마우스 패드 ON" : "마우스 패드",
                                   active: session.touchpadMode) {
                    session.touchpadMode.toggle()
                }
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

    var body: some View {
        ZStack {
            Color.black
            VideoSurfaceView(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if session.externalDisplayConnected {
                ExternalDisplayHint()
            }
            statusOverlay
            if session.pcState.resting && session.status.isConnected {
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
                MediaPlayerOverlay(controller: session.mediaPlayer)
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
            FailureOverlay(message: message, onRetry: { session.retry() }, onBack: { session.disconnect() })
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

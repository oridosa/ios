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
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .top) { noticeOverlay }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && session.status.isConnected {
                UIApplication.shared.isIdleTimerDisabled = true
            }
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
            VideoArea()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .topLeading) { padTopButtons }

            if sidebarOpen {
                Divider()
                ControlPanelView(showKeyboardField: true,
                                 keyboardFocused: $keyboardFocused,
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
            FloatingIconButton(systemName: "hand.tap",
                               label: session.controlEnabled ? "제어 ON" : "제어 OFF",
                               active: session.controlEnabled) {
                session.controlEnabled.toggle()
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
            VideoArea()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                phoneTopBar
                Spacer(minLength: 0)
                phoneBottomBar
            }
        }
        .sheet(isPresented: $showTools) {
            NavigationStack {
                ControlPanelView(showKeyboardField: false, keyboardFocused: $keyboardFocused)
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
            if session.controlEnabled {
                SystemKeyboardField(session: session,
                                    focused: $keyboardFocused,
                                    placeholder: "PC로 보낼 글자 입력 (시스템 키보드)")
                    .frame(height: 40)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 12).fill(Color(.systemBackground).opacity(0.95))
                    )
            }
            HStack(spacing: 8) {
                FloatingIconButton(systemName: "hand.tap",
                                   label: session.controlEnabled ? "제어 ON" : "제어 OFF",
                                   active: session.controlEnabled) {
                    session.controlEnabled.toggle()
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
                if session.controlEnabled {
                    FloatingIconButton(systemName: "keyboard", label: "키보드") {
                        keyboardFocused.toggle()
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

    var body: some View {
        ZStack {
            Color.black
            VideoSurfaceView(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            statusOverlay
            if session.pcState.resting && session.status.isConnected {
                RestingBanner()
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

import SwiftUI

/// 카드 한 칸(제목 + 내용) 껍데기.
struct PanelCard<Content: View>: View {
    let title: String
    let systemImage: String
    let content: Content

    init(title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
        )
    }
}

/// 아이패드 오른쪽 사이드바와 아이폰 도구 시트가 함께 쓰는 패널 내용.
struct ControlPanelView: View {
    @EnvironmentObject var session: DuckCastSession
    var showKeyboardField: Bool = true
    @Binding var keyboardFocused: Bool
    var onManualKeyboard: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    @State private var showFiles = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // v0.3.1 — 맨 위 [새로고침]: 스트림(WebSocket) 재연결 + PC `/state`·창 목록·재생목록 즉시 다시 불러오기.
                HStack(spacing: 8) {
                    if onCollapse != nil {
                        Text("덕캐스트 도구")
                            .font(.headline)
                    }
                    Spacer(minLength: 0)
                    Button {
                        session.refreshAll()
                    } label: {
                        Label("새로고침", systemImage: "arrow.clockwise")
                            .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.connection == nil)
                    if let onCollapse = onCollapse {
                        Button(action: onCollapse) {
                            Label("사이드바 접기", systemImage: "chevron.right")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(.horizontal, 2)
                ConnectionCard()
                MediaShortcutCard()
                ControlCard(showKeyboardField: showKeyboardField,
                            keyboardFocused: $keyboardFocused,
                            onManualKeyboard: onManualKeyboard)
                FilesCard(isPresented: $showFiles)
                WindowsCard()
                DisplayCard()
                SoundCard()
                footerButtons
            }
            .padding(14)
        }
        .sheet(isPresented: $showFiles, onDismiss: { session.refreshTick += 1 }) {
            FilesSheet()
        }
    }

    private var footerButtons: some View {
        VStack(spacing: 8) {
            Button(role: .destructive) {
                keyboardFocused = false
                session.disconnect()
            } label: {
                Label("연결 끊기", systemImage: "xmark.circle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)

            Button {
                keyboardFocused = false
                session.disconnect(requestScan: true)
            } label: {
                Label("QR 다시 찍기", systemImage: "qrcode.viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 연결 정보

struct ConnectionCard: View {
    @EnvironmentObject var session: DuckCastSession

    var body: some View {
        PanelCard(title: "연결 정보", systemImage: "wifi") {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 10, height: 10)
                Text(session.status.text)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                Spacer()
            }
            if let connection = session.connection {
                Text(connection.hostPort)
                    .font(.system(.footnote, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text(connection.maskedPin)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Text(modeText)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if session.status.isConnected {
                Text("영상 \(Int(session.videoSize.width))×\(Int(session.videoSize.height)) · 실제 \(session.receivedFPS) fps · 누적 \(session.totalFragments)조각")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                // v0.3.1 — 버퍼가 말라 시계가 선 횟수와 지금 목표 버퍼(디버깅·체감 확인용).
                Text("멈춤 \(session.underrunCount)회 · 목표 \(session.bufferTargetMS)ms")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusColor: Color {
        switch session.status {
        case .connected:
            return .green
        case .connecting, .reconnecting:
            return .orange
        case .failed:
            return .red
        case .idle:
            return .gray
        }
    }

    private var modeText: String {
        let state = session.pcState
        if state.isPlayingLink {
            return state.title.isEmpty ? "PC가 영상 링크를 재생 중이에요" : "영상 링크 재생 중: \(state.title)"
        }
        if state.resting {
            return "PC가 쉬는 중이에요 (창을 PC로 돌려보냄)"
        }
        var text = "PC 화면 송출 중"
        if !state.streamSize.isEmpty {
            text += " · \(state.streamSize)"
        }
        if state.fps > 0 {
            text += " · \(state.fps)fps"
        }
        return text
    }
}

// MARK: - 제어

struct ControlCard: View {
    @EnvironmentObject var session: DuckCastSession
    var showKeyboardField: Bool = true
    @Binding var keyboardFocused: Bool
    var onManualKeyboard: (() -> Void)? = nil

    private struct QuickKey: Identifiable {
        let id: String
        let label: String
        let key: String
    }

    private let quickKeys: [QuickKey] = [
        QuickKey(id: "Enter", label: "Enter", key: "Enter"),
        QuickKey(id: "Backspace", label: "⌫", key: "Backspace"),
        QuickKey(id: "Tab", label: "Tab", key: "Tab"),
        QuickKey(id: "Escape", label: "Esc", key: "Escape"),
        QuickKey(id: "Space", label: "Space", key: "Space"),
        QuickKey(id: "ArrowLeft", label: "←", key: "ArrowLeft"),
        QuickKey(id: "ArrowUp", label: "↑", key: "ArrowUp"),
        QuickKey(id: "ArrowDown", label: "↓", key: "ArrowDown"),
        QuickKey(id: "ArrowRight", label: "→", key: "ArrowRight"),
        QuickKey(id: "PageUp", label: "PgUp", key: "PageUp"),
        QuickKey(id: "PageDown", label: "PgDn", key: "PageDown"),
        QuickKey(id: "Home", label: "Home", key: "Home"),
        QuickKey(id: "End", label: "End", key: "End"),
        QuickKey(id: "F5", label: "F5", key: "F5"),
        QuickKey(id: "Delete", label: "Del", key: "Delete"),
    ]

    var body: some View {
        PanelCard(title: "제어 (눌러서 PC 조종)", systemImage: "hand.tap") {
            Toggle(isOn: Binding(get: { session.controlEnabled },
                                 set: { session.requestControl(on: $0) })) {
                Text("제어 모드")
                    .font(.subheadline.weight(.medium))
            }
            .disabled(session.controlPending)
            if session.controlPending {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(session.controlStatusText ?? "PC에 허락을 묻는 중…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if session.pcState.controlLocked {
                Text("PC에서 꺼 두었어요. PC에서 켜 주세요")
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            } else if !session.pcState.controlAllowed {
                Text(session.pcState.controlApp
                     ? (session.pcState.hasScreenPlaylistAPI
                        ? "제어 모드를 켜면 바로 켜져요(PC v0.10.1). PC에서 뺀 기기만 PC에서 허락을 물어요."
                        : "PC에 허락을 묻는 창이 떠요. PC에서 [허락]을 누르면 이 기기가 켤 수 있어요.")
                     : "PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜야 눌러서 조종할 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(session.controlEnabled ? Color.orange : Color.secondary)
            }
            Toggle(isOn: $session.touchpadMode) {
                Text("마우스 패드 모드 (트랙패드)")
                    .font(.subheadline.weight(.medium))
            }
            if session.touchpadMode {
                Text("한 손가락 끌기: 커서 이동 · 탭: 좌클릭 · 두 손가락 탭: 우클릭 · 두 손가락 끌기: 휠 스크롤 · 길게 누른 뒤 밀기: 드래그")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(isOn: $session.rightClickMode) {
                    Text("우클릭 모드 (탭 = 우클릭)")
                        .font(.subheadline)
                }
            }

            // 글 쓰는 곳을 누르면 PC 가 {"typing": true} 를 보내 키보드가 저절로 뜬다.
            // 여기는 그게 안 될 때 쓰는 작은 비상용 버튼만 둔다.
            Button {
                onManualKeyboard?()
                keyboardFocused.toggle()
            } label: {
                Label(keyboardFocused ? "키보드 닫기" : "키보드 열기", systemImage: "keyboard")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if showKeyboardField {
                SystemKeyboardField(session: session, focused: $keyboardFocused,
                                    placeholder: "탭해서 글자 입력 (한글·Enter 가능)")
                    .frame(height: 38)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10).stroke(Color(.separator), lineWidth: 0.5)
                    )
            }

            Text("자주 쓰는 키")
                .font(.caption)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 6)], spacing: 6) {
                ForEach(quickKeys) { item in
                    Button(item.label) {
                        session.sendKey(item.key)
                    }
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .buttonStyle(.bordered)
                }
            }

            Text(session.touchpadMode
                 ? "마우스 패드: 영상 위 가상 커서를 손가락으로 밀어 조종해요. (기본은 화면 직접 터치) · 아래 [좌클릭][우클릭] 버튼으로 누르기/드래그"
                 : "탭: 클릭 · 한 손가락 스와이프: 휠 스크롤 · 0.35초 길게 누른 뒤 끌기: 드래그 · 두 손가락 핀치: 1~4배 확대(더블탭·1배 버튼으로 복귀)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 파일 주고받기 · 재생목록 (DuckCast v0.10.0)

struct FilesCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var isPresented: Bool

    var body: some View {
        PanelCard(title: "파일 · 재생목록 (PC v0.10.0+)", systemImage: "folder") {
            if session.pcState.filesPort > 0 {
                Text("PC 파일 서버가 켜져 있어요 (포트 \(session.pcState.filesPort)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("PC 덕캐스트에서 [파일 주고받기]를 켜면 8자리 파일 PIN 이 생겨요. QR 을 찍거나 PIN 을 넣으면 파일을 주고받고, 영상을 바로 틀고, 재생목록을 고칠 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                isPresented = true
            } label: {
                Label("파일 · 재생목록 열기", systemImage: "folder.badge.gearshape")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 보낼 것 고르기 (DuckCast v0.9.0)

struct WindowsCard: View {
    @EnvironmentObject var session: DuckCastSession

    var body: some View {
        PanelCard(title: "보낼 것 고르기 (PC 덕캐스트 v0.9.0+)", systemImage: "macwindow") {
            Text("PC에서 'TV에서 이 PC 조종'을 켜고 PIN을 쓰면 PC 전체 화면과 창을 바꿀 수 있어요.")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Button {
                    session.chooseWindow("full")
                } label: {
                    Label("PC 전체 화면", systemImage: "display")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)

                Button {
                    session.chooseWindow("back")
                } label: {
                    Label("쉬는 중", systemImage: "arrow.uturn.backward")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            Button {
                session.refreshWindows()
            } label: {
                Label("창 목록 불러오기", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)

            if session.windowsLoaded {
                if session.windows.isEmpty {
                    Text("고를 창이 없어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 6) {
                        ForEach(session.windows) { window in
                            Button {
                                session.chooseWindow("pick", id: window.id)
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(window.title.isEmpty ? window.name : window.title)
                                            .font(.footnote)
                                            .lineLimit(1)
                                            .foregroundStyle(.primary)
                                        Text(window.name + (window.small ? " · 최소화됨" : ""))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if window.now {
                                        Text("지금")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.blue)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 화면

struct DisplayCard: View {
    @EnvironmentObject var session: DuckCastSession

    private struct RotationOption: Identifiable {
        let id: Int
        let label: String
    }

    private let rotations: [RotationOption] = [
        RotationOption(id: 0, label: "0°"),
        RotationOption(id: 270, label: "좌 90°"),
        RotationOption(id: 90, label: "우 90°"),
        RotationOption(id: 180, label: "180°"),
    ]

    var body: some View {
        PanelCard(title: "화면", systemImage: "rectangle.inset.filled") {
            Toggle(isOn: $session.fitFill) {
                Text("꽉 채우기 (화면에 가득)")
                    .font(.subheadline)
            }
            Text("PC 화면 회전 (지금 \(session.pcState.rotate)°)")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(rotations) { item in
                    Button(item.label) {
                        session.rotateScreen(item.id)
                    }
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .buttonStyle(.bordered)
                    .tint(session.pcState.rotate == item.id ? Color.blue : Color.secondary)
                }
            }
        }
    }
}

// MARK: - 소리

struct SoundCard: View {
    @EnvironmentObject var session: DuckCastSession

    var body: some View {
        PanelCard(title: "소리", systemImage: "speaker.wave.2") {
            if !session.hasAudio {
                Text("PC 덕캐스트에서 'PC 소리도 함께 보내기'를 켜면 소리가 영상과 함께 와요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Toggle(isOn: $session.muted) {
                Text("음소거")
                    .font(.subheadline)
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                Slider(value: $session.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(.secondary)
            }
            .disabled(session.muted)

            HStack {
                Text("AirPlay (소리 출력)")
                    .font(.footnote)
                Spacer()
                AirPlayButton()
                    .frame(width: 44, height: 34)
            }
            Text("영상 전체를 TV로 보내려면 iOS/iPadOS 제어센터의 '화면 미러링'을 쓰세요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }
}

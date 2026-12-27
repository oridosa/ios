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
    var onCollapse: (() -> Void)? = nil

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let onCollapse = onCollapse {
                    HStack {
                        Text("덕캐스트 도구")
                            .font(.headline)
                        Spacer()
                        Button(action: onCollapse) {
                            Label("사이드바 접기", systemImage: "chevron.right")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 2)
                }
                ConnectionCard()
                ControlCard(showKeyboardField: showKeyboardField, keyboardFocused: $keyboardFocused)
                WindowsCard()
                DisplayCard()
                SoundCard()
                footerButtons
            }
            .padding(14)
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
                Text("영상 \(Int(session.videoSize.width))×\(Int(session.videoSize.height)) · 초당 \(session.receivedCount)프레임")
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
            Toggle(isOn: $session.controlEnabled) {
                Text("제어 모드")
                    .font(.subheadline.weight(.medium))
            }
            if !session.pcState.controlAllowed {
                Text("PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜야 눌러서 조종할 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(session.controlEnabled ? Color.orange : Color.secondary)
            }
            Toggle(isOn: $session.touchpadMode) {
                Text("마우스 패드 모드 (트랙패드)")
                    .font(.subheadline.weight(.medium))
            }
            if session.touchpadMode {
                Text("한 손가락 끌기: 커서 이동 · 한 손가락 탭: 좌클릭 · 두 손가락 탭: 우클릭 · 두 손가락 위아래 끌기: 휠 스크롤")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Toggle(isOn: $session.rightClickMode) {
                    Text("우클릭 모드 (탭 = 우클릭)")
                        .font(.subheadline)
                }
            }
            Button {
                keyboardFocused.toggle()
            } label: {
                Label(keyboardFocused ? "시스템 키보드 내리기" : "시스템 키보드로 글자 입력", systemImage: "keyboard")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.bordered)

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
                 ? "마우스 패드: 영상 위 가상 커서를 손가락으로 밀어 조종해요. (기본은 화면 직접 터치)"
                 : "한 손가락 끌기: 마우스 이동 · 탭: 클릭 · 길게 누른 채 끌기: 드래그 · 두 손가락 끌기: 스크롤")
                .font(.caption2)
                .foregroundStyle(.secondary)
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

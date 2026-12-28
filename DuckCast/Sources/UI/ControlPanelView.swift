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

/// v0.3.3 — 컴팩트 탭(접기/펼치기) 카드 껍데기. 제목 줄을 누르면 내용을 접거나 편다.
struct CompactCard<Content: View>: View {
    let title: String
    let systemImage: String
    let summary: String
    @Binding var expanded: Bool
    let content: Content

    init(title: String, systemImage: String, summary: String = "",
         expanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.title = title
        self.systemImage = systemImage
        self.summary = summary
        self._expanded = expanded
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Label(title, systemImage: systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                content
                    .padding(.top, 10)
            }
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
    @Binding var keyboardFocused: Bool
    var onManualKeyboard: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    /// v0.3.3 — 잠금모드를 켰을 때 시트(아이폰)를 닫기 위해 부른다.
    var onLockRequested: (() -> Void)? = nil
    @State private var showFiles = false
    /// v0.3.3 — 재생목록 모델을 클립보드 카드와 영상 바로 재생 카드가 함께 쓴다.
    @StateObject private var playlistModel = MediaPlaylistModel()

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
                // v0.3.3 순서 — 맨 위 연결 정보(한 줄 컴팩트) → 제어(제일 위 카드) → 클립보드 → 영상 바로 재생 → …
                ConnectionCard()
                ControlCard(keyboardFocused: $keyboardFocused, onManualKeyboard: onManualKeyboard,
                            onLockRequested: onLockRequested)
                if session.pcState.hasClipboardAPI {
                    ClipboardCard(model: playlistModel)
                }
                MediaShortcutCard(model: playlistModel)
                FilesCard(isPresented: $showFiles)
                WindowsCard()
                DisplayCard()
                SoundCard()
                footerButtons
            }
            .padding(14)
        }
        // v0.3.3 — [키보드 열기] 를 누르면 글자 입력 바가 키보드 바로 위에 붙는다.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if keyboardFocused {
                KeyboardInputBar(session: session, focused: $keyboardFocused)
            }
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

// MARK: - 1. 연결 정보 (맨 위 · 한 줄 컴팩트 탭)

struct ConnectionCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 10, height: 10)
                    Text(compactText)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expanded {
                details
                    .padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
        )
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 6) {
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

    private var compactText: String {
        if session.status.isConnected {
            let fps = session.receivedFPS > 0 ? session.receivedFPS : session.pcState.fps
            if fps > 0 { return "\(session.status.text) · \(fps)fps" }
        }
        return session.status.text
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
            return "PC가 대기 모드예요 (창을 PC로 돌려보냄)"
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

// MARK: - 2. 제어 (제일 위 카드)

struct ControlCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var keyboardFocused: Bool
    var onManualKeyboard: (() -> Void)? = nil
    var onLockRequested: (() -> Void)? = nil

    private struct Shortcut: Identifiable {
        let id: String
        let title: String
        let key: String
        let accessible: String
    }

    /// v0.3.3 · PC v0.10.2 — `/state.control.keys` 에 있는 것만 보인다(지금 누를 수 있는 단축키).
    private let shortcuts: [Shortcut] = [
        Shortcut(id: "Win+Shift+S", title: "📷 캡처", key: "Win+Shift+S", accessible: "화면 캡처 (Win+Shift+S)"),
        Shortcut(id: "Escape", title: "Esc", key: "Escape", accessible: "Esc"),
        Shortcut(id: "Ctrl+Z", title: "↶", key: "Ctrl+Z", accessible: "되돌리기 (Ctrl+Z)"),
        Shortcut(id: "Ctrl+Y", title: "↷", key: "Ctrl+Y", accessible: "다시 하기 (Ctrl+Y)"),
    ]

    private var availableShortcuts: [Shortcut] {
        let keys = session.pcState.controlKeys
        return shortcuts.filter { keys.contains($0.key) }
    }

    var body: some View {
        PanelCard(title: "제어", systemImage: "hand.tap") {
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
            } else if session.pcState.resting {
                Text("PC가 대기 모드예요. [화면 전환]에서 PC 전체 화면이나 창을 고르면 이어져요.")
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            } else if session.pcState.mode == "media" {
                if session.controlEnabled {
                    Text("영상 재생 중에는 터치 조종을 잠시 쉬어요. [화면 전환]의 전체 화면·창을 누르면 영상을 닫고 바로 PC 화면으로 돌아가요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
                Text("마우스 패드 모드")
                    .font(.subheadline.weight(.medium))
            }
            if session.touchpadMode {
                Text("한 손가락 끌기: 커서 이동 · 탭: 좌클릭 · 두 손가락 탭: 우클릭 · 두 손가락 끌기: 휠 스크롤 · 길게 누른 뒤 밀기: 드래그")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("탭: 클릭 · 한 손가락 스와이프: 휠 스크롤 · 0.35초 길게 누른 뒤 끌기: 드래그 · 두 손가락 핀치: 1~4배 확대")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button {
                    onManualKeyboard?()
                    keyboardFocused.toggle()
                } label: {
                    Label(keyboardFocused ? "키보드 닫기" : "키보드 열기", systemImage: "keyboard")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer(minLength: 0)

                // v0.3.3 — 잠금모드: 켜면 화면 터치·PC 조종·사이드바 조작을 막고, 구석 자물쇠를 옆으로 밀어야 풀린다.
                Button {
                    keyboardFocused = false
                    onLockRequested?()
                    session.lockScreen()
                } label: {
                    Label("잠금모드", systemImage: "lock.fill")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if !availableShortcuts.isEmpty {
                HStack(spacing: 6) {
                    ForEach(availableShortcuts) { item in
                        Button(item.title) {
                            session.sendKey(item.key)
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .buttonStyle(.bordered)
                        .accessibilityLabel(item.accessible)
                    }
                }
            } else if session.controlEnabled && session.pcState.mode != "media" && !session.pcState.resting {
                Text("PC v0.10.2 에서 제어를 켜면 📷 캡처 · Esc · ↶ · ↷ 단축키가 여기 나타나요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - 3. 클립보드 (별도 컴팩트 탭 · PC v0.10.2)

struct ClipboardCard: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var model: MediaPlaylistModel
    @State private var expanded = false

    var body: some View {
        CompactCard(title: "클립보드", systemImage: "doc.on.clipboard",
                    summary: clipSummary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("PC에서 복사(Ctrl+C)한 링크 최근 5개 · 30분 뒤 사라져요")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        session.refreshClipboard()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(session.clipLoading)
                    .accessibilityLabel("클립보드 새로고침")
                }
                if let error = session.clipError, !error.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                        Spacer(minLength: 0)
                    }
                }
                if session.clipLoading && session.clipItems.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("PC에서 복사한 링크를 불러오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if session.clipItems.isEmpty && !session.clipOn {
                    Text("PC 덕캐스트에서 'PC에서 복사한 영상 링크를 아이패드 앱에 보여 주기'가 꺼져 있어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if session.clipItems.isEmpty {
                    Text("PC에서 유튜브·영상 링크를 복사(Ctrl+C)하면 여기에 떠요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(session.clipItems) { item in
                        clipRow(item)
                    }
                }
            }
        }
        .onChange(of: expanded) { open in
            if open { session.refreshClipboard() }
        }
        .onReceive(session.$refreshTick.dropFirst()) { _ in
            if expanded { session.refreshClipboard(silent: true) }
        }
    }

    private var clipSummary: String {
        guard session.clipLoaded else { return "" }
        return "\(session.clipItems.count)개"
    }

    private func clipRow(_ item: PCClipItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                session.linkDraft = item.url
                session.showNotice("링크 칸에 채웠어요")
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? (item.host.isEmpty ? "링크" : item.host) : item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    // 전체 주소를 자르지 않고 보여 준다.
                    Text(item.url)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(item.host) · \(ageText(item.age))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button {
                    play(item)
                } label: {
                    Label("바로 재생", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.busy)

                Button {
                    add(item)
                } label: {
                    Label("재생목록", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.busy)

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground))
        )
    }

    private func ageText(_ age: Int) -> String {
        if age < 60 { return "방금" }
        if age < 3600 { return "\(age / 60)분 전" }
        return "\(age / 3600)시간 전"
    }

    private func play(_ item: PCClipItem) {
        session.linkDraft = item.url
        let basePlayId = session.pcState.playId
        Task {
            let ok = await model.playLink(url: item.url, clipId: item.id)
            await MainActor.run {
                if ok {
                    session.notePlayedURL(item.url, fromPlayId: basePlayId)
                    session.pollState()
                    session.pollStateBurst()
                }
            }
        }
    }

    private func add(_ item: PCClipItem) {
        Task {
            let ok = await model.addClipToPlaylist(clipId: item.id, fallbackURL: item.url)
            await MainActor.run {
                if ok {
                    session.showNotice("재생목록에 넣었어요")
                    session.pollState()
                }
            }
        }
    }
}

// MARK: - 4. 영상 바로 재생 & 재생목록 (MediaShortcutCard)

// MediaShortcutCard 는 MediaShortcutCard.swift 에 있다.

// MARK: - 재생목록 · 파일 창

struct FilesCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var isPresented: Bool

    var body: some View {
        PanelCard(title: "재생목록 · 파일", systemImage: "folder") {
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
                Label("재생목록 · 파일 열기", systemImage: "folder.badge.gearshape")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 5. 화면 전환 (구 보낼 것 고르기 · PC v0.9.0+)
// v0.3.3 — [🖥 전체 화면] [↩ 대기모드] [↻] 한 줄 + 컴팩트 탭(접으면 창 목록을 숨긴다).

struct WindowsCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Label("화면 전환", systemImage: "macwindow")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Button {
                    session.chooseWindow("full")
                } label: {
                    Text("🖥 전체 화면")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("PC 전체 화면으로 전환")

                Button {
                    session.chooseWindow("back")
                } label: {
                    Text("↩ 대기모드")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("창을 PC로 돌려보내기 (대기모드)")

                Button {
                    session.refreshWindows()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("창 목록 불러오기")
            }
            .padding(.top, 10)

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PC에서 'TV에서 이 PC 조종'을 켜고 PIN을 쓰면 PC 전체 화면과 창을 바꿀 수 있어요. 영상을 보는 중에도 전체 화면·창을 고르면 영상이 멈추고 바로 바뀌어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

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
                    } else {
                        Text("↻ 를 눌러 지금 열린 창 목록을 불러와요.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
        )
    }
}

// MARK: - 6. 화면 (원본 비율 · 가득 채우기 · 늘리기 + 회전, 컴팩트 탭)

struct DisplayCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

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
        CompactCard(title: "화면", systemImage: "rectangle.inset.filled",
                    summary: session.fitMode.label, expanded: $expanded) {
            Picker("화면 비율", selection: $session.fitMode) {
                ForEach(VideoFitMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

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

// MARK: - 7. 소리 (평소 음소거 버튼만 + 컴팩트 탭)

struct SoundCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Label("소리", systemImage: "speaker.wave.2")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !session.hasAudio {
                            Text("PC 소리 없음")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    session.muted.toggle()
                } label: {
                    Label(session.muted ? "음소거 해제" : "음소거",
                          systemImage: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(session.muted ? Color.red : Color.accentColor)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    if !session.hasAudio {
                        Text("PC 덕캐스트에서 'PC 소리도 함께 보내기'를 켜면 소리가 영상과 함께 와요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        Text("AirPlay (스피커 · 링크 영상은 TV 화면까지)")
                            .font(.footnote)
                        Spacer()
                        AirPlayButton()
                            .frame(width: 44, height: 34)
                    }
                    Text("영상 전체를 TV로 보내려면 iOS/iPadOS 제어센터의 '화면 미러링'을 쓰세요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 10)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color(.systemBackground))
        )
    }
}

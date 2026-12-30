import SwiftUI
import UIKit
import Combine

/// 카드 한 칸(제목 + 내용) 껍데기. (v0.3.4 — 대부분의 카드는 오른쪽 위 컴팩트 탭이 있는 `CompactCard` 를 쓴다.)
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
/// v0.3.4 (#10) — 모든 카드가 이 모양을 쓴다: 접기 탭은 늘 **오른쪽 위**.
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
///
/// v0.3.4 — 왼쪽 위 숨김 메뉴로 `새로고침·제어모드·마우스패드·잠금모드·대기모드·연결끊기` 가 옮겨 가서
/// 여기 위쪽 도구 모음은 한 줄(`덕캐스트 도구   접기`)로 줄였다.
struct ControlPanelView: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var inputBarVisible: Bool
    var onKeyboardButton: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    @State private var showFiles = false
    /// v0.3.3 — 재생목록 모델을 클립보드 카드와 영상 바로 재생 카드가 함께 쓴다.
    @StateObject private var playlistModel = MediaPlaylistModel()

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                // v0.3.4 — 한 줄 머리말: 제목 + [접기] 만 남긴다(새로고침은 왼쪽 위 메뉴로).
                HStack(spacing: 8) {
                    Text("덕캐스트 도구")
                        .font(.headline)
                    Spacer(minLength: 0)
                    if let onCollapse = onCollapse {
                        Button(action: onCollapse) {
                            Label("접기", systemImage: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 2)

                ConnectionCard()
                ControlCard(inputBarVisible: $inputBarVisible, onKeyboardButton: onKeyboardButton)
                if session.pcState.hasClipboardAPI {
                    ClipboardCard(model: playlistModel)
                }
                MediaShortcutCard(model: playlistModel)
                FilesCard(isPresented: $showFiles)
                WindowsCard()
                DisplayCard()
                VideoModeCard()
                SoundCard()
                if session.pcState.hasOutsideAPI {
                    OutsideCard()
                }
            }
            .padding(14)
        }
        .sheet(isPresented: $showFiles, onDismiss: { session.refreshTick += 1 }) {
            FilesSheet()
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
            if session.connection?.isOutside == true, session.pcState.isOutside {
                // v0.3.4 · PC v0.10.3 — 밖 주소는 남은 시간이 지나면 닫힌다.
                // v0.3.6 (#809) — `/state.outside` 는 밖에서 들어온 앱에만 내려온다(집 안의 밖에서 쓰기는 `/state.door`).
                Text("밖 주소 · 남은 시간 \(ConnectionCard.clock(session.pcState.outsideLeft)) (최대 \(max(1, session.pcState.outsideMost / 60))분)")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.orange)
                Text("화면과 치는 글자는 클라우드플레어 서버를 거쳐요. 데이터는 1080p 30fps 한 시간에 1.7GB쯤(720p 0.75GB) 들어요.")
                    .font(.caption2)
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
                Text("멈춤 \(session.underrunCount)회 · 목표 \(session.bufferTargetMS)ms · 영상 모드 \(session.streamMode.shortLabel)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if session.pcState.fpsReal > 0 {
                    Text("PC 실제 송출 \(session.pcState.fpsReal)fps")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                session.disconnect(requestScan: true)
            } label: {
                Label("QR 다시 찍기", systemImage: "qrcode.viewfinder")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, 4)
        }
    }

    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }

    private var compactText: String {
        if session.status.isConnected {
            let fps = session.receivedFPS > 0 ? session.receivedFPS : session.pcState.fps
            var text = session.status.text
            if fps > 0 { text += " · \(fps)fps" }
            if session.connection?.isOutside == true, session.pcState.isOutside {
                text += " · 밖 \(ConnectionCard.clock(session.pcState.outsideLeft))"
            }
            return text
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
        if state.sleeping {
            return "PC가 절전모드예요 (PC 화면 어두워짐)"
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

// MARK: - 2. 제어 (컴팩트 탭 · 제어 모드/마우스 패드는 왼쪽 위 숨김 메뉴로 옮겼다)

struct ControlCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var inputBarVisible: Bool
    var onKeyboardButton: (() -> Void)? = nil
    @State private var expanded = true

    private struct Shortcut: Identifiable {
        let id: String
        let title: String
        let key: String
        let accessible: String
        let symbol: String?
    }

    /// v0.3.3 · PC v0.10.2 — `/state.control.keys` 에 있는 것만 보인다(지금 누를 수 있는 단축키).
    /// v0.3.4 (#15) — 되돌리기·다시하기 아이콘을 직관적인 화살표(`arrow.uturn.*`)와 글자로 바꿨다.
    /// v0.3.6 (#807-9) — 뒤로 가기(`Alt+ArrowLeft`) · 앞으로 가기(`Alt+ArrowRight`)를 PC v0.10.4 부터 추가.
    private let shortcuts: [Shortcut] = [
        Shortcut(id: "Alt+ArrowLeft", title: "뒤로 가기", key: "Alt+ArrowLeft", accessible: "뒤로 가기 (Alt+←)", symbol: "arrow.left"),
        Shortcut(id: "Alt+ArrowRight", title: "앞으로 가기", key: "Alt+ArrowRight", accessible: "앞으로 가기 (Alt+→)", symbol: "arrow.right"),
        Shortcut(id: "Win+Shift+S", title: "📷 캡처", key: "Win+Shift+S", accessible: "화면 캡처 (Win+Shift+S)", symbol: nil),
        Shortcut(id: "Escape", title: "Esc", key: "Escape", accessible: "Esc", symbol: nil),
        Shortcut(id: "Ctrl+Z", title: "되돌리기", key: "Ctrl+Z", accessible: "되돌리기 (Ctrl+Z)", symbol: "arrow.uturn.backward"),
        Shortcut(id: "Ctrl+Y", title: "다시하기", key: "Ctrl+Y", accessible: "다시하기 (Ctrl+Y)", symbol: "arrow.uturn.forward"),
    ]

    private var availableShortcuts: [Shortcut] {
        let keys = session.pcState.controlKeys
        return shortcuts.filter { keys.contains($0.key) }
    }

    private var summary: String {
        if session.controlPending { return "허락 기다리는 중…" }
        if session.controlEnabled { return "제어 켜짐" }
        if session.pcState.controlLocked { return "PC에서 잠김" }
        return "제어 꺼짐"
    }

    var body: some View {
        CompactCard(title: "제어", systemImage: "hand.tap", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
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
                } else if session.pcState.sleeping {
                    Text("PC가 절전모드예요 (PC 화면 어두워짐). 왼쪽 위 메뉴의 [절전 해제]를 누르면 화면이 돌아와요.")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                } else if session.pcState.resting {
                    Text("PC가 대기 모드예요. 왼쪽 위 메뉴의 [대기모드]나 [PC 전체 화면]·창을 고르면 이어져요.")
                        .font(.caption)
                        .foregroundStyle(Color.orange)
                } else if session.pcState.mode == "media" {
                    if session.controlEnabled {
                        Text("영상 재생 중에는 터치 조종을 잠시 쉬어요. 영상의 [🖥 전체 화면]이나 창을 누르면 영상을 닫고 바로 PC 화면으로 돌아가요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !session.pcState.controlAllowed {
                    Text(session.pcState.controlApp
                         ? (session.pcState.hasScreenPlaylistAPI
                            ? "왼쪽 위 메뉴에서 [제어 모드 켜기]를 누르면 바로 켜져요(PC v0.10.1). PC에서 뺀 기기만 PC에서 허락을 물어요."
                            : "왼쪽 위 메뉴에서 [제어 모드 켜기]를 누르면 PC에 허락을 묻는 창이 떠요. PC에서 [허락]을 누르면 이 기기가 켤 수 있어요.")
                         : "PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜야 눌러서 조종할 수 있어요.")
                        .font(.caption)
                        .foregroundStyle(session.controlEnabled ? Color.orange : Color.secondary)
                }

                HStack(spacing: 8) {
                    Button {
                        onKeyboardButton?()
                    } label: {
                        Label(inputBarVisible ? "입력바 닫기" : "키보드 열기", systemImage: "keyboard")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    // v0.3.4 (#9) — 가상키보드 끄기(블루투스 키보드로 쓸 때 화면 키보드가 안 올라오게).
                    Button {
                        session.setVirtualKeyboardOff(!session.virtualKeyboardOff)
                    } label: {
                        Label(session.virtualKeyboardOff ? "가상키보드 켜기" : "가상키보드 끄기",
                              systemImage: session.virtualKeyboardOff ? "keyboard" : "keyboard.badge.ellipsis")
                            .font(.footnote.weight(.medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(session.virtualKeyboardOff ? Color.accentColor : Color.secondary)
                    Spacer(minLength: 0)
                }
                if session.virtualKeyboardOff {
                    Text("가상키보드를 꺼 두었어요. 블루투스 키보드로 바로 쳐요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if session.hardwareKeyboardConnected {
                    Text("블루투스 키보드가 연결돼 있어요 · PC 입력칸을 눌러도 가상키보드는 안 올라오고 아래 입력바만 떠요")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if session.touchpadMode {
                    Text("한 손가락 끌기: 커서 이동 · 탭: 좌클릭 · 두 손가락 탭·마우스 오른쪽 단추: 우클릭 · 휠/두 손가락 끌기: 스크롤 · 길게 누른 뒤 밀기: 드래그")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("탭: 클릭 · 한 손가락 스와이프: 휠 스크롤 · 0.35초 길게 누른 뒤 끌기: 드래그 · 두 손가락 핀치: 1~4배 확대(손가락 중심)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                if !availableShortcuts.isEmpty {
                    if availableShortcuts.count > 4 {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(availableShortcuts) { item in
                                shortcutButton(item)
                            }
                        }
                    } else {
                        HStack(spacing: 6) {
                            ForEach(availableShortcuts) { item in
                                shortcutButton(item)
                            }
                        }
                    }
                } else if session.controlEnabled && session.pcState.mode != "media" && !session.pcState.resting && !session.pcState.sleeping {
                    Text("PC에서 제어를 켜면 📷 캡처 · Esc · 되돌리기 · 다시하기 단축키가 여기 나타나요. (PC v0.10.4 는 뒤로 가기 · 앞으로 가기도)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func shortcutButton(_ item: Shortcut) -> some View {
        Button {
            session.sendKey(item.key)
        } label: {
            VStack(spacing: 2) {
                if let symbol = item.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                    Text(item.title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                } else {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel(item.accessible)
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

                // v0.3.4 (#6) — 클립보드의 링크를 이 기기 클립보드로 복사한다.
                Button {
                    UIPasteboard.general.string = item.url
                    session.showNotice("링크를 복사했어요")
                } label: {
                    Label("복사", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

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
    @State private var expanded = false

    var body: some View {
        CompactCard(title: "재생목록 · 파일", systemImage: "folder",
                    summary: session.pcState.filesPort > 0 ? "파일 서버 켜짐" : "", expanded: $expanded) {
            if session.pcState.filesPort > 0 {
                Text("PC 파일 서버가 켜져 있어요 (포트 \(session.pcState.filesPort)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if session.connection?.isOutside == true {
                Text("밖 주소에서는 파일 주고받기는 안 돼요. 재생목록·링크는 그대로 돼요.")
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

// MARK: - 5. 화면 전환 (구 보낼 것 고르기 · PC v0.9.0+ · v0.3.4 창 최대 4개)

struct WindowsCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    expanded.toggle()
                    if expanded && !session.windowsLoaded { session.refreshWindows(quiet: true) }
                }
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
                    session.togglePowerSleeping()
                } label: {
                    Text(session.pcState.sleeping ? "☀️ 절전 해제" : "🌙 절전모드")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(session.pcState.sleeping ? "절전모드 해제" : "절전모드로 전환")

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

            // v0.3.6 · PC v0.10.4 (#807-5) — PC 화면이 절전모드로 어두워진 상태인지 배지로 보여 준다.
            if session.pcState.sleeping {
                Label("PC 화면 어두워짐 · 절전모드", systemImage: "moon.zzz.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.orange)
                    .padding(.top, 6)
            } else if !session.pcState.hasPowerAPI && session.pcState.resting {
                Label("PC가 대기 모드예요 (구버전 PC)", systemImage: "pause.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.orange)
                    .padding(.top, 6)
            }

            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text("PC에서 'TV에서 이 PC 조종'을 켜고 PIN을 쓰면 PC 전체 화면과 창을 바꿀 수 있어요. 영상 보는 중에도 전체 화면·창을 고르면 영상이 멈추고 바로 바뀌어요. 창은 최대 \(session.windowMax)개까지 고를 수 있어요(고른 차례가 자리).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(session.pcState.hasPowerAPI
                         ? "절전모드는 PC 화면을 검게 덮고 보내기를 쉬어요. PC에서 아무 키나 마우스를 누르거나 위 [절전 해제]를 누르면 돌아와요."
                         : "지금 PC는 구버전이라 [절전모드]를 누르면 예전 대기모드(창을 PC로 돌려보냄)로 바뀌어요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if session.windowsLoaded {
                        if session.windows.isEmpty {
                            Text("고를 창이 없어요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: 6) {
                                ForEach(session.windows) { window in
                                    windowRow(window)
                                }
                            }
                            if !session.selectedWindowIDs.isEmpty {
                                soundPicker
                                Button {
                                    session.sendSelectedWindows()
                                } label: {
                                    Label("선택한 창 \(session.selectedWindowIDs.count)개 보내기",
                                          systemImage: "rectangle.split.2x2")
                                        .font(.footnote.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 34)
                                }
                                .buttonStyle(.borderedProminent)
                                .accessibilityLabel("선택한 창 보내기")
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

    private func selectionIndex(_ id: String) -> Int? {
        session.selectedWindowIDs.firstIndex(of: id)
    }

    private func windowRow(_ window: PCWindow) -> some View {
        let index = selectionIndex(window.id)
        return Button {
            session.toggleWindowSelection(window.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: index != nil ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(index != nil ? Color.blue : Color.secondary)
                if let index = index {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.blue))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(window.title.isEmpty ? window.name : window.title)
                        .font(.footnote)
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    Text(window.name + (window.small ? " · 최소화됨" : ""))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let sent = window.sent, sent > 0 {
                    Text("자리 \(sent)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                } else if window.now {
                    Text("지금")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.blue)
                }
                if window.sound {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(index != nil ? Color.blue.opacity(0.10) : Color(.secondarySystemBackground))
            )
        }
        .buttonStyle(.plain)
    }

    private var soundPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("소리는 어느 창으로?")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(session.selectedWindowIDs.indices), id: \.self) { index in
                        let id = session.selectedWindowIDs[index]
                        let title = session.windows.first(where: { $0.id == id })?.title ?? ""
                        Button {
                            session.setSoundWindow(id)
                        } label: {
                            Text("\(index + 1). \(title.isEmpty ? "창" : String(title.prefix(12)))")
                                .font(.caption.weight(session.soundWindowID == id ? .bold : .regular))
                                .foregroundStyle(session.soundWindowID == id ? Color.white : Color.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(session.soundWindowID == id ? Color.blue : Color(.secondarySystemBackground))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 6. 화면 (원본 비율 · 가득 채우기 · 늘리기 + 회전 + PC 화면 송출 설정, 컴팩트 탭)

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

    private var summary: String {
        var parts = [session.fitMode.label]
        if !session.pcState.screenRes.isEmpty { parts.append(session.pcState.screenRes) }
        if session.pcState.screenFps > 0 { parts.append("\(session.pcState.screenFps)fps") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        CompactCard(title: "화면", systemImage: "rectangle.inset.filled",
                    summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("화면 비율", selection: $session.fitMode) {
                    ForEach(VideoFitMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                // v0.3.4 (#5) — PC 화면(screen) 송출 화질 조절(`/screen-settings` · PC v0.10.2+).
                if !session.pcState.screenResPresets.isEmpty {
                    screenSettingsSection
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

    @ViewBuilder
    private var screenSettingsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("PC 화면 송출 설정")
                    .font(.caption.weight(.semibold))
                if session.pcState.fpsReal > 0 {
                    Text("· 실제 \(session.pcState.fpsReal)fps")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if !session.pcState.screenResPresets.isEmpty {
                presetRow(title: "해상도",
                          options: session.pcState.screenResPresets,
                          selected: session.pcState.screenRes) { value in
                    session.setScreenSetting("res", value)
                }
            }
            if !session.pcState.screenFpsPresets.isEmpty {
                presetRow(title: "FPS",
                          options: session.pcState.screenFpsPresets.map { String($0) },
                          selected: String(session.pcState.screenFps)) { value in
                    session.setScreenSetting("fps", value)
                }
            }
            if !session.pcState.screenQualityPresets.isEmpty {
                presetRow(title: "화질",
                          options: session.pcState.screenQualityPresets,
                          selected: session.pcState.screenQuality) { value in
                    session.setScreenSetting("quality", value)
                }
            }
            Text("PC 화면은 보는 기기가 다 같이 써서, 바꾸면 잠깐 깜빡이고 TV 도 같이 바뀌어요. TV 가 보고 있으면 거절돼요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private func presetRow(title: String, options: [String], selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(options, id: \.self) { option in
                        Button {
                            if option != selected { onPick(option) }
                        } label: {
                            Text(option)
                                .font(.caption.weight(selected == option ? .bold : .regular))
                                .foregroundStyle(selected == option ? Color.white : Color.primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule().fill(selected == option ? Color.blue : Color(.secondarySystemBackground))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 6b. 영상 모드 (부드러운 · 즉각 · PC v0.10.3)

struct VideoModeCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    var body: some View {
        CompactCard(title: "영상 모드", systemImage: "speedometer",
                    summary: session.streamMode.shortLabel, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("영상 모드", selection: Binding(get: { session.streamMode },
                                                    set: { session.setStreamMode($0) })) {
                    ForEach(StreamMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(session.streamMode == .smooth
                     ? "부드러운 영상 모드 — 0.5초쯤 모아 두고 소리를 끊지 않아요. 조작 반응은 0.5초쯤 늦어요. (기본·추천)"
                     : "즉각 모드 — 그림 간격+20ms(60fps 약 37ms · 30fps 약 53ms)만 모아 바로 보여 줘요. 밀리면 최신 그림으로 건너뛰어요. 와이파이가 흔들리면 소리가 끊길 수 있어요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !session.pcState.hasStreamModes {
                    Text("PC v0.10.3 부터 고를 수 있어요. 지금 PC 는 이 설정을 모르면 예전 방식대로 보내요.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
            }
        }
    }
}

// MARK: - 7. 소리 (컴팩트 탭 · 음소거는 카드 안 왼쪽에)

struct SoundCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false

    private var summary: String {
        if session.muted { return "음소거됨" }
        if !session.hasAudio { return "PC 소리 없음" }
        return ""
    }

    var body: some View {
        CompactCard(title: "소리", systemImage: "speaker.wave.2", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                Button {
                    session.muted.toggle()
                } label: {
                    Label(session.muted ? "음소거 해제" : "음소거",
                          systemImage: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(session.muted ? Color.red : Color.accentColor)

                // v0.3.6 · PC v0.10.4 (#807-2) — 수신 기기에서만 소리(PC 스피커 끄기).
                if session.pcState.hasSoundToSetting {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: Binding(get: { session.pcState.screenSoundTo == "device" },
                                             set: { session.setSoundToDevice($0) })) {
                            Text("수신 기기에서만 소리 (PC 스피커 끄기)")
                                .font(.footnote.weight(.medium))
                        }
                        .tint(Color.accentColor)
                        if !session.pcState.screenSoundToNote.isEmpty {
                            Text(session.pcState.screenSoundToNote)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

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
                    Text("AirPlay — 소리는 스피커로 · 링크 영상은 TV 화면까지")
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
}

// MARK: - 8. 밖에서 쓰기 (임시 외부 주소 · PC v0.10.4 · v0.3.6)

/// v0.3.6 · PC v0.10.4 (#807-7, #809) — 앱 안에서 임시 외부 주소(밖에서 쓰기)를 켜고 끈다.
/// - `/state.door = {phase, left, most, can}` (집·밖 모두) · `/state.outside = {left, most}` (밖에서 들어온 앱에만)
/// - `POST /outside` `d=state|open(min=15|30|60|240)|close|code`
/// - 집 안 와이파이의 앱만 열기·새 코드가 된다. 밖에서 들어온 앱은 남은 시간 보기와 닫기만.
struct OutsideCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false
    @State private var now = Date()
    @State private var showOutsideCloseConfirm = false
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    static let durations: [Int] = [15, 30, 60, 240]

    static func durationLabel(_ minutes: Int) -> String {
        switch minutes {
        case 240: return "4시간"
        case 60: return "1시간"
        default: return "\(minutes)분"
        }
    }

    private var isOutsideConnection: Bool { session.connection?.isOutside == true }
    private var phase: String { session.outsideControlPhase }
    private var remaining: Int { session.outsideControlRemaining(now: now) }

    private var summary: String {
        switch phase {
        case "open": return "켜짐 · \(ConnectionCard.clock(remaining))"
        case "opening": return "여는 중…"
        default: return ""
        }
    }

    /// QR 에 들어가는 꼴: `https://주소#dc=1&c=코드8자` (첫 화면의 '밖 주소로 연결' 칸에 그대로 넣어도 된다).
    private var shareLink: String {
        let addr = session.outsideControlAddress
        let code = session.outsideControlCode
        guard !addr.isEmpty, !code.isEmpty else { return addr }
        if addr.contains("#") { return addr }
        return "\(addr)#dc=1&c=\(code)"
    }

    var body: some View {
        CompactCard(title: "밖에서 쓰기", systemImage: "globe", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                content
            }
        }
        .onReceive(ticker) { date in now = date }
        .onChange(of: expanded) { open in
            if open { session.refreshOutsideState(quiet: false) }
        }
        .onChange(of: phase) { newPhase in
            if expanded && newPhase == "open" { session.refreshOutsideState() }
        }
        .alert("밖 주소 닫기", isPresented: $showOutsideCloseConfirm) {
            Button("닫기", role: .destructive) { session.closeOutside() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 앱은 밖 주소로 연결돼 있어요. 닫으면 이 연결도 끊기고, PC에서 새 주소를 열어야 다시 들어올 수 있어요.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if phase == "opening" {
            HStack(alignment: .top, spacing: 8) {
                ProgressView().controlSize(.small)
                Text(session.outsideControlStep.isEmpty
                     ? "밖 주소를 여는 중… (터널 연결을 확인하고 있어요 · 2~3분 걸려요)"
                     : session.outsideControlStep)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = session.outsideControlNote, !note.isEmpty {
                errorRow(note)
            }
            if !isOutsideConnection {
                closeButton(title: "여기서 그만두기")
            }
        } else if phase == "open" {
            openContent
        } else {
            offContent
        }

        if !session.outsideControlHint.isEmpty {
            Text(session.outsideControlHint)
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if phase != "opening", let note = session.outsideControlNote, !note.isEmpty {
            // v0.3.7 — /state.door.why 와 같은 문구면 두 번 보여 주지 않는다.
            let whyText = session.outsideControlWhy.trimmingCharacters(in: .whitespacesAndNewlines)
            if !(!whyText.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines) == whyText) {
                errorRow(note)
            }
        }
    }

    // MARK: 꺼짐

    @ViewBuilder
    private var offContent: some View {
        if isOutsideConnection {
            Text("밖에서 쓰기가 꺼져 있어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("PC 덕캐스트를 잠깐 밖(LTE·다른 와이파이)에서도 열 수 있게 임시 주소를 만들어요. 집 안 와이파이의 앱에서만 열고 새 코드를 받을 수 있고, 들어올 때는 8자리 코드와 PC 화면 PIN 이 있어야 해요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(OutsideCard.durations, id: \.self) { minutes in
                    Button {
                        session.openOutside(minutes: minutes)
                    } label: {
                        Text(OutsideCard.durationLabel(minutes))
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!session.outsideControlCan || session.outsideControlBusy)
                    .opacity(session.outsideControlCan ? 1 : 0.45)
                    .accessibilityLabel("밖에서 쓰기 \(OutsideCard.durationLabel(minutes)) 동안 켜기")
                }
            }
            if !session.outsideControlCan {
                // v0.3.7 · PC v0.10.5 (규격 가) — /state.door.why 로 can 이 false 인 까닭을 버튼 바로 아래에 즉시 보여 준다.
                let whyText = session.outsideControlWhy.trimmingCharacters(in: .whitespacesAndNewlines)
                // v0.3.6 · #812 — PC 가 d=state 의 error 로 까닭을 주면 그 문구만 보여 주고, 기본 안내는 error 가 없을 때만 띄운다.
                let errorText = (session.outsideControlNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !whyText.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "hourglass")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Text(whyText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                } else if errorText.isEmpty {
                    Text("지금은 PC에서 열 수 없어요. PC 덕캐스트 화면이 잠겨 있거나 송출이 꺼져 있을 수 있어요.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.outsideControlBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("여는 중…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 켜짐

    @ViewBuilder
    private var openContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer")
                .foregroundStyle(.orange)
            Text("남은 시간 \(ConnectionCard.clock(remaining))")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            if session.outsideControlMost > 0 {
                Text("(최대 \(max(1, session.outsideControlMost / 60))분)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                session.refreshOutsideState(quiet: false)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("밖에서 쓰기 상태 새로고침")
        }

        if !isOutsideConnection {
            if session.outsideControlAddress.isEmpty || session.outsideControlCode.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("주소·코드를 받아오는 중…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                addressRow
                codeRow
                Button {
                    UIPasteboard.general.string = shareLink
                    session.showNotice("밖 주소+코드를 복사했어요")
                } label: {
                    Label("주소+코드 한 번에 복사", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(shareLink.isEmpty)
            }
            if session.outsideControlUsed {
                Label("이 코드는 이미 썼어요. [새 코드]를 받아 다시 보여 주세요.", systemImage: "exclamationmark.circle")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                newCodeButton
                closeButton(title: "밖에서 쓰기 끄기")
            }
        } else {
            Text("PC 화면과 글자는 클라우드플레어 서버를 거쳐요. 데이터는 1080p 30fps 한 시간에 1.7GB쯤(720p 0.75GB) 들어요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            closeButton(title: "밖에서 쓰기 끄기")
        }
    }

    @ViewBuilder
    private var newCodeButton: some View {
        if session.outsideControlUsed {
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.orange)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        } else {
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        }
    }

    private func closeButton(title: String) -> some View {
        Button(role: .destructive) {
            if isOutsideConnection {
                showOutsideCloseConfirm = true
            } else {
                session.closeOutside()
            }
        } label: {
            Label(title, systemImage: "xmark.circle")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .disabled(session.outsideControlBusy)
    }

    private var addressRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("주소")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(session.outsideControlAddress)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = session.outsideControlAddress
                session.showNotice("밖 주소를 복사했어요")
            } label: {
                Label("복사", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
    }

    private var codeRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("코드")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(session.outsideControlCode)
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = session.outsideControlCode
                session.showNotice("코드를 복사했어요")
            } label: {
                Label("복사", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
    }

    private func errorRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

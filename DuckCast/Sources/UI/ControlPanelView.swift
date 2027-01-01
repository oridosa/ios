import SwiftUI
import UIKit
import Combine
import UniformTypeIdentifiers
import CoreImage
import CoreImage.CIFilterBuiltins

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
                // v0.3.9 — 접기/펴기를 애니메이션 없이 바로 바꿉니다. `withAnimation` 중에 /state 폴링으로 화면이 다시 그려지면
                // 닫은 카드 내용이 그대로 남아 "튀어나와 안 가려지는" 증상이 있었다. `.clipped()` 로 카드 밖으로도 삐져나오지 않는다.
                expanded.toggle()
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
        .clipped()
    }
}

/// v0.3.8 — 도구 패널 카드의 고유 ID. 사용자가 순서를 바꾸고 UserDefaults 에 기억한다.
enum ToolCardID: String, CaseIterable, Identifiable {
    case connection
    case control
    case clipboard
    case media
    case windows
    case display
    case videoMode
    case sound
    case outside

    var id: String { rawValue }

    var title: String {
        switch self {
        case .connection: return "연결 정보"
        case .control: return "제어"
        case .clipboard: return "클립보드"
        case .media: return "영상 · 재생목록 · 파일"
        case .windows: return "화면 전환"
        case .display: return "화면"
        case .videoMode: return "영상 모드"
        case .sound: return "소리"
        case .outside: return "밖에서 쓰기"
        }
    }

    var systemImage: String {
        switch self {
        case .connection: return "wifi"
        case .control: return "hand.tap"
        case .clipboard: return "doc.on.clipboard"
        case .media: return "play.rectangle.on.rectangle"
        case .windows: return "macwindow"
        case .display: return "rectangle.inset.filled"
        case .videoMode: return "speedometer"
        case .sound: return "speaker.wave.2"
        case .outside: return "globe"
        }
    }
}

/// v0.3.8 — 도구 카드 순서(UserDefaults `duckcast.toolOrder`). 앱을 다시 켜도 그대로 유지된다.
final class ToolPanelOrderStore: ObservableObject {
    static let defaultsKey = "duckcast.toolOrder"
    @Published var order: [ToolCardID]
    @Published var editing = false

    init() {
        order = ToolPanelOrderStore.load()
    }

    static func load() -> [ToolCardID] {
        let saved = UserDefaults.standard.stringArray(forKey: defaultsKey) ?? []
        var result: [ToolCardID] = []
        for raw in saved {
            if let id = ToolCardID(rawValue: raw), !result.contains(id) { result.append(id) }
        }
        // 새로 생긴 카드는 기본 순서대로 뒤에 붙인다.
        for id in ToolCardID.allCases where !result.contains(id) { result.append(id) }
        return result
    }

    func save() {
        UserDefaults.standard.set(order.map { $0.rawValue }, forKey: ToolPanelOrderStore.defaultsKey)
    }

    func move(_ id: ToolCardID, direction: Int) {
        guard let from = order.firstIndex(of: id) else { return }
        let to = from + direction
        guard to >= 0, to < order.count else { return }
        withAnimation(.easeInOut(duration: 0.15)) { order.swapAt(from, to) }
        save()
    }

    func move(id: ToolCardID, to target: ToolCardID) {
        guard let from = order.firstIndex(of: id), let to = order.firstIndex(of: target), from != to else { return }
        withAnimation(.easeInOut(duration: 0.15)) {
            let item = order.remove(at: from)
            order.insert(item, at: to)
        }
        save()
    }

    func reset() {
        withAnimation(.easeInOut(duration: 0.15)) { order = ToolCardID.allCases }
        save()
    }
}

/// v0.3.8 — 순서 편집 모드에서 카드 손잡이를 다른 카드 위로 끌면 그 자리로 옮긴다.
struct ToolCardDropDelegate: DropDelegate {
    let item: ToolCardID
    @Binding var dragging: ToolCardID?
    let store: ToolPanelOrderStore

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropEntered(info: DropInfo) {
        guard let dragging = dragging, dragging != item else { return }
        store.move(id: dragging, to: item)
    }
    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// 아이패드 오른쪽 사이드바와 아이폰 도구 시트가 함께 쓰는 패널 내용.
///
/// v0.3.4 — 왼쪽 위 숨김 메뉴로 `새로고침·제어모드·마우스패드·잠금모드·대기모드·연결끊기` 가 옮겨 가서
/// 여기 위쪽 도구 모음은 한 줄(`덕캐스트 도구   접기`)로 줄였다.
/// v0.3.8 — 패널 전체가 매끄럽게 스크롤되고, `[순서 편집]` 으로 카드 순서를 자유롭게 바꿔 기억한다
/// (`[기본값 복원]`). `영상 바로 재생` 과 `재생목록 · 파일` 은 한 카드(`MediaShortcutCard`)로 합쳤다.
struct ControlPanelView: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var inputBarVisible: Bool
    var onKeyboardButton: (() -> Void)? = nil
    var onCollapse: (() -> Void)? = nil
    @State private var showFiles = false
    /// v0.3.3 — 재생목록 모델을 클립보드 카드와 영상 바로 재생 카드가 함께 쓴다.
    @StateObject private var playlistModel = MediaPlaylistModel()
    /// v0.3.8 — 도구 카드 순서(사용자 배치 · UserDefaults 저장).
    @StateObject private var orderStore = ToolPanelOrderStore()
    @State private var draggingCard: ToolCardID? = nil

    var body: some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(spacing: 12) {
                header
                if orderStore.editing { editHint }
                ForEach(orderStore.order) { id in
                    if isVisible(id) {
                        cardSlot(id)
                    }
                }
            }
            .padding(.horizontal, 14)
            // v0.3.9 — 아이패드 상단 상태표시줄(배터리·Wi-Fi) 바로 아래에 `> 접기` 가 너무 바짝 붙지 않게 위쪽 여백을 +8pt.
            .padding(.top, 22)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showFiles, onDismiss: { session.refreshTick += 1 }) {
            FilesSheet()
        }
    }

    // MARK: v0.3.8 — 머리말 · 순서 편집

    private var header: some View {
        HStack(spacing: 8) {
            Text("덕캐스트 도구")
                .font(.headline)
            Spacer(minLength: 0)
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { orderStore.editing.toggle() }
            } label: {
                Label(orderStore.editing ? "순서 완료" : "순서 편집",
                      systemImage: orderStore.editing ? "checkmark" : "arrow.up.arrow.down")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(orderStore.editing ? Color.accentColor : Color.secondary)
            .accessibilityLabel(orderStore.editing ? "순서 편집 끝내기" : "도구 순서 편집하기")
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
    }

    private var editHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("카드 손잡이(≡)를 끌어 다른 카드 위에 놓거나 ▲▼ 를 눌러 순서를 바꿔요. 바꾼 순서는 바로 기억돼요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(role: .destructive) {
                orderStore.reset()
            } label: {
                Label("기본값 복원", systemImage: "arrow.counterclockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemBackground)))
    }

    private func isVisible(_ id: ToolCardID) -> Bool {
        switch id {
        case .clipboard: return session.pcState.hasClipboardAPI
        case .outside: return session.pcState.hasOutsideAPI
        default: return true
        }
    }

    @ViewBuilder
    private func cardSlot(_ id: ToolCardID) -> some View {
        VStack(spacing: 6) {
            if orderStore.editing { reorderBar(id) }
            cardView(id)
                // 편집 중에는 카드 내용(버튼·입력칸)을 못 누르게 해 끌기·화살표에 집중한다.
                .allowsHitTesting(!orderStore.editing)
        }
        .onDrop(of: [.text], delegate: ToolCardDropDelegate(item: id, dragging: $draggingCard, store: orderStore))
    }

    private func reorderBar(_ id: ToolCardID) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal")
                    .font(.caption.weight(.bold))
                Text(id.title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
            .onDrag {
                draggingCard = id
                return NSItemProvider(object: id.rawValue as NSString)
            }
            Spacer(minLength: 0)
            Button {
                orderStore.move(id, direction: -1)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .disabled(orderStore.order.firstIndex(of: id) == 0)
            .accessibilityLabel("\(id.title) 위로")
            Button {
                orderStore.move(id, direction: 1)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .disabled(orderStore.order.firstIndex(of: id) == orderStore.order.count - 1)
            .accessibilityLabel("\(id.title) 아래로")
        }
    }

    @ViewBuilder
    private func cardView(_ id: ToolCardID) -> some View {
        switch id {
        case .connection:
            ConnectionCard()
        case .control:
            ControlCard(inputBarVisible: $inputBarVisible, onKeyboardButton: onKeyboardButton)
        case .clipboard:
            ClipboardCard(model: playlistModel)
        case .media:
            MediaShortcutCard(model: playlistModel, showFiles: $showFiles)
        case .windows:
            WindowsCard()
        case .display:
            DisplayCard()
        case .videoMode:
            VideoModeCard()
        case .sound:
            SoundCard()
        case .outside:
            OutsideCard()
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
                // v0.3.9 — 애니메이션 없이 즉시 토글(CompactCard 와 같은 이유).
                expanded.toggle()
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
        .clipped()
        .onAppear { session.refreshExternalDisplay() }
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
            // v0.3.12 빌드 21 — AirPlay 화면 미러링 진단: 외부 디스플레이 씬을 받았는지·TV 창을 띄웠는지 1줄.
            Text(session.externalSceneDiagnostic)
                .font(.caption2)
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
                // v0.3.11 빌드 18 · 클로드 #859 (규격 다) — `/state.screen.quick` 이 있을 때만 `압축 12ms · GPU` 형태로 보여 준다.
                if let quick = session.pcState.quickSummary {
                    Text(quick)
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
        if state.resting {
            return "PC 모니터가 어두운 모드예요 (PC 화면 쉬는 중)"
        }
        if state.sleeping {
            return "PC가 절전모드예요 (PC 화면 어두워짐)"
        }
        if state.brightOn {
            return "PC 모니터를 어둡게 해 두었어요"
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

    /// v0.3.12 빌드 22 — 제어 단축키를 **3줄 · 4 / 5 / 5 대칭**으로 묶는다(사용자 확정 배치).
    /// 1줄(탐색 · 4): 뒤로 · 앞으로 · 새로고침 · 주소창
    /// 2줄(탭 · 5): 이전 탭 · 다음 탭 · 새 탭 · 탭 복원 · 탭 닫기
    /// 3줄(조작 · 5): Esc · 복사 · 되돌리기 · 다시하기 · 캡쳐
    /// (v0.3.3 · PC v0.10.2 — `/state.control.keys` 에 있는 것만 보인다. v0.3.12 · PC v0.10.10 — 탭·주소창·새로고침 단축키.)
    private let shortcutRows: [[Shortcut]] = [
        [
            Shortcut(id: "Alt+ArrowLeft", title: "뒤로", key: "Alt+ArrowLeft", accessible: "뒤로 가기 (Alt+←)", symbol: "arrow.left"),
            Shortcut(id: "Alt+ArrowRight", title: "앞으로", key: "Alt+ArrowRight", accessible: "앞으로 가기 (Alt+→)", symbol: "arrow.right"),
            Shortcut(id: "Ctrl+R", title: "새로고침", key: "Ctrl+R", accessible: "새로고침 (Ctrl+R)", symbol: "arrow.clockwise"),
            Shortcut(id: "Ctrl+L", title: "주소창", key: "Ctrl+L", accessible: "주소창 (Ctrl+L)", symbol: "magnifyingglass"),
        ],
        [
            Shortcut(id: "Ctrl+Shift+Tab", title: "이전 탭", key: "Ctrl+Shift+Tab", accessible: "이전 탭 (Ctrl+Shift+Tab)", symbol: "chevron.left"),
            Shortcut(id: "Ctrl+Tab", title: "다음 탭", key: "Ctrl+Tab", accessible: "다음 탭 (Ctrl+Tab)", symbol: "chevron.right"),
            Shortcut(id: "Ctrl+T", title: "새 탭", key: "Ctrl+T", accessible: "새 탭 (Ctrl+T)", symbol: "plus"),
            Shortcut(id: "Ctrl+Shift+T", title: "탭 복원", key: "Ctrl+Shift+T", accessible: "닫은 탭 복원 (Ctrl+Shift+T)", symbol: "plus.square.on.square"),
            Shortcut(id: "Ctrl+W", title: "탭 닫기", key: "Ctrl+W", accessible: "탭 닫기 (Ctrl+W)", symbol: "xmark"),
        ],
        [
            Shortcut(id: "Escape", title: "Esc", key: "Escape", accessible: "Esc", symbol: nil),
            // v0.3.12 빌드 22 — 복사(Ctrl+C · PC `CHORDS` 의 `Ctrl+C`). PC 클립보드가 바뀌면 앱 클립보드에도 들어온다.
            Shortcut(id: "Ctrl+C", title: "복사", key: "Ctrl+C", accessible: "복사 (Ctrl+C)", symbol: "doc.on.doc"),
            Shortcut(id: "Ctrl+Z", title: "되돌리기", key: "Ctrl+Z", accessible: "되돌리기 (Ctrl+Z)", symbol: "arrow.uturn.backward"),
            Shortcut(id: "Ctrl+Y", title: "다시하기", key: "Ctrl+Y", accessible: "다시하기 (Ctrl+Y)", symbol: "arrow.uturn.forward"),
            Shortcut(id: "Win+Shift+S", title: "캡쳐", key: "Win+Shift+S", accessible: "화면 캡처 (Win+Shift+S)", symbol: "camera.viewfinder"),
        ],
    ]

    /// PC 가 지금 누를 수 있다고 알려 준(`/state.control.keys`) 것만 남긴 줄들. 빈 줄은 뺀다.
    private var availableShortcutRows: [[Shortcut]] {
        let keys = session.pcState.controlKeys
        return shortcutRows.map { row in row.filter { keys.contains($0.key) } }.filter { !$0.isEmpty }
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
                    Text("PC 모니터가 어두운 모드예요. 화면 전환 카드의 [밝게]나 PC 전체 화면·창을 고르면 이어져요.")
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

                let rows = availableShortcutRows
                if !rows.isEmpty {
                    // v0.3.12 빌드 22 — 컴팩트 버튼(높이 34pt)을 3줄 · 4 / 5 / 5 로 균형 있게 배치.
                    VStack(spacing: 5) {
                        ForEach(rows.indices, id: \.self) { index in
                            HStack(spacing: 5) {
                                ForEach(rows[index]) { item in
                                    shortcutButton(item)
                                }
                            }
                        }
                    }
                } else if session.controlEnabled && session.pcState.mode != "media" && !session.pcState.resting && !session.pcState.sleeping {
                    Text("PC에서 제어를 켜면 되돌리기 · 새 탭 · 주소창 같은 단축키가 여기 나타나요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func shortcutButton(_ item: Shortcut) -> some View {
        Button {
            // v0.3.12 빌드 22 — 누를 때 촉각(제어가 켜져 있고 PC 가 허락한 상태일 때만).
            if session.controlEnabled && session.pcState.controlAllowed {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            session.sendKey(item.key)
        } label: {
            VStack(spacing: 1) {
                if let symbol = item.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 12, weight: .semibold))
                    Text(item.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                } else {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(.horizontal, 2)
        }
        .buttonStyle(CompactShortcutButtonStyle())
        .accessibilityLabel(item.accessible)
    }
}

/// v0.3.12 빌드 22 — `제어` 카드 단축키 버튼. 큰 캡슐(`.bordered`) 패딩을 걷어 내고
/// 한 줄에 4~5개가 균형 있게 들어가는 컴팩트 버튼(높이 34pt · 아이콘 12pt · 글자 10.5pt).
private struct CompactShortcutButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.accentColor)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.24 : 0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.22), lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 3. 클립보드 (별도 컴팩트 탭 · PC v0.10.2 → v0.3.12 · PC v0.10.10 규격 다)

/// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 앱 `클립보드` 카드.
/// - `texts`: 최근 5개 글(검수 코드 같은 비밀 글은 `비밀일 수 있는 글 · N자`). 글자 없는 복사 아이콘(`doc.on.doc`)
///   하나로 `UIPasteboard.general.string` 에 복사(누르면 잠깐 `checkmark`). 비밀 글은 [보기]로 내용을 펼쳐 본다.
/// - `images`: 최신 2장 썸네일 + 복사 아이콘 — 원본(`w` 없이)을 받아 `UIPasteboard.general.image` 에 복사.
/// - `items`: 틀 수 있는 링크 — 재생·재생목록 담기·붙여넣기를 아이콘 버튼으로 간결하게.
struct ClipboardCard: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var model: MediaPlaylistModel
    @State private var expanded = false
    /// 복사 직후 잠깐 `checkmark` 로 바뀐 항목.
    @State private var copiedTextId: String?
    @State private var copiedImageId: String?
    @State private var copiedLinkId: String?
    /// 비밀 글 내용을 펼쳐 볼 항목.
    @State private var revealedTextIds = Set<String>()
    @State private var revealingId: String?

    private var hasAny: Bool {
        !session.clipItems.isEmpty || !session.clipTexts.isEmpty || !session.clipImages.isEmpty
    }

    var body: some View {
        CompactCard(title: "클립보드", systemImage: "doc.on.clipboard",
                    summary: clipSummary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("PC에서 복사·캡처한 글과 이미지 · 30분 뒤 사라져요")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        session.refreshClipboard()
                        loadThumbs()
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
                if session.clipLoading && !hasAny {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("PC에서 복사한 글을 불러오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if !hasAny && !session.clipOn {
                    Text("PC 덕캐스트에서 'PC에서 복사한 내용을 아이패드 앱에 보여 주기'가 꺼져 있어요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !hasAny {
                    Text("PC에서 글을 복사(Ctrl+C)하거나 화면을 캡처하면 여기에 떠요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    if !session.clipTexts.isEmpty { textsSection }
                    if !session.clipImages.isEmpty { imagesSection }
                    if !session.clipItems.isEmpty { linksSection }
                }
            }
        }
        .onChange(of: expanded) { open in
            if open {
                session.refreshClipboard()
                loadThumbs()
            }
        }
        .onChange(of: session.clipImages) { _ in loadThumbs() }
        .onReceive(session.$refreshTick.dropFirst()) { _ in
            if expanded { session.refreshClipboard(silent: true) }
        }
    }

    private var clipSummary: String {
        guard session.clipLoaded else { return "" }
        var parts: [String] = []
        if !session.clipTexts.isEmpty { parts.append("글 \(session.clipTexts.count)") }
        if !session.clipImages.isEmpty { parts.append("이미지 \(session.clipImages.count)") }
        if !session.clipItems.isEmpty { parts.append("링크 \(session.clipItems.count)") }
        return parts.isEmpty ? "0개" : parts.joined(separator: " · ")
    }

    private func loadThumbs() {
        let images = session.clipImages
        guard !images.isEmpty else { return }
        Task { @MainActor in
            for image in images { session.loadClipThumbnail(image) }
        }
    }

    // MARK: 글(texts)

    private var textsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("글")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            ForEach(session.clipTexts) { item in
                textRow(item)
            }
        }
    }

    private func textRow(_ item: PCClipTextItem) -> some View {
        let revealed = revealedTextIds.contains(item.id) ? session.clipTextData[item.id] : nil
        let showingSecret = (item.secret || item.preview.isEmpty) && revealed == nil
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let revealed = revealed {
                    Text(revealed)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else if showingSecret {
                    Label(item.displayText, systemImage: "lock.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(item.displayText)
                        .font(item.link.isEmpty ? .system(size: 12, design: .monospaced) : .footnote)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text(ageText(item.age))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if !item.link.isEmpty {
                    session.linkDraft = item.link
                    session.showNotice("링크 칸에 채웠어요")
                }
            }

            VStack(spacing: 6) {
                if item.secret || (item.preview.isEmpty && item.needsFetch) {
                    Button {
                        reveal(item)
                    } label: {
                        if revealingId == item.id {
                            ProgressView().controlSize(.small).frame(width: 30, height: 30)
                        } else {
                            Image(systemName: revealed != nil ? "eye.slash" : "eye")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 30)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(revealed != nil ? "글 내용 숨기기" : "글 내용 보기")
                }
                if !item.link.isEmpty {
                    Button {
                        playLinkText(item.link)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.blue)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.busy)
                    .accessibilityLabel("링크 바로 재생")
                }
                copyIconButton(copied: copiedTextId == item.id, label: "글 복사") {
                    copyText(item)
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    private func reveal(_ item: PCClipTextItem) {
        if revealedTextIds.contains(item.id) {
            revealedTextIds.remove(item.id)
            return
        }
        revealingId = item.id
        Task { @MainActor in
            let text = await session.clipFullText(for: item)
            revealingId = nil
            if text != nil { revealedTextIds.insert(item.id) }
        }
    }

    private func copyText(_ item: PCClipTextItem) {
        Task { @MainActor in
            let ok = await session.copyClipText(item)
            guard ok else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.showNotice("글을 복사했어요")
            copiedTextId = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                if copiedTextId == item.id { copiedTextId = nil }
            }
        }
    }

    private func playLinkText(_ url: String) {
        let basePlayId = session.pcState.playId
        session.linkDraft = url
        Task {
            let ok = await model.playLink(url: url)
            await MainActor.run {
                if ok {
                    session.notePlayedURL(url, fromPlayId: basePlayId)
                    session.pollState()
                    session.pollStateBurst()
                }
            }
        }
    }

    // MARK: 이미지(images · 최신 2장)

    private var imagesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("이미지")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            ForEach(session.clipImages) { image in
                imageRow(image)
            }
        }
    }

    private func imageRow(_ image: PCClipImage) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                if let data = session.clipImageThumbs[image.id], let picture = UIImage(data: data) {
                    Image(uiImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color(.tertiarySystemBackground)
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .frame(width: 84, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(image.width > 0 && image.height > 0 ? "\(image.width)×\(image.height) PNG" : "캡처 이미지")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(image.bytes > 0 ? "\(ageText(image.age)) · \(byteText(image.bytes))" : ageText(image.age))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            copyIconButton(copied: copiedImageId == image.id, label: "이미지 복사") {
                copyImage(image)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    private func copyImage(_ image: PCClipImage) {
        Task { @MainActor in
            let ok = await session.copyClipImage(image)
            guard ok else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.showNotice("이미지를 복사했어요")
            copiedImageId = image.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                if copiedImageId == image.id { copiedImageId = nil }
            }
        }
    }

    // MARK: 링크(items · 틀 수 있는 링크)

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !session.clipTexts.isEmpty {
                Text("틀 수 있는 링크")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            ForEach(session.clipItems) { item in
                linkRow(item)
            }
        }
    }

    private func linkRow(_ item: PCClipItem) -> some View {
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

            HStack(spacing: 8) {
                Button {
                    play(item)
                } label: {
                    Label("링크 재생", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.busy)
                .accessibilityLabel("링크 재생 — \(item.title.isEmpty ? item.url : item.title)")

                Button {
                    add(item)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.busy)
                .accessibilityLabel("재생목록에 넣기")

                copyIconButton(copied: copiedLinkId == item.id, label: "링크 복사") {
                    UIPasteboard.general.string = item.url
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.showNotice("링크를 복사했어요")
                    copiedLinkId = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        if copiedLinkId == item.id { copiedLinkId = nil }
                    }
                }

                Button {
                    session.linkDraft = item.url
                    session.showNotice("링크 칸에 붙여넣었어요")
                } label: {
                    Image(systemName: "arrow.down.doc")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("링크 칸에 붙여넣기")

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    /// v0.3.12 — 글자 없이 복사 아이콘만(`doc.on.doc`), 누르면 잠깐 `checkmark`.
    private func copyIconButton(copied: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(copied ? Color.green : Color.blue)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(.systemBackground)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(copied ? "복사됨" : label)
    }

    private func ageText(_ age: Int) -> String {
        if age < 60 { return "방금" }
        if age < 3600 { return "\(age / 60)분 전" }
        return "\(age / 3600)시간 전"
    }

    private func byteText(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes)B" }
        if bytes < 1024 * 1024 { return String(format: "%.0fKB", Double(bytes) / 1024.0) }
        return String(format: "%.1fMB", Double(bytes) / 1024.0 / 1024.0)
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

// MARK: - 5. 화면 전환 (구 보낼 것 고르기 · PC v0.9.0+ · v0.3.4 창 최대 4개)

/// v0.3.9 — `화면 전환` 카드. CompactCard 로 바꿔 접으면 버튼 3개까지 싹 가려진다(제목 줄만 남는다).
/// 버튼 순서: `전체 화면` → `창 선택` → `절전모드`.
/// - `창 선택`: 누르면 카드를 펴고 창 목록을 바로 새로 불러온다(예전 `↻` 아이콘 버튼 자리).
/// - `절전모드`: PC 가 절전모드(`sleeping`)인 동안은 버튼이 주황색으로 뚜렷하게 바뀐다.
struct WindowsCard: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var expanded = false
    /// v0.3.12 — 밝기 슬라이더가 끌리는 동안의 임시 값(손을 떼면 `POST /bright d=set`).
    @State private var brightDraft: Double = 50
    @State private var brightEditing = false

    private var summary: String {
        if session.pcState.hasBrightAPI && session.pcState.brightOn { return "모니터 어둡게" }
        if session.pcState.sleeping { return "절전 중" }
        if session.pcState.resting { return "어두운 모드" }
        if session.pcState.mode == "media" { return "영상 재생 중" }
        return ""
    }

    var body: some View {
        CompactCard(title: "화면 전환", systemImage: "macwindow", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    fullScreenButton
                    windowPickButton
                    sleepButton
                }

                tvOutputSection

                brightnessSection

                // v0.3.6 · PC v0.10.4 (#807-5) — PC 화면이 절전모드로 어두워진 상태인지 배지로 보여 준다.
                if session.pcState.sleeping {
                    Label("PC 화면 어두워짐 · 절전모드", systemImage: "moon.zzz.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.orange)
                } else if session.pcState.resting {
                    Label("PC 모니터 어두운 모드 (쉬는 중)", systemImage: "moon.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.orange)
                }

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
                    Text("창 선택을 누르면 지금 열린 창 목록을 불러와요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                // v0.3.12 빌드 21 — AirPlay 화면 미러링이 외부 디스플레이 씬(16:9 TV 창)을 받았는지 1줄 진단.
                Text(session.externalSceneDiagnostic)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: expanded) { open in
            if open && !session.windowsLoaded { session.refreshWindows(quiet: true) }
        }
        .onChange(of: session.pcState.brightLevel) { level in
            if !brightEditing, let level = level { brightDraft = Double(level) }
        }
        .onAppear {
            if let level = session.pcState.brightLevel { brightDraft = Double(level) }
            session.refreshExternalDisplay()
        }
    }

    // MARK: - v0.3.12 빌드 22 — TV 출력 방식(둘 다 · TV만 · 끄기)

    /// TV(외부 디스플레이 · AirPlay 화면 미러링 · USB-C HDMI) 출력 방식 선택.
    /// `둘 다`(기본): TV 에는 도구 없는 16:9 PC 화면만, 아이패드에는 지금과 같은 화면을 함께.
    /// `TV만`: TV 에 PC 화면만 보내고 아이패드 영상 판은 비워 마우스 패드·리모컨으로 쓴다.
    /// `끄기`: 외부 TV 로 보내지 않는다.
    private var tvOutputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("TV 출력", systemImage: "tv")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if session.externalDisplayConnected {
                    Text("TV 연결됨")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color.green)
                }
            }
            Picker("TV 출력", selection: Binding(get: { session.externalOutputMode },
                                               set: { session.setExternalOutputMode($0) })) {
                ForEach(ExternalOutputMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            Text(session.externalOutputMode.hint)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - v0.3.12 · PC v0.10.10 (클로드 #867 규격 라) — 모니터 어둡게/밝게

    /// `api.bright == 1` 이면 `POST /bright` 토글 + 밝기 슬라이더.
    /// `can == false` 면 까닭(`note`)과 기존 `resting` 상태만 깔끔하게 보여 준다.
    /// 구버전 PC(`api.bright` 없음)는 기존 `resting`(대기/어두운 모드) 토글로 연결한다.
    @ViewBuilder
    private var brightnessSection: some View {
        let state = session.pcState
        VStack(alignment: .leading, spacing: 6) {
            if state.hasBrightAPI {
                if state.brightCan == false {
                    Text(state.brightNote.isEmpty ? "이 PC에서는 앱으로 모니터 밝기를 바꿀 수 없어요." : state.brightNote)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if state.brightCan == true {
                    Button {
                        session.toggleMonitorBright()
                    } label: {
                        Label(state.brightOn ? "☀️ 모니터 밝게" : "🌙 모니터 어둡게",
                              systemImage: state.brightOn ? "sun.max.fill" : "moon.fill")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(state.brightOn ? Color.orange : Color.indigo)
                    .disabled(state.brightBusy)
                    .accessibilityLabel(state.brightOn ? "모니터 밝게" : "모니터 어둡게")
                    if let level = state.brightLevel {
                        HStack(spacing: 8) {
                            Image(systemName: "sun.min")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Slider(value: $brightDraft, in: 0...100, step: 5) { editing in
                                brightEditing = editing
                                if !editing { session.setMonitorBrightness(Int(brightDraft.rounded())) }
                            }
                            .tint(.yellow)
                            .disabled(state.brightBusy)
                            .accessibilityLabel("모니터 밝기")
                            Image(systemName: "sun.max.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("\(Int(brightDraft.rounded()))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 34, alignment: .trailing)
                        }
                    } else if !state.brightNote.isEmpty {
                        Text(state.brightNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    // can 이 null(아직 모름)이면 토글만 둔다.
                    Button {
                        session.toggleMonitorBright()
                    } label: {
                        Label(state.brightOn ? "☀️ 모니터 밝게" : "🌙 모니터 어둡게",
                              systemImage: state.brightOn ? "sun.max.fill" : "moon.fill")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.brightBusy)
                    .accessibilityLabel(state.brightOn ? "모니터 밝게" : "모니터 어둡게")
                }
            } else {
                // 구버전 PC — 기존 resting(절전/어두운 모드) 토글로 연결.
                Button {
                    session.toggleMonitorBright()
                } label: {
                    Label(state.resting || state.sleeping ? "☀️ 모니터 밝게" : "🌙 모니터 어둡게",
                          systemImage: state.resting || state.sleeping ? "sun.max.fill" : "moon.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(state.resting || state.sleeping ? "모니터 밝게" : "모니터 어둡게")
            }
        }
    }

    private var fullScreenButton: some View {
        Button {
            session.chooseWindow("full")
        } label: {
            Text("🖥 전체 화면")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("PC 전체 화면으로 전환")
    }

    /// v0.3.9 — 예전 `↻` 아이콘 버튼 자리. 이름을 붙이고, 누르면 카드를 펴면서 창 목록을 자동으로 새로 불러온다.
    private var windowPickButton: some View {
        Button {
            expanded = true
            session.refreshWindows()
        } label: {
            Label("창 선택", systemImage: "macwindow.on.rectangle")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("창 선택 — 창 목록 불러오기")
    }

    /// v0.3.9 — 절전모드가 켜져 있는 동안은 주황색 강조 버튼으로 뚜렷하게 바뀐다.
    @ViewBuilder
    private var sleepButton: some View {
        if session.pcState.sleeping {
            Button {
                session.togglePowerSleeping()
            } label: {
                Text("☀️ 절전 중 · 해제")
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.orange)
            .accessibilityLabel("절전모드 해제")
        } else {
            Button {
                session.togglePowerSleeping()
            } label: {
                Text("🌙 절전모드")
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("절전모드로 전환")
        }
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
                     : "즉각 모드 — 소리 없이 영상만 보내 가장 빠르게 보여 줘요. 소리 트랙이 없으면 시계·버퍼 없이 받는 즉시 띄워요(무버퍼).")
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
    /// v0.3.9 — 주소+코드 QR 그림. 상태가 바뀔 때만 다시 만든다(1초 카운트다운마다 새로 그리지 않게).
    @State private var qrImage: UIImage?
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// v0.3.10 · 클로드 #846-3 — 카드를 펴 둔 동안만 10초마다 상태를 새로 받는다(다른 기기가 코드를 썼을 때 QR/코드 갱신).
    private let slowTicker = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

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

    /// QR 에 들어가는 꼴: `https://주소/#dc=1&c=코드8자` (첫 화면의 '밖 주소로 연결' 칸에 그대로 넣어도 된다).
    /// v0.3.9 · PC v0.10.7 (클로드 #842) — `/outside` 응답의 `link` 가 있으면 그 글자 그대로 쓴다(없으면 구버전 PC 폴백 조합).
    private var shareLink: String {
        let link = session.outsideControlLink
        if !link.isEmpty { return link }
        let addr = session.outsideControlAddress
        let code = session.outsideControlCode
        guard !addr.isEmpty, !code.isEmpty else { return addr }
        if addr.contains("#") { return addr }
        let base = addr.hasSuffix("/") ? String(addr.dropLast()) : addr
        return "\(base)/#dc=1&c=\(code)"
    }

    var body: some View {
        CompactCard(title: "밖에서 쓰기", systemImage: "globe", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                content
            }
        }
        .onReceive(ticker) { date in now = date }
        .onReceive(slowTicker) { _ in
            // v0.3.10 · 클로드 #846-3 — 펴 둔 동안만 10초마다 새로고침(다른 기기가 코드를 쓰면 QR·코드가 바로 갱신된다).
            guard expanded, phase == "open", !isOutsideConnection, !session.outsideControlBusy else { return }
            session.refreshOutsideState()
        }
        .onAppear { refreshQR() }
        .onChange(of: expanded) { open in
            if open {
                refreshQR()
                session.refreshOutsideState(quiet: false)
            }
        }
        .onChange(of: phase) { newPhase in
            if expanded && newPhase == "open" { session.refreshOutsideState() }
            refreshQR()
        }
        .onChange(of: shareLink) { _ in refreshQR() }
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

        if !session.outsideControlHint.isEmpty && !noteShownInContent {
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

    /// v0.3.10 — 본문의 주소/코드 자리에 `note` 안내를 대신 보여 주고 있어 아래 줄에 또 쓰지 않는다.
    private var noteShownInContent: Bool {
        guard !isOutsideConnection, phase == "open", !session.outsideControlHint.isEmpty else { return false }
        if session.outsideControlAddress.isEmpty { return true }
        return session.outsideControlCode.isEmpty && !session.outsideControlUsed
    }

    /// v0.3.10 · 클로드 #846-2 — 도는 스피너 대신 PC 가 준 `note` 문구만 보여 준다(집 와이파이가 아닌데 집 주소로 붙은 앱).
    private func noteOnlyRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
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
            if session.outsideControlAddress.isEmpty {
                // 주소를 아직 못 받았을 때만 잠깐 도는 표시를 보여 준다.
                // v0.3.10 · 클로드 #846-2 — PC 가 note 를 주면(집 와이파이가 아닌데 집 주소로 붙은 앱) 스피너 대신 그 문구만.
                if !session.outsideControlHint.isEmpty {
                    noteOnlyRow(session.outsideControlHint)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("주소를 받아오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                // v0.3.9 — 주소·코드가 오면 아이패드 카드 안에 바로 QR·주소·8자리 코드를 보여 준다.
                // v0.3.9 · PC v0.10.7 (클로드 #842) — 코드는 1회용이라 쓴 뒤엔 PC 가 `code: ""`, `used: true` 를 준다.
                //   그때는 주소만 그대로 두고 코드 자리에 "이미 썼어요" + [새 코드] 만 보여 준다(무한 "받아오는 중…" 금지).
                if let image = qrImage {
                    qrView(image)
                }
                addressRow
                if !session.outsideControlCode.isEmpty {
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
                } else if session.outsideControlUsed {
                    usedCodeRow
                } else if !session.outsideControlHint.isEmpty {
                    // v0.3.10 · 클로드 #846-2 — PC 가 note 를 주면 도는 스피너 대신 그 문구만 보여 준다(무한 스피너 방지).
                    noteOnlyRow(session.outsideControlHint)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("코드를 받아오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 6) {
                if !session.outsideControlUsed { newCodeButton }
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

    /// v0.3.9 — 코드를 이미 쓴 상태(`used == true`): 코드 자리에 "이미 썼어요" 와 [새 코드] 버튼만.
    private var usedCodeRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("코드")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("이미 썼어요")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.orange)
            .controlSize(.small)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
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

    /// v0.3.9 — 주소+코드(또는 PC 가 준 `link`)가 바뀔 때만 QR 그림을 새로 만든다.
    private func refreshQR() {
        let hasTarget = !session.outsideControlAddress.isEmpty
            && (!session.outsideControlLink.isEmpty || !session.outsideControlCode.isEmpty)
        guard hasTarget else {
            if qrImage != nil { qrImage = nil }
            return
        }
        qrImage = QRCodeView.makeImage(shareLink)
    }

    private func qrView(_ image: UIImage) -> some View {
        VStack(spacing: 4) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 132, height: 132)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            Text("밖에서 아이패드로 찍으면 주소와 코드가 들어가요")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("밖에서 쓰기 QR 코드")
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

/// v0.3.9 — `CoreImage.CIQRCodeGenerator` 로 만든 QR 그림(`밖에서 쓰기` 카드 안 표시용).
/// 주소+코드(`https://주소#dc=1&c=코드8자`)를 그대로 담는다.
struct QRCodeView {
    private static let context = CIContext(options: nil)

    static func makeImage(_ text: String) -> UIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // 작은 모듈을 12배로 키워 만들고 화면에서는 `.interpolation(.none)` 으로 또렷하게 그린다.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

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
                .foregroundStyle(DuckTheme.text)
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DuckTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DuckTheme.cardStroke, lineWidth: 0.8)
        )
    }
}

/// v0.3.3 — 컴팩트 탭(접기/펼치기) 카드 껍데기. 제목 줄을 누르면 내용을 접거나 편다.
/// v0.3.4 (#10) — 모든 카드가 이 모양을 쓴다: 접기 탭은 늘 **오른쪽 위**.
/// v0.3.13 — 2번 미니멀 엣지 바: 다크 모노크롬 카드(얇은 헤어라인 보더 · 펼침 ⌄ / 접힘 ›).
///            펼침 상태는 도구창(ControlPanelView)이 가진다 — 카드 바로가기로 펼칠 수 있게.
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
                HStack(spacing: 10) {
                    Image(systemName: systemImage)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DuckTheme.text)
                        .frame(width: 22)
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(DuckTheme.text)
                    Spacer(minLength: 0)
                    if !summary.isEmpty {
                        Text(summary)
                            .font(.caption)
                            .foregroundStyle(DuckTheme.text2)
                            .lineLimit(1)
                    }
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(DuckTheme.text3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                content
                    .padding(.top, 12)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DuckTheme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(DuckTheme.cardStroke, lineWidth: 0.8)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// v0.3.13 — 도구창 6장 구조(인덕 님 확정):
/// 1. 제어 · 2. 클립보드 · 3. 재생목록 · 4. 파일 · 5. 화면 및 소리 · 6. 외부 연결.
enum ToolCardID: String, CaseIterable, Identifiable {
    case control
    case clipboard
    case playlist
    case files
    case screenSound
    case outside

    var id: String { rawValue }

    var title: String {
        switch self {
        case .control: return "제어"
        case .clipboard: return "클립보드"
        case .playlist: return "재생목록"
        case .files: return "파일"
        case .screenSound: return "화면 및 소리"
        case .outside: return "외부 연결"
        }
    }

    var systemImage: String {
        switch self {
        case .control: return "slider.horizontal.3"
        case .clipboard: return "doc.on.clipboard"
        case .playlist: return "list.bullet"
        case .files: return "folder"
        case .screenSound: return "display"
        case .outside: return "square.and.arrow.up"
        }
    }
}

/// 아이패드 오른쪽 반투명 오버레이 도구창과 아이폰 도구 시트가 함께 쓰는 패널 내용(v0.3.13).
///
/// - 카드 6장 순서 고정: 제어 · 클립보드 · 재생목록 · 파일 · 화면 및 소리 · 외부 연결.
/// - 펼침 상태는 여기서 가지고(`expandedCards`), 상·하단 단축바의 카드 바로가기(`session.requestToolCard`)로
///   해당 카드를 펼치고 그 자리로 스크롤한다.
/// - `제어` 카드의 단축키는 상·하단 바에 꺼내 놓은 것과 겹치지 않게 자동 필터링한다(`dedupeWithBars`).
struct ControlPanelView: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var barStore: ShortcutBarStore
    /// 상·하단 단축바에 꺼낸 단축키를 `제어` 카드에서 뺄지(아이패드만 · 아이폰은 바가 없어 끔).
    var dedupeWithBars: Bool = true
    @Binding var inputBarVisible: Bool

    /// v0.3.3 — 재생목록 모델을 클립보드 카드와 재생목록 카드가 함께 쓴다.
    @StateObject private var playlistModel = MediaPlaylistModel()
    @State private var showFiles = false
    /// 펼쳐 둔 카드. 기본은 `제어` 하나만 펼친 시안 2번 모습.
    @State private var expandedCards: Set<ToolCardID> = [.control]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 10) {
                    ForEach(ToolCardID.allCases) { id in
                        if isVisible(id) {
                            cardView(id)
                                .id(id.rawValue)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
            .onReceive(session.$toolCardRequestTick.dropFirst()) { _ in
                guard let id = session.toolCardRequest else { return }
                guard isVisible(id) else {
                    if id == .clipboard {
                        session.showNotice("PC 덕캐스트에서 'PC에서 복사한 내용을 앱에 보여 주기'를 켜면 이 카드를 쓸 수 있어요.")
                    } else if id == .outside {
                        session.showNotice("PC 덕캐스트 [외부 연결]을 쓸 수 있을 때 이 카드가 보여요.")
                    }
                    return
                }
                expandedCards.insert(id)
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id.rawValue, anchor: .top) }
            }
        }
        .sheet(isPresented: $showFiles, onDismiss: { session.refreshTick += 1 }) {
            FilesSheet()
        }
    }

    private func isVisible(_ id: ToolCardID) -> Bool {
        switch id {
        case .clipboard: return session.pcState.hasClipboardAPI
        case .outside: return session.pcState.hasOutsideAPI
        default: return true
        }
    }

    private func expandedBinding(_ id: ToolCardID) -> Binding<Bool> {
        Binding(
            get: { expandedCards.contains(id) },
            set: { on in
                if on { expandedCards.insert(id) } else { expandedCards.remove(id) }
            }
        )
    }

    @ViewBuilder
    private func cardView(_ id: ToolCardID) -> some View {
        switch id {
        case .control:
            ControlCard(barStore: barStore, dedupeWithBars: dedupeWithBars,
                        expanded: expandedBinding(.control))
        case .clipboard:
            ClipboardCard(model: playlistModel, expanded: expandedBinding(.clipboard))
        case .playlist:
            PlaylistCard(model: playlistModel, expanded: expandedBinding(.playlist))
        case .files:
            FilesCard(expanded: expandedBinding(.files), showFiles: $showFiles)
        case .screenSound:
            ScreenSoundCard(expanded: expandedBinding(.screenSound))
        case .outside:
            OutsideCard(expanded: expandedBinding(.outside))
        }
    }
}

// MARK: - 1. 제어 (컴팩트 4·5·5 단축키만 · 키보드 열기/가상키보드는 제거)

/// v0.3.13 — `제어` 카드.
/// - `키보드 열기` 는 왼쪽 위 `≡` 메뉴로 옮겼고, `가상키보드 끄기/켜기` 버튼은 완전히 없앴다
///   (블루투스 키보드가 붙어 있으면 `GCKeyboard` 감지로 자동으로 꺼진다).
/// - 컴팩트 단축키 14종(4·5·5) 가운데 PC 가 허락한 키만, 그리고 **상·하단 단축바에 꺼내 놓은 항목은
///   중복으로 안 보이게 자동 필터링**한다(`"그전에 다른곳에 배치된것 없애주고"`).
/// - 단축키가 0개 남으면 카드 안내 한 줄을 보여 준다.
struct ControlCard: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var barStore: ShortcutBarStore
    var dedupeWithBars: Bool = true
    @Binding var expanded: Bool

    private struct Shortcut: Identifiable {
        let id: String
        let title: String
        let key: String
        let accessible: String
        let symbol: String?
    }

    /// v0.3.12 빌드 22 — 제어 단축키 14종(사용자 확정 배치 순서).
    /// 1줄(탐색 · 4): 뒤로 · 앞으로 · 새로고침 · 주소창
    /// 2줄(탭 · 5): 이전 탭 · 다음 탭 · 새 탭 · 탭 복원 · 탭 닫기
    /// 3줄(조작 · 5): Esc · 복사 · 되돌리기 · 다시하기 · 캡쳐
    private let shortcuts: [Shortcut] = [
        Shortcut(id: "Alt+ArrowLeft", title: "뒤로", key: "Alt+ArrowLeft", accessible: "뒤로 가기 (Alt+←)", symbol: "arrow.left"),
        Shortcut(id: "Alt+ArrowRight", title: "앞으로", key: "Alt+ArrowRight", accessible: "앞으로 가기 (Alt+→)", symbol: "arrow.right"),
        Shortcut(id: "Ctrl+R", title: "새로고침", key: "Ctrl+R", accessible: "새로고침 (Ctrl+R)", symbol: "arrow.clockwise"),
        Shortcut(id: "Ctrl+L", title: "주소창", key: "Ctrl+L", accessible: "주소창 (Ctrl+L)", symbol: "magnifyingglass"),
        Shortcut(id: "Ctrl+Shift+Tab", title: "이전 탭", key: "Ctrl+Shift+Tab", accessible: "이전 탭 (Ctrl+Shift+Tab)", symbol: "chevron.left"),
        Shortcut(id: "Ctrl+Tab", title: "다음 탭", key: "Ctrl+Tab", accessible: "다음 탭 (Ctrl+Tab)", symbol: "chevron.right"),
        Shortcut(id: "Ctrl+T", title: "새 탭", key: "Ctrl+T", accessible: "새 탭 (Ctrl+T)", symbol: "plus"),
        Shortcut(id: "Ctrl+Shift+T", title: "탭 복원", key: "Ctrl+Shift+T", accessible: "닫은 탭 복원 (Ctrl+Shift+T)", symbol: "plus.square.on.square"),
        Shortcut(id: "Ctrl+W", title: "탭 닫기", key: "Ctrl+W", accessible: "탭 닫기 (Ctrl+W)", symbol: "xmark"),
        Shortcut(id: "Escape", title: "Esc", key: "Escape", accessible: "Esc", symbol: nil),
        // v0.3.12 빌드 22 — 복사(Ctrl+C · PC `CHORDS` 의 `Ctrl+C`). PC 클립보드가 바뀌면 앱 클립보드에도 들어온다.
        Shortcut(id: "Ctrl+C", title: "복사", key: "Ctrl+C", accessible: "복사 (Ctrl+C)", symbol: "doc.on.doc"),
        Shortcut(id: "Ctrl+Z", title: "되돌리기", key: "Ctrl+Z", accessible: "되돌리기 (Ctrl+Z)", symbol: "arrow.uturn.backward"),
        Shortcut(id: "Ctrl+Y", title: "다시하기", key: "Ctrl+Y", accessible: "다시하기 (Ctrl+Y)", symbol: "arrow.uturn.forward"),
        Shortcut(id: "Win+Shift+S", title: "캡쳐", key: "Win+Shift+S", accessible: "화면 캡처 (Win+Shift+S)", symbol: "camera.viewfinder"),
    ]

    /// PC 가 지금 누를 수 있다고 알려 준(`/state.control.keys`) 것 중, 상·하단 단축바에 꺼내 놓지 않은 것만.
    private var availableShortcuts: [Shortcut] {
        let keys = session.pcState.controlKeys
        let placed = dedupeWithBars ? barStore.placedKeys : []
        return shortcuts.filter { keys.contains($0.key) && !placed.contains($0.key) }
    }

    /// PC 가 허락한 단축키가 있는데 전부 상·하단 바에 꺼내 둔 상태인지(안내 문구 구분용).
    private var allAvailableOnBars: Bool {
        let keys = session.pcState.controlKeys
        let curated = shortcuts.filter { keys.contains($0.key) }
        guard dedupeWithBars, !curated.isEmpty else { return false }
        let placed = barStore.placedKeys
        return curated.allSatisfy { placed.contains($0.key) }
    }

    /// 남은 단축키를 고아 버튼 없이 균형 잡힌 줄로 나눈다(14개면 4·5·5, 13개면 4·4·5 …).
    private func balancedRows(_ items: [Shortcut]) -> [[Shortcut]] {
        guard !items.isEmpty else { return [] }
        let rowCount = Int(ceil(Double(items.count) / 5.0))
        let base = items.count / rowCount
        let extra = items.count % rowCount
        var rows: [[Shortcut]] = []
        var cursor = 0
        for index in 0..<rowCount {
            let size = base + (index >= rowCount - extra ? 1 : 0)
            rows.append(Array(items[cursor..<(cursor + size)]))
            cursor += size
        }
        return rows
    }

    private var summary: String {
        // v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 보기만(403 view_only)으로 묶어 둔 상태.
        if session.pcState.viewOnly { return "보기만" }
        if session.controlPending { return "허락 기다리는 중…" }
        if session.controlEnabled { return "제어 켜짐" }
        if session.pcState.controlLocked { return "PC에서 잠김" }
        return "제어 꺼짐"
    }

    var body: some View {
        CompactCard(title: "제어", systemImage: "slider.horizontal.3", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                if session.controlPending {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(session.controlStatusText ?? "PC에 허락을 묻는 중…")
                            .font(.caption)
                            .foregroundStyle(DuckTheme.text2)
                    }
                }
                if session.pcState.viewOnly {
                    hint(DuckCastSession.viewOnlyMessage + " 화면과 한 줄 대화만 볼 수 있어요.", warning: true)
                } else if session.pcState.controlLocked {
                    hint("PC에서 꺼 두었어요. PC에서 켜 주세요", warning: true)
                } else if session.pcState.sleeping {
                    hint("PC가 절전모드예요 (PC 화면 어두워짐). 왼쪽 위 메뉴의 [절전 해제]를 누르면 화면이 돌아와요.", warning: true)
                } else if session.pcState.resting {
                    hint("PC 모니터가 어두운 모드예요. 화면 및 소리 카드의 [밝게]나 PC 전체 화면·창을 고르면 이어져요.", warning: true)
                } else if session.pcState.mode == "media" {
                    if session.controlEnabled {
                        hint("영상 재생 중에는 터치 조종을 잠시 쉬어요. 영상의 [🖥 전체 화면]이나 창을 누르면 영상을 닫고 바로 PC 화면으로 돌아가요.", warning: false)
                    }
                } else if !session.pcState.controlAllowed {
                    if let revoked = session.controlRevokedHint {
                        // v0.3.14 — PC 단축키(Win+Shift+Q 등)로 조종이 해제된 직후에는 그 단축키를 짚어 준다.
                        hint(revoked, warning: true)
                    } else if session.pcState.controlApp {
                        hint(session.pcState.hasScreenPlaylistAPI
                             ? "왼쪽 위 메뉴에서 [제어 모드 켜기]를 누르면 바로 켜져요(PC v0.10.1). PC에서 뺀 기기만 PC에서 허락을 물어요."
                             : "왼쪽 위 메뉴에서 [제어 모드 켜기]를 누르면 PC에 허락을 묻는 창이 떠요. PC에서 [허락]을 누르면 이 기기가 켤 수 있어요.",
                             warning: session.controlEnabled)
                    } else {
                        hint("PC 덕캐스트 앱에서 'TV에서 이 PC 조종'을 켜야 눌러서 조종할 수 있어요.", warning: false)
                    }
                }

                if session.touchpadMode {
                    hint("한 손가락 끌기: 커서 이동 · 탭: 좌클릭 · 두 손가락 탭·마우스 오른쪽 단추: 우클릭 · 휠/두 손가락 끌기: 스크롤 · 길게 누른 뒤 밀기: 드래그", warning: false)
                } else {
                    hint("탭: 클릭 · 한 손가락 스와이프: 휠 스크롤 · 0.35초 길게 누른 뒤 끌기: 드래그 · 두 손가락 핀치: 1~4배 확대(손가락 중심)", warning: false)
                }

                let items = availableShortcuts
                if !items.isEmpty {
                    // v0.3.13 — 컴팩트 버튼(높이 34pt)을 고아 없이 균형 잡힌 줄로(전부면 4 / 5 / 5).
                    let rows = balancedRows(items)
                    VStack(spacing: 5) {
                        ForEach(rows.indices, id: \.self) { rowIndex in
                            HStack(spacing: 5) {
                                ForEach(rows[rowIndex]) { item in
                                    shortcutButton(item)
                                }
                            }
                        }
                    }
                } else if session.controlEnabled && session.pcState.mode != "media" && !session.pcState.resting && !session.pcState.sleeping {
                    if allAvailableOnBars {
                        hint("단축키는 모두 상·하단 단축바에 꺼내 두었어요. 하단 바의 [편집]에서 다시 이 카드로 옮길 수 있어요.", warning: false)
                    } else {
                        hint("PC에서 제어를 켜면 되돌리기 · 새 탭 · 주소창 같은 단축키가 여기 나타나요.", warning: false)
                    }
                }
            }
        }
    }

    private func hint(_ text: String, warning: Bool) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(warning ? Color.orange : DuckTheme.text2)
            .fixedSize(horizontal: false, vertical: true)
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

/// v0.3.12 빌드 22 — `제어` 카드 단축키 버튼. 한 줄에 4~5개가 균형 있게 들어가는 컴팩트 버튼(높이 34pt).
/// v0.3.13 — 다크 모노크롬 패널에 맞춘 차분한 회색 바탕 + 파란 글자.
private struct CompactShortcutButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color(red: 0.50, green: 0.76, blue: 1.0))
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.accentColor.opacity(configuration.isPressed ? 0.26 : 0.13))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Color.accentColor.opacity(0.20), lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - 2. 클립보드 → ClipboardCard.swift
// MARK: - 3. 재생목록 · 4. 파일 → PlaylistCards.swift
// MARK: - 5. 화면 및 소리 → ScreenSoundCard.swift
// MARK: - 6. 외부 연결 → OutsideCard.swift

/// 남은 시간 표시(`3:05` · `1:02:03`).
/// v0.3.13 — 도구창에서 `연결 정보` 카드가 빠져도 HomeView(밖 연결 이어 하기)와
/// `외부 연결` 카드가 계속 이 모양(`ConnectionCard.clock`)을 쓴다.
enum ConnectionCard {
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }
}

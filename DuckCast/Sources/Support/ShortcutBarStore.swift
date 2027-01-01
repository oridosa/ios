import Foundation
import SwiftUI

/// v0.3.13 — 상·하단 커스텀 단축모음 바에 꺼내 놓을 수 있는 버튼(후보 풀 30개).
///
/// 후보 풀 전체 목록(인덕 님 확정):
/// - 탐색·탭·조작 (14): 뒤로 · 앞으로 · 새로고침 · 주소창 · 이전 탭 · 다음 탭 · 새 탭 · 탭 복원 · 탭 닫기 ·
///   Esc · 복사 · 되돌리기 · 다시하기 · 캡쳐
/// - 입력·제어 (4): 제어 ON/OFF · 좌클릭 · 휠클릭 · 우클릭
/// - 화면·전환·소리 (8): TV 출력(둘 다/TV만/끄기) · 모니터 어둡게/밝게 · 프라이버시 · 전체 화면 · 창 선택 ·
///   절전모드 · 영상 모드(즉각/부드러움) · 소리
/// - 카드 바로가기 (4): 클립보드 · 재생목록 · 파일 · 밖에서 쓰기
///
/// (`키보드 열기` 는 왼쪽 위 `≡` 메뉴로 옮겼고, `가상키보드 끄기` 버튼은 완전히 없앴다.)
enum ShortcutBarItem: String, CaseIterable, Identifiable {
    // 탐색·탭·조작 (14)
    case back
    case forward
    case reload
    case addressBar
    case prevTab
    case nextTab
    case newTab
    case restoreTab
    case closeTab
    case escape
    case copy
    case undo
    case redo
    case capture
    // 입력·제어 (4)
    case controlToggle
    case leftClick
    case wheelClick
    case rightClick
    // 화면·전환·소리 (8)
    case tvOutput
    case monitorDim
    case privacy
    case fullScreen
    case windowPick
    case sleepMode
    case videoMode
    case sound
    // 카드 바로가기 (4)
    case clipboard
    case playlist
    case files
    case outside

    var id: String { rawValue }

    /// 편집 화면 후보 목록에 쓰는 이름(인덕 님 확정 목록 그대로).
    var poolTitle: String {
        switch self {
        case .back: return "뒤로"
        case .forward: return "앞으로"
        case .reload: return "새로고침"
        case .addressBar: return "주소창"
        case .prevTab: return "이전 탭"
        case .nextTab: return "다음 탭"
        case .newTab: return "새 탭"
        case .restoreTab: return "탭 복원"
        case .closeTab: return "탭 닫기"
        case .escape: return "Esc"
        case .copy: return "복사"
        case .undo: return "되돌리기"
        case .redo: return "다시하기"
        case .capture: return "캡쳐"
        case .controlToggle: return "제어 ON/OFF"
        case .leftClick: return "좌클릭"
        case .wheelClick: return "휠클릭"
        case .rightClick: return "우클릭"
        case .tvOutput: return "TV 출력(둘 다/TV만/끄기)"
        case .monitorDim: return "모니터 어둡게/밝게"
        case .privacy: return "프라이버시"
        case .fullScreen: return "전체 화면"
        case .windowPick: return "창 선택"
        case .sleepMode: return "절전모드"
        case .videoMode: return "영상 모드(즉각/부드러움)"
        case .sound: return "소리"
        case .clipboard: return "클립보드"
        case .playlist: return "재생목록"
        case .files: return "파일"
        case .outside: return "밖에서 쓰기"
        }
    }

    /// 바 버튼에 기본으로 쓰는 짧은 이름(동적 라벨은 `ShortcutBarItem.liveTitle`).
    var title: String {
        switch self {
        case .back: return "뒤로"
        case .forward: return "앞으로"
        case .reload: return "새로고침"
        case .addressBar: return "주소창"
        case .prevTab: return "이전 탭"
        case .nextTab: return "다음 탭"
        case .newTab: return "새 탭"
        case .restoreTab: return "탭 복원"
        case .closeTab: return "탭 닫기"
        case .escape: return "Esc"
        case .copy: return "복사"
        case .undo: return "되돌리기"
        case .redo: return "다시하기"
        case .capture: return "캡쳐"
        case .controlToggle: return "제어"
        case .leftClick: return "좌클릭"
        case .wheelClick: return "휠클릭"
        case .rightClick: return "우클릭"
        case .tvOutput: return "TV 출력"
        case .monitorDim: return "어둡게"
        case .privacy: return "프라이버시"
        case .fullScreen: return "전체 화면"
        case .windowPick: return "창 선택"
        case .sleepMode: return "절전모드"
        case .videoMode: return "영상 모드"
        case .sound: return "소리"
        case .clipboard: return "클립보드"
        case .playlist: return "재생목록"
        case .files: return "파일"
        case .outside: return "밖에서 쓰기"
        }
    }

    var symbol: String {
        switch self {
        case .back: return "arrow.left"
        case .forward: return "arrow.right"
        case .reload: return "arrow.clockwise"
        case .addressBar: return "magnifyingglass"
        case .prevTab: return "chevron.left"
        case .nextTab: return "chevron.right"
        case .newTab: return "plus"
        case .restoreTab: return "plus.square.on.square"
        case .closeTab: return "xmark"
        case .escape: return "escape"
        case .copy: return "doc.on.doc"
        case .undo: return "arrow.uturn.backward"
        case .redo: return "arrow.uturn.forward"
        case .capture: return "camera.viewfinder"
        case .controlToggle: return "hand.tap"
        case .leftClick: return "cursorarrow.click"
        case .wheelClick: return "cursorarrow"
        case .rightClick: return "cursorarrow.click.2"
        case .tvOutput: return "tv"
        case .monitorDim: return "moon.fill"
        case .privacy: return "eye.slash.fill"
        case .fullScreen: return "arrow.up.left.and.arrow.down.right"
        case .windowPick: return "macwindow.on.rectangle"
        case .sleepMode: return "moon.zzz.fill"
        case .videoMode: return "speedometer"
        case .sound: return "speaker.wave.2.fill"
        case .clipboard: return "doc.on.clipboard"
        case .playlist: return "list.bullet"
        case .files: return "folder"
        case .outside: return "square.and.arrow.up"
        }
    }

    /// PC 단축키 이름(제어 카드의 단축키 14종과 같은 키). 단축키가 아닌 항목은 nil.
    var key: String? {
        switch self {
        case .back: return "Alt+ArrowLeft"
        case .forward: return "Alt+ArrowRight"
        case .reload: return "Ctrl+R"
        case .addressBar: return "Ctrl+L"
        case .prevTab: return "Ctrl+Shift+Tab"
        case .nextTab: return "Ctrl+Tab"
        case .newTab: return "Ctrl+T"
        case .restoreTab: return "Ctrl+Shift+T"
        case .closeTab: return "Ctrl+W"
        case .escape: return "Escape"
        case .copy: return "Ctrl+C"
        case .undo: return "Ctrl+Z"
        case .redo: return "Ctrl+Y"
        case .capture: return "Win+Shift+S"
        default: return nil
        }
    }

    /// 하단 바에서 그룹 경계(탐색 / 탭 / 조작 / 그 밖)를 나누는 데 쓴다.
    var group: ShortcutBarGroup {
        switch self {
        case .back, .forward, .reload, .addressBar: return .navigate
        case .prevTab, .nextTab, .newTab, .restoreTab, .closeTab: return .tab
        case .escape, .copy, .undo, .redo, .capture: return .action
        case .controlToggle, .leftClick, .wheelClick, .rightClick: return .input
        case .tvOutput, .monitorDim, .privacy, .fullScreen, .windowPick, .sleepMode, .videoMode, .sound: return .screen
        case .clipboard, .playlist, .files, .outside: return .card
        }
    }

    var section: ShortcutPoolSection {
        switch self {
        case .back, .forward, .reload, .addressBar, .prevTab, .nextTab, .newTab, .restoreTab, .closeTab,
             .escape, .copy, .undo, .redo, .capture:
            return .navigation
        case .controlToggle, .leftClick, .wheelClick, .rightClick:
            return .input
        case .tvOutput, .monitorDim, .privacy, .fullScreen, .windowPick, .sleepMode, .videoMode, .sound:
            return .screen
        case .clipboard, .playlist, .files, .outside:
            return .card
        }
    }

    static func items(in section: ShortcutPoolSection) -> [ShortcutBarItem] {
        allCases.filter { $0.section == section }
    }

    static func item(forKey key: String) -> ShortcutBarItem? {
        allCases.first { $0.key == key }
    }

    /// 바 버튼의 지금 라벨/활성 표시(세션 상태에 따라 바뀐다).
    func live(session: DuckCastSession) -> ShortcutLiveState {
        switch self {
        case .controlToggle:
            return ShortcutLiveState(title: session.controlEnabled ? "제어 ON" : "제어 OFF",
                                     active: session.controlEnabled)
        case .monitorDim:
            let dimmed = session.pcState.sleeping || session.pcState.resting || session.pcState.brightOn
            return ShortcutLiveState(title: dimmed ? "밝게" : "어둡게", active: dimmed)
        case .privacy:
            return ShortcutLiveState(title: "프라이버시", active: session.pcState.privacy)
        case .sleepMode:
            return ShortcutLiveState(title: session.pcState.sleeping ? "절전 해제" : "절전모드",
                                     active: session.pcState.sleeping)
        case .videoMode:
            let instant = session.streamMode == .instant
            return ShortcutLiveState(title: instant ? "영상: 즉각" : "영상: 부드러움", active: instant)
        case .sound:
            return ShortcutLiveState(title: session.muted ? "음소거" : "소리", active: session.muted)
        case .tvOutput:
            return ShortcutLiveState(title: session.externalOutputMode.label, active: session.externalOutputMode != .both)
        default:
            return ShortcutLiveState(title: title, active: false)
        }
    }
}

struct ShortcutLiveState {
    let title: String
    let active: Bool
}

/// 하단 바 그룹(탐색 / 탭 / 조작 …).
enum ShortcutBarGroup: String, Hashable {
    case navigate
    case tab
    case action
    case input
    case screen
    case card
}

/// 편집 화면의 후보 풀 4묶음.
enum ShortcutPoolSection: String, CaseIterable, Identifiable {
    case navigation = "탐색·탭·조작"
    case input = "입력·제어"
    case screen = "화면·전환·소리"
    case card = "카드 바로가기"

    var id: String { rawValue }
}

/// 상단 바 / 하단 바 자리.
enum ShortcutBarSlot: String, Hashable {
    case top
    case bottom

    var title: String { self == .top ? "상단 바" : "하단 바" }
}

/// v0.3.13 — 상·하단 커스텀 단축모음 바 구성(`UserDefaults` 영구 저장).
///
/// - `top`: 상단 바 오른쪽에 놓인 커스텀 단축 버튼들(기본: TV 출력 · 모니터 어둡게 · 프라이버시 · 제어 ON/OFF).
/// - `bottom`: 하단 바에 그룹(탐색 / 탭 / 조작)으로 정렬된 버튼들
///   (기본: 뒤로·앞으로·새로고침·주소창 | 이전 탭·다음 탭·새 탭·탭 복원·탭 닫기 | 복사·캡쳐).
/// - `visible`: `≡` 메뉴의 `단축모음 꺼내기/숨기기` 토글. 숨기면 상·하단 바가 모두 사라진다.
///
/// 한 항목은 상단·하단 중 한 곳에만 놓일 수 있다(다른 자리로 넣으면 원래 자리에서 빠진다).
final class ShortcutBarStore: ObservableObject {
    static let topKey = "duckcast.shortcutBar.top"
    static let bottomKey = "duckcast.shortcutBar.bottom"
    static let visibleKey = "duckcast.shortcutBar.visible"

    static let defaultTop: [ShortcutBarItem] = [.tvOutput, .monitorDim, .privacy, .controlToggle]
    static let defaultBottom: [ShortcutBarItem] = [
        .back, .forward, .reload, .addressBar,
        .prevTab, .nextTab, .newTab, .restoreTab, .closeTab,
        .copy, .capture,
    ]

    @Published var top: [ShortcutBarItem]
    @Published var bottom: [ShortcutBarItem]
    @Published var visible: Bool

    init() {
        let defaults = UserDefaults.standard
        let rawTop = defaults.stringArray(forKey: ShortcutBarStore.topKey)
        let rawBottom = defaults.stringArray(forKey: ShortcutBarStore.bottomKey)
        let topItems = rawTop == nil ? ShortcutBarStore.defaultTop : ShortcutBarStore.decode(rawTop ?? [])
        var bottomItems = rawBottom == nil ? ShortcutBarStore.defaultBottom : ShortcutBarStore.decode(rawBottom ?? [])
        // 한 항목은 한 자리에만: 상단에 있는 항목은 하단에서 뺀다.
        let topSet = Set(topItems)
        bottomItems.removeAll { topSet.contains($0) }
        top = topItems
        bottom = bottomItems
        visible = defaults.object(forKey: ShortcutBarStore.visibleKey) == nil
            ? true
            : defaults.bool(forKey: ShortcutBarStore.visibleKey)
    }

    private static func decode(_ raw: [String]) -> [ShortcutBarItem] {
        var result: [ShortcutBarItem] = []
        for text in raw {
            if let item = ShortcutBarItem(rawValue: text), !result.contains(item) {
                result.append(item)
            }
        }
        return result
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(top.map { $0.rawValue }, forKey: ShortcutBarStore.topKey)
        defaults.set(bottom.map { $0.rawValue }, forKey: ShortcutBarStore.bottomKey)
        defaults.set(visible, forKey: ShortcutBarStore.visibleKey)
    }

    func items(in slot: ShortcutBarSlot) -> [ShortcutBarItem] {
        slot == .top ? top : bottom
    }

    func slot(of item: ShortcutBarItem) -> ShortcutBarSlot? {
        if top.contains(item) { return .top }
        if bottom.contains(item) { return .bottom }
        return nil
    }

    func contains(_ item: ShortcutBarItem) -> Bool {
        top.contains(item) || bottom.contains(item)
    }

    /// 지금 상·하단 바에 꺼내 놓은 단축키(PC 키 이름) 집합.
    var placedKeys: Set<String> {
        Set((top + bottom).compactMap { $0.key })
    }

    func add(_ item: ShortcutBarItem, to slot: ShortcutBarSlot) {
        if let current = self.slot(of: item) {
            if current == slot { return }
            remove(item, from: current)
        }
        switch slot {
        case .top: top.append(item)
        case .bottom: bottom.append(item)
        }
        save()
    }

    func remove(_ item: ShortcutBarItem, from slot: ShortcutBarSlot) {
        switch slot {
        case .top: top.removeAll { $0 == item }
        case .bottom: bottom.removeAll { $0 == item }
        }
        save()
    }

    func remove(_ item: ShortcutBarItem) {
        if let slot = slot(of: item) { remove(item, from: slot) }
    }

    /// 같은 바 안에서 순서를 한 칸 옮긴다(delta -1 = 앞으로, +1 = 뒤로).
    func move(_ item: ShortcutBarItem, in slot: ShortcutBarSlot, by delta: Int) {
        var list = items(in: slot)
        guard let from = list.firstIndex(of: item) else { return }
        let to = from + delta
        guard to >= 0, to < list.count else { return }
        list.swapAt(from, to)
        switch slot {
        case .top: top = list
        case .bottom: bottom = list
        }
        save()
    }

    func toggleVisible() {
        visible.toggle()
        save()
    }

    /// 기본 세팅(시안 2번)으로 되돌린다.
    func reset() {
        top = ShortcutBarStore.defaultTop
        bottom = ShortcutBarStore.defaultBottom
        visible = true
        save()
    }
}

import SwiftUI
import UIKit

/// v0.3.13 — 미니멀 엣지 바(2번 시안) 공용 색·모양.
/// 순수 다크 모노크롬(옵시디언 블랙) + 파란색(`Color.accentColor`) 활성 포인트 · 얇은 헤어라인 보더.
/// (오리 마스코트·노란색 포인트 없음 — 인덕 님 `"오리는 안넣어도돼 ㅋ"`.)
enum DuckTheme {
    /// 상·하단 바 배경(#111111).
    static let bar = Color(red: 0.067, green: 0.067, blue: 0.067)
    /// 화면 바탕(옵시디언 블랙).
    static let screen = Color(red: 0.027, green: 0.027, blue: 0.035)
    /// 도구창 카드 배경(반투명 소재 위에 얇게 얹는다).
    static let card = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.09)
    /// 상단 바의 낱개 버튼 배경.
    static let control = Color.white.opacity(0.06)
    static let controlStroke = Color.white.opacity(0.16)
    /// 하단 바 그룹 컨테이너 배경.
    static let groupFill = Color.white.opacity(0.025)
    /// 카드 안 입력칸·작은 상자.
    static let field = Color.black.opacity(0.35)
    static let inner = Color.white.opacity(0.07)
    static let text = Color.white
    static let text2 = Color.white.opacity(0.62)
    static let text3 = Color.white.opacity(0.38)
    static let hairline = Color.white.opacity(0.11)
    static let accent = Color.accentColor
    static let accentFill = Color.accentColor.opacity(0.22)
    static let accentStroke = Color.accentColor.opacity(0.55)
    static let green = Color(red: 0.19, green: 0.84, blue: 0.38)
}

// MARK: - 상단 바 커스텀 단축 버튼들

/// 상단 바 오른쪽의 커스텀 단축 버튼 줄.
struct TopShortcutItemsView: View {
    @ObservedObject var store: ShortcutBarStore
    @ObservedObject var session: DuckCastSession

    var body: some View {
        ForEach(store.top) { item in
            if item == .tvOutput {
                TVOutputQuickToggle(session: session)
            } else {
                ShortcutActionButton(item: item, session: session, style: .standalone)
            }
        }
    }
}

/// 하단 바 — 그룹(탐색 / 탭 / 조작 …)으로 정렬한 커스텀 단축 버튼들 + `편집`.
struct BottomShortcutBarView: View {
    @ObservedObject var store: ShortcutBarStore
    @ObservedObject var session: DuckCastSession
    var onEdit: () -> Void

    /// 같은 그룹이 이어지는 구간끼리 묶는다(기본 세팅이면 탐색 | 탭 | 조작 3그룹).
    private var runs: [[ShortcutBarItem]] {
        var result: [[ShortcutBarItem]] = []
        for item in store.bottom {
            if let last = result.last, let first = last.first, first.group == item.group {
                result[result.count - 1].append(item)
            } else {
                result.append([item])
            }
        }
        return result
    }

    var body: some View {
        let groups = runs
        // v0.3.14 빌드 30 — 그룹 상자(밑판·테두리·구분선)를 없애고 버튼 캡슐들이 영상 위에 가볍게 떠 있다.
        // (인덕 님: "아래 단축바 한줄더 내려주고 테두리 투명으로해줘")
        HStack(spacing: 18) {
            if groups.isEmpty {
                groupBox(items: [], appendEdit: true)
            } else {
                ForEach(groups.indices, id: \.self) { index in
                    groupBox(items: groups[index], appendEdit: index == groups.count - 1)
                }
            }
        }
    }

    private func groupBox(items: [ShortcutBarItem], appendEdit: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(items.indices, id: \.self) { index in
                ShortcutActionButton(item: items[index], session: session, style: .grouped)
            }
            if appendEdit {
                Button {
                    onEdit()
                } label: {
                    Text("편집")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DuckTheme.text)
                        .padding(.horizontal, 15)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(ShortcutActionButton.groupedFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(ShortcutActionButton.groupedStroke, lineWidth: 0.8)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("단축모음 편집")
            }
        }
    }
}

/// 상단 바 TV 출력 빠른 토글(`둘 다 | TV만`) — 시안 2번의 2칸 세그먼트.
/// (`끄기` 를 고르려면 `화면 및 소리` 카드의 3칸 선택을 쓴다.)
struct TVOutputQuickToggle: View {
    @ObservedObject var session: DuckCastSession

    var body: some View {
        HStack(spacing: 0) {
            segment("둘 다", selected: session.externalOutputMode == .both) {
                session.setExternalOutputMode(.both)
            }
            segment("TV만", selected: session.externalOutputMode == .tvOnly) {
                session.setExternalOutputMode(.tvOnly)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.10)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(DuckTheme.controlStroke, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("TV 출력")
    }

    private func segment(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? DuckTheme.text : DuckTheme.text2)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(selected ? Color.white.opacity(0.28) : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 상단 바(낱개 버튼) · 하단 바(그룹 안 버튼)가 함께 쓰는 단축 버튼 하나.
struct ShortcutActionButton: View {
    let item: ShortcutBarItem
    @ObservedObject var session: DuckCastSession
    enum Style { case standalone, grouped }
    var style: Style = .standalone

    private var enabled: Bool {
        if item == .tvOutput { return true }
        if let key = item.key {
            return session.controlEnabled && session.pcState.controlAllowed && session.pcState.controlKeys.contains(key)
        }
        return true
    }

    var body: some View {
        let live = item.live(session: session)
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            perform()
        } label: {
            Text(live.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(foreground(live: live))
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(fillShape(live: live))
                .overlay(strokeShape(live: live))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.poolTitle)
        .accessibilityAddTraits(live.active ? .isSelected : [])
    }

    /// v0.3.14 빌드 30 — 하단(그룹) 버튼 캡슐: 밑판 없이 은은한 반투명 검정 + 아주 옅은 테두리.
    static let groupedFill = Color.black.opacity(0.42)
    static let groupedStroke = Color.white.opacity(0.08)

    private func foreground(live: ShortcutLiveState) -> Color {
        if !enabled { return DuckTheme.text3 }
        if live.active { return Color(red: 0.46, green: 0.74, blue: 1.0) }
        return DuckTheme.text
    }

    @ViewBuilder
    private func fillShape(live: ShortcutLiveState) -> some View {
        switch style {
        case .standalone:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(live.active ? Color.blue.opacity(0.20) : DuckTheme.control)
        case .grouped:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(live.active ? Color.blue.opacity(0.30) : ShortcutActionButton.groupedFill)
        }
    }

    @ViewBuilder
    private func strokeShape(live: ShortcutLiveState) -> some View {
        switch style {
        case .standalone:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(live.active ? DuckTheme.accentStroke : DuckTheme.controlStroke, lineWidth: 1)
        case .grouped:
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(live.active ? DuckTheme.accentStroke : ShortcutActionButton.groupedStroke, lineWidth: 0.8)
        }
    }

    private func perform() {
        if let key = item.key {
            session.sendKey(key)
            return
        }
        switch item {
        case .controlToggle:
            session.requestControl(on: !session.controlEnabled)
        case .leftClick:
            session.noteUserInteraction()
            session.click(x: Double(session.cursorPoint.x), y: Double(session.cursorPoint.y), right: false)
        case .wheelClick:
            session.noteUserInteraction()
            session.middleClick(x: Double(session.cursorPoint.x), y: Double(session.cursorPoint.y))
        case .rightClick:
            session.noteUserInteraction()
            session.click(x: Double(session.cursorPoint.x), y: Double(session.cursorPoint.y), right: true)
        case .tvOutput:
            break
        case .monitorDim:
            session.toggleMonitorBright()
        case .privacy:
            session.togglePrivacy()
        case .fullScreen:
            session.chooseWindow("full")
        case .windowPick:
            session.refreshWindows()
            session.requestToolCard(.screenSound)
        case .sleepMode:
            session.togglePowerSleeping()
        case .videoMode:
            session.setStreamMode(session.streamMode == .smooth ? .instant : .smooth)
        case .sound:
            session.muted.toggle()
        case .clipboard:
            session.requestToolCard(.clipboard)
        case .playlist:
            session.requestToolCard(.playlist)
        case .files:
            session.requestToolCard(.files)
        case .outside:
            session.requestToolCard(.outside)
        default:
            break
        }
    }
}

// MARK: - 편집 시트 (상단 바 / 하단 바에 넣기 · 빼기 · 순서 변경)

/// v0.3.13 — 하단 바 `편집` 버튼 → 시트. 도구창 안의 모든 버튼(후보 풀 30개)을 상단 바 / 하단 바에
/// 넣고 빼고 순서를 바꾼다. 바꾼 내용은 `UserDefaults` 에 바로 저장된다.
struct ShortcutEditorSheet: View {
    @ObservedObject var store: ShortcutBarStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    placedSection(.top)
                    placedSection(.bottom)
                    Text("후보 — 도구창의 모든 버튼")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(DuckTheme.text2)
                        .padding(.top, 4)
                    ForEach(ShortcutPoolSection.allCases) { section in
                        poolSection(section)
                    }
                    Text("바꾼 구성은 이 기기에 바로 저장돼요.")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .background(DuckTheme.screen.ignoresSafeArea())
            .navigationTitle("단축모음 편집")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("기본값 복원") { store.reset() }
                        .font(.footnote.weight(.semibold))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("완료") { dismiss() }
                        .font(.footnote.weight(.bold))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: 지금 바에 놓인 것 (순서 변경 · 빼기)

    @ViewBuilder
    private func placedSection(_ slot: ShortcutBarSlot) -> some View {
        let list = store.items(in: slot)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: slot == .top ? "rectangle.topthird.inset.filled" : "rectangle.bottomthird.inset.filled")
                    .font(.caption.weight(.semibold))
                Text(slot.title)
                    .font(.subheadline.weight(.bold))
                Spacer(minLength: 0)
                Text("\(list.count)개")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
            }
            .foregroundStyle(DuckTheme.text)
            if list.isEmpty {
                Text("비어 있어요. 아래 후보에서 [\(slot == .top ? "상단" : "하단")] 을 눌러 넣어요.")
                    .font(.caption)
                    .foregroundStyle(DuckTheme.text3)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(DuckTheme.card))
            } else {
                VStack(spacing: 4) {
                    ForEach(list.indices, id: \.self) { index in
                        placedRow(item: list[index], index: index, count: list.count, slot: slot)
                    }
                }
            }
        }
    }

    private func placedRow(item: ShortcutBarItem, index: Int, count: Int, slot: ShortcutBarSlot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DuckTheme.text2)
                .frame(width: 22)
            Text(item.poolTitle)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DuckTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            Button {
                store.move(item, in: slot, by: -1)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(index == 0)
            .accessibilityLabel("\(item.poolTitle) 앞으로")
            Button {
                store.move(item, in: slot, by: 1)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.caption.weight(.bold))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(index >= count - 1)
            .accessibilityLabel("\(item.poolTitle) 뒤로")
            Button {
                store.remove(item, from: slot)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.red.opacity(0.85))
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.poolTitle) \(slot.title)에서 빼기")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10).fill(DuckTheme.card))
    }

    // MARK: 후보 풀 (넣기 · 빼기)

    private func poolSection(_ section: ShortcutPoolSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.rawValue)
                .font(.footnote.weight(.bold))
                .foregroundStyle(DuckTheme.text2)
            VStack(spacing: 4) {
                ForEach(ShortcutBarItem.items(in: section)) { item in
                    poolRow(item)
                }
            }
        }
    }

    private func poolRow(_ item: ShortcutBarItem) -> some View {
        let inTop = store.top.contains(item)
        let inBottom = store.bottom.contains(item)
        return HStack(spacing: 8) {
            Image(systemName: item.symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DuckTheme.text2)
                .frame(width: 22)
            Text(item.poolTitle)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(DuckTheme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            slotChip("상단", placed: inTop) {
                if inTop { store.remove(item, from: .top) } else { store.add(item, to: .top) }
            }
            slotChip("하단", placed: inBottom) {
                if inBottom { store.remove(item, from: .bottom) } else { store.add(item, to: .bottom) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10).fill(DuckTheme.card))
    }

    private func slotChip(_ title: String, placed: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if placed {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                }
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(placed ? Color.white : DuckTheme.text2)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(placed ? Color.accentColor : DuckTheme.inner)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(placed ? Color.clear : DuckTheme.hairline, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)\(placed ? "에서 빼기" : "에 넣기")")
    }
}

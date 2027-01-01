import SwiftUI
import UIKit

/// v0.3.13 — `화면 및 소리` 카드. 예전의 `화면 전환` + `화면` + `영상 모드` + `소리` 4개 카드를 완전히 통합했다.
///
/// 위에서 아래로(인덕 님 확정 순서):
/// 1. `TV 출력 (둘 다 / TV만 / 끄기)` + `외부 씬:` 진단 1줄
/// 2. `전체 화면 / 창 선택 / 절전모드`
/// 3. `모니터 어둡게/밝게` 바로 옆에 `프라이버시` 토글 버튼
/// 4. 비율 · 해상도 · FPS (화면 비율 · PC 화면 송출 설정 · 회전)
/// 5. `영상 모드 (즉각 / 부드러움)`
/// 6. `소리` 설정 전부 (음소거 · 수신 기기에서만 소리 · 음량 · AirPlay)
///
/// `프라이버시` 는 PC v0.10.12 `POST /privacy`(`on=1`/`on=0`) + `/state.screen.privacy` 연동(독립 기능).
struct ScreenSoundCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var expanded: Bool

    // 화면 전환(창 선택 · 절전모드)
    // 모니터 밝기 슬라이더 임시 값
    @State private var brightDraft: Double = 50
    @State private var brightEditing = false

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
        let state = session.pcState
        if state.sleeping { return "절전 중" }
        if state.resting { return "어두운 모드" }
        var parts = [session.fitMode.label]
        if !state.screenRes.isEmpty { parts.append(state.screenRes) }
        if state.screenFps > 0 { parts.append("\(state.screenFps)fps") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        CompactCard(title: "화면 및 소리", systemImage: "display", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                tvOutputSection
                divider
                screenSwitchSection
                divider
                brightnessPrivacySection
                divider
                displaySection
                divider
                videoModeSection
                divider
                soundSection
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

    private var divider: some View {
        Rectangle().fill(DuckTheme.hairline).frame(height: 1)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(DuckTheme.text3)
    }

    // MARK: - 1. TV 출력 (둘 다 / TV만 / 끄기) + 외부 씬 진단 1줄

    private var tvOutputSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("TV 출력", systemImage: "tv")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DuckTheme.text2)
                Spacer(minLength: 0)
                if session.externalDisplayConnected {
                    Text("TV 연결됨")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(DuckTheme.green)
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
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
            // 외부 디스플레이 씬 진단 1줄(`외부 씬: …`).
            Text(session.externalSceneDiagnostic)
                .font(.caption2)
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 2. 전체 화면 / 창 선택 / 절전모드

    private var screenSwitchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                fullScreenButton
                windowPickButton
                sleepButton
            }

            if session.pcState.sleeping {
                Label("PC 화면 어두워짐 · 절전모드", systemImage: "moon.zzz.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.orange)
            } else if session.pcState.resting {
                Label("PC 모니터 어두운 모드 (쉬는 중)", systemImage: "moon.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.orange)
            }

            Text(session.pcState.hasPowerAPI
                 ? "절전모드는 PC 화면을 검게 덮고 보내기를 쉬어요. PC에서 아무 키나 마우스를 누르거나 위 [절전 해제]를 누르면 돌아와요."
                 : "지금 PC는 구버전이라 [절전모드]를 누르면 예전 대기모드(창을 PC로 돌려보냄)로 바뀌어요.")
                .font(.caption2)
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)

            if session.windowsLoaded {
                if session.windows.isEmpty {
                    Text("고를 창이 없어요.")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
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
                        }
                        .buttonStyle(PanelActionButtonStyle(prominent: true))
                        .accessibilityLabel("선택한 창 보내기")
                    }
                }
            } else {
                Text("창 선택을 누르면 지금 열린 창 목록을 불러와요.")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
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
        }
        .buttonStyle(PanelActionButtonStyle())
        .accessibilityLabel("PC 전체 화면으로 전환")
    }

    private var windowPickButton: some View {
        Button {
            expanded = true
            session.refreshWindows()
        } label: {
            Label("창 선택", systemImage: "macwindow.on.rectangle")
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(PanelActionButtonStyle())
        .accessibilityLabel("창 선택 — 창 목록 불러오기")
    }

    @ViewBuilder
    private var sleepButton: some View {
        if session.pcState.sleeping {
            Button {
                session.togglePowerSleeping()
            } label: {
                Text("☀️ 절전 해제")
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(PanelActionButtonStyle(active: true))
            .accessibilityLabel("절전모드 해제")
        } else {
            Button {
                session.togglePowerSleeping()
            } label: {
                Text("🌙 절전모드")
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .buttonStyle(PanelActionButtonStyle())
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
                    .foregroundStyle(index != nil ? Color.accentColor : DuckTheme.text3)
                if let index = index {
                    Text("\(index + 1)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.accentColor))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(window.title.isEmpty ? window.name : window.title)
                        .font(.footnote)
                        .lineLimit(1)
                        .foregroundStyle(DuckTheme.text)
                    Text(window.name + (window.small ? " · 최소화됨" : ""))
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text2)
                }
                Spacer(minLength: 0)
                if let sent = window.sent, sent > 0 {
                    Text("자리 \(sent)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(red: 0.5, green: 0.76, blue: 1.0))
                } else if window.now {
                    Text("지금")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(red: 0.5, green: 0.76, blue: 1.0))
                }
                if window.sound {
                    Image(systemName: "speaker.wave.2.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(red: 0.5, green: 0.76, blue: 1.0))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(index != nil ? Color.accentColor.opacity(0.16) : DuckTheme.inner)
            )
        }
        .buttonStyle(.plain)
    }

    private var soundPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("소리는 어느 창으로?")
                .font(.caption2)
                .foregroundStyle(DuckTheme.text2)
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
                                .foregroundStyle(session.soundWindowID == id ? Color.white : DuckTheme.text)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(session.soundWindowID == id ? Color.accentColor : DuckTheme.inner)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 3. 모니터 어둡게/밝게 + 바로 옆에 프라이버시 토글

    @ViewBuilder
    private var brightnessPrivacySection: some View {
        let state = session.pcState
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                brightnessButton
                privacyButton
            }
            if let line = brightnessDetailLine {
                Text(line)
                    .font(.caption2)
                    .foregroundStyle(state.hasBrightAPI && state.brightCan == false ? Color.orange : DuckTheme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if state.hasBrightAPI, state.brightCan == true, let level = state.brightLevel,
               level != 0 || state.brightOn {
                HStack(spacing: 8) {
                    Image(systemName: "sun.min")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                    Slider(value: $brightDraft, in: 0...100, step: 5) { editing in
                        brightEditing = editing
                        if !editing { session.setMonitorBrightness(Int(brightDraft.rounded())) }
                    }
                    .tint(.white)
                    .disabled(state.brightBusy)
                    .accessibilityLabel("모니터 밝기")
                    Image(systemName: "sun.max.fill")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                    Text("\(Int(brightDraft.rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DuckTheme.text2)
                        .frame(minWidth: 34, alignment: .trailing)
                }
            }
            Text(privacyNote)
                .font(.caption2)
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// `모니터 어둡게/밝게` 버튼 — PC v0.10.10 밝기 API(`/bright`)가 있으면 그걸, 없으면 기존 `resting` 토글.
    @ViewBuilder
    private var brightnessButton: some View {
        let state = session.pcState
        if state.hasBrightAPI {
            if state.brightCan == false {
                Button {
                } label: {
                    Label(state.brightOn ? "밝게" : "어둡게", systemImage: state.brightOn ? "sun.max.fill" : "moon.fill")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(PanelActionButtonStyle())
                .disabled(true)
                .opacity(0.5)
                .accessibilityLabel("모니터 밝기 — 이 PC 에서는 바꿀 수 없어요")
            } else {
                Button {
                    session.toggleMonitorBright()
                } label: {
                    Label(state.brightOn ? "밝게" : "어둡게", systemImage: state.brightOn ? "sun.max.fill" : "moon.fill")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .buttonStyle(PanelActionButtonStyle(active: state.brightOn))
                .disabled(state.brightBusy)
                .accessibilityLabel(state.brightOn ? "모니터 밝게" : "모니터 어둡게")
            }
        } else {
            let dimmed = state.resting || state.sleeping
            Button {
                session.toggleMonitorBright()
            } label: {
                Label(dimmed ? "밝게" : "어둡게", systemImage: dimmed ? "sun.max.fill" : "moon.fill")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .buttonStyle(PanelActionButtonStyle(active: dimmed))
            .accessibilityLabel(dimmed ? "모니터 밝게" : "모니터 어둡게")
        }
    }

    /// `프라이버시` 토글 — PC 모니터를 검은 가림막으로 덮는다(아이패드에는 PC 화면이 그대로 보임).
    /// v0.3.13 · PC v0.10.12 확정 규격 나: `/state.screen.privacy_info.can == false` 면 흐리게(누르면 `reason` 안내),
    /// 밖에서 쓰기 중에는 켜기 불가(끄기만). 응답 오는 동안(최대 3초)은 로딩 표시.
    private var privacyButton: some View {
        let on = session.pcState.privacy
        let canTurnOn = session.pcState.privacyCan != false && session.connection?.isOutside != true
        let blocked = !on && !canTurnOn
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.togglePrivacy()
        } label: {
            HStack(spacing: 5) {
                if session.privacyBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: on ? "eye.slash.fill" : "eye.slash")
                        .font(.system(size: 13, weight: .semibold))
                }
                Text("프라이버시")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
        }
        .buttonStyle(PanelActionButtonStyle(active: on))
        .disabled(session.privacyBusy)
        .opacity(blocked ? 0.5 : 1)
        .accessibilityLabel(on ? "프라이버시 가림막 끄기" : "프라이버시 가림막 켜기")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// 밝기 영역 아래 한 줄 안내(`can == false` 의 `note` · 밝기 문구 · 구버전 안내).
    private var brightnessDetailLine: String? {
        let state = session.pcState
        if state.hasBrightAPI {
            if state.brightCan == false {
                return state.brightNote.isEmpty ? "이 PC에서는 앱으로 모니터 밝기를 바꿀 수 없어요." : state.brightNote
            }
            if state.brightLevel == nil, !state.brightNote.isEmpty { return state.brightNote }
            return nil
        }
        return state.hasPowerAPI
            ? "PC 모니터 밝기를 어둡게 해 두었다가 밝게 되돌려요."
            : "지금 PC는 구버전이라 [어둡게]를 누르면 예전 대기모드로 바뀌어요."
    }

    private var privacyNote: String {
        let state = session.pcState
        if state.privacy {
            return "프라이버시 가림막이 켜져 있어요 — PC 모니터는 검게 가려지고 아이패드에는 PC 화면이 그대로 보여요. 해제: Win + Shift + Q"
        }
        if !state.hasPrivacyAPI {
            return "프라이버시 가림막은 PC 덕캐스트 v0.10.12 부터 돼요."
        }
        if session.connection?.isOutside == true {
            return "밖에서 쓰기 중에는 프라이버시 가림막을 켤 수 없어요 (끄기만 돼요)."
        }
        if state.privacyCan == false {
            // v0.3.13 빌드 26 · 클로드 #890 — raw reason(old_windows·no_key …) 대신 PC 가 준 사람용 글(privacy_info.error)을 먼저 보여 준다.
            let errorText = state.privacyError.trimmingCharacters(in: .whitespacesAndNewlines)
            if !errorText.isEmpty { return errorText }
            return state.privacyReason.isEmpty ? "지금은 프라이버시 가림막을 켤 수 없어요." : state.privacyReason
        }
        return "프라이버시를 켜면 PC 모니터를 검은 화면으로 가려요(아이패드에는 그대로 보임). 해제: Win + Shift + Q"
    }

    // MARK: - 4. 비율 · 해상도 · FPS (화면 비율 · PC 화면 송출 설정 · 회전)

    private var displaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("비율 · 해상도 · FPS")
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
                .font(.caption2)
                .foregroundStyle(DuckTheme.text2)
            HStack(spacing: 6) {
                ForEach(rotations) { item in
                    Button(item.label) {
                        session.rotateScreen(item.id)
                    }
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .buttonStyle(PanelActionButtonStyle(active: session.pcState.rotate == item.id))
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
                    .foregroundStyle(DuckTheme.text2)
                if session.pcState.fpsReal > 0 {
                    Text("· 실제 \(session.pcState.fpsReal)fps")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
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
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func presetRow(title: String, options: [String], selected: String,
                           onPick: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(DuckTheme.text2)
                .frame(width: 40, alignment: .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(options, id: \.self) { option in
                        Button {
                            if option != selected { onPick(option) }
                        } label: {
                            Text(option)
                                .font(.caption.weight(selected == option ? .bold : .regular))
                                .foregroundStyle(selected == option ? Color.white : DuckTheme.text)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule().fill(selected == option ? Color.accentColor : DuckTheme.inner)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 5. 영상 모드 (즉각 / 부드러움)

    private var videoModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("영상 모드")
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
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
            if !session.pcState.hasStreamModes {
                Text("PC v0.10.3 부터 고를 수 있어요. 지금 PC 는 이 설정을 모르면 예전 방식대로 보내요.")
                    .font(.caption2)
                    .foregroundStyle(Color.orange)
            }
        }
    }

    // MARK: - 6. 소리 (설정 전부)

    private var soundSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("소리")
            Button {
                session.muted.toggle()
            } label: {
                Label(session.muted ? "음소거 해제" : "음소거",
                      systemImage: session.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.footnote.weight(.medium))
            }
            .buttonStyle(PanelActionButtonStyle(active: session.muted))
            .tint(session.muted ? Color.red : Color.accentColor)

            // v0.3.6 · PC v0.10.4 (#807-2) — 수신 기기에서만 소리(PC 스피커 끄기).
            if session.pcState.hasSoundToSetting {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle(isOn: Binding(get: { session.pcState.screenSoundTo == "device" },
                                         set: { session.setSoundToDevice($0) })) {
                        Text("수신 기기에서만 소리 (PC 스피커 끄기)")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(DuckTheme.text)
                    }
                    .tint(Color.accentColor)
                    if !session.pcState.screenSoundToNote.isEmpty {
                        Text(session.pcState.screenSoundToNote)
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if !session.hasAudio {
                Text("PC 덕캐스트에서 'PC 소리도 함께 보내기'를 켜면 소리가 영상과 함께 와요.")
                    .font(.caption)
                    .foregroundStyle(DuckTheme.text3)
            }
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(DuckTheme.text2)
                Slider(value: $session.volume, in: 0...1)
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(DuckTheme.text2)
            }
            .disabled(session.muted)

            HStack {
                Text("AirPlay — 소리는 스피커로 · 링크 영상은 TV 화면까지")
                    .font(.footnote)
                    .foregroundStyle(DuckTheme.text)
                Spacer()
                AirPlayButton()
                    .frame(width: 44, height: 34)
            }
            Text("영상 전체를 TV로 보내려면 iOS/iPadOS 제어센터의 '화면 미러링'을 쓰세요.")
                .font(.caption2)
                .foregroundStyle(DuckTheme.text3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// v0.3.13 — `화면 및 소리` 카드 안 버튼 모양(다크 모노크롬 · 활성은 파란색).
struct PanelActionButtonStyle: ButtonStyle {
    var active: Bool = false
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(fill(configuration: configuration))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.8)
            )
            .opacity(configuration.isPressed ? 0.82 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func fill(configuration: Configuration) -> Color {
        if active { return Color.accentColor.opacity(configuration.isPressed ? 0.75 : 0.95) }
        if prominent { return Color.accentColor.opacity(configuration.isPressed ? 0.65 : 0.82) }
        return Color.white.opacity(configuration.isPressed ? 0.16 : 0.09)
    }

    private var borderColor: Color {
        (active || prominent) ? Color.clear : DuckTheme.hairline
    }
}

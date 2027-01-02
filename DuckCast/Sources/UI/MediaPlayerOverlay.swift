import SwiftUI
import AVKit
import AVFoundation
import UIKit

/// AVPlayer 를 그리는 UIView — 레이어 자체가 AVPlayerLayer.
struct AVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    /// v0.3.12 빌드 20 — 앱이 앞으로 돌아올 때마다 바뀐다. 값이 바뀔 때만 레이어를 다시 붙인다.
    var reattachTick: Int = 0

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        view.lastReattachTick = reattachTick
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.lastReattachTick != reattachTick {
            uiView.lastReattachTick = reattachTick
            // v0.3.12 빌드 20 — 백그라운드에 다녀오면 AVPlayerLayer 연결이 풀려 빈 화면이 될 수 있어,
            // 복귀 때 **여기서만** playerLayer.player 를 nil → player 로 다시 붙인다.
            // (백그라운드로 갈 때는 playerLayer.player 를 nil 로 만들지 않는다 — AirPlay 송출 유지.)
            if reattachTick > 0, uiView.playerLayer.player === player {
                uiView.playerLayer.player = nil
                uiView.playerLayer.player = player
            }
        }
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = videoGravity
    }
}

final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    /// 마지막으로 다시 붙인 `reattachTick`.
    var lastReattachTick = 0
}

/// 영상 AirPlay 버튼 — 네이티브 `AVRoutePickerView`(영상 기기 우선).
struct AirPlayVideoButton: UIViewRepresentable {
    var tint: UIColor = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = tint
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
    }
}

/// v0.3.9 — 영상 플레이어의 블루투스 키보드 단축키(무표시 동작).
enum MediaShortcutKey {
    case skipBackward   // ←
    case skipForward    // →
    case prevTrack      // Shift+←
    case nextTrack      // Shift+→
    case volumeUp       // ↑
    case volumeDown     // ↓
    case togglePlay     // Space
}

/// v0.3.9 — 블루투스 키보드의 key press 를 받아 영상 플레이어 단축키로 넘기는 숨은 뷰.
/// (`pressesBegan` 을 받으려면 first responder 여야 해서 화면이 뜰 때 조용히 first responder 가 된다.
///  글자 입력 바가 떠 있을 때는 `enabled = false` 로 물러난다.)
struct MediaKeyCatcher: UIViewRepresentable {
    var enabled: Bool
    var onKey: (MediaShortcutKey) -> Void

    func makeUIView(context: Context) -> MediaKeyCatcherView {
        let view = MediaKeyCatcherView()
        view.onKey = onKey
        view.enabled = enabled
        return view
    }

    func updateUIView(_ uiView: MediaKeyCatcherView, context: Context) {
        uiView.onKey = onKey
        let wasEnabled = uiView.enabled
        uiView.enabled = enabled
        if enabled && !wasEnabled {
            uiView.grabFocus()
        } else if !enabled && wasEnabled {
            uiView.resignFirstResponder()
        }
    }
}

final class MediaKeyCatcherView: UIView {
    var onKey: ((MediaShortcutKey) -> Void)?
    var enabled = true

    override var canBecomeFirstResponder: Bool { enabled }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && enabled { grabFocus() }
    }

    func grabFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.window != nil, self.enabled else { return }
            if !self.isFirstResponder { _ = self.becomeFirstResponder() }
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard enabled else {
            super.pressesBegan(presses, with: event)
            return
        }
        var handled = false
        for press in presses {
            guard let key = press.key else { continue }
            if handle(key) { handled = true }
        }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    private func handle(_ key: UIKey) -> Bool {
        let shift = key.modifierFlags.contains(.shift)
        switch key.keyCode {
        case .keyboardLeftArrow:
            onKey?(shift ? .prevTrack : .skipBackward)
            return true
        case .keyboardRightArrow:
            onKey?(shift ? .nextTrack : .skipForward)
            return true
        case .keyboardUpArrow:
            onKey?(.volumeUp)
            return true
        case .keyboardDownArrow:
            onKey?(.volumeDown)
            return true
        case .keyboardSpacebar:
            onKey?(.togglePlay)
            return true
        default:
            return false
        }
    }
}

/// PC 영상 링크(HLS) / PC 파일 바로 재생을 AVPlayer 로 보여 주는 덮개.
/// 원본 비율(`resizeAspect`)로 꽉 차게 그리고, AirPlay 로 TV 에 그대로 보낼 수 있다.
///
/// v0.3.3 · PC v0.10.2
/// - 화질 선택 UI: `/state` 의 `qualities`·`quality_mode` → `자동` + 지원하는 최대 화질(4K·1440p·1080p…).
///   `ok == false` 는 흐리게 두고 누르면 `why` 를 안내한다. 고르면 `POST /quality`.
/// - 시간 표시: `vod.start + currentTime` / 전체 길이는 `/state.duration`.
/// - 시크: 만든 구간 안이면 플레이어가 바로 옮기고, `vod.start` 이전·아직 안 만든 곳이면 `POST /vod-seek`.
///
/// v0.3.9 — 하단 컨트롤 바 전면 개편(시안 duckcast-player-bar-mockup-v2.png)
/// - 1행: `현재 시간` · 재생바 · `전체 시간` (영상 바로 아래 밀착)
/// - 2행: 좌 `내 재생목록` 배지(탭 → 다른 재생목록 고르기 팝업) · `현재 N/M · 다음 K/M` · `다음: 제목`
///         가운데 `이전 트랙` · `-10초` · `재생/일시정지` · `+10초` · `다음 트랙`
///         우 `음량`(아이콘 탭 → 음소거) · 컴팩트 화질(`1080p ▾` 팝오버) · `AirPlay` · `가리기(⌄)`
/// - 키보드 단축키(무표시): ←/→ 10초 · Shift+←/→ 이전·다음 트랙 · ↑/↓ 음량 · Space 재생/일시정지
/// - 2단계 탭 + 자동 숨김: 숨김 상태에서 화면 탭 → 하단바만 표시(재생 유지),
///   하단바가 떠 있을 때 영상 탭 → 재생·일시정지. 재생 중 3초 무입력 자동 숨김 + `⌄` 로 즉시 숨김.
/// - 상단 왼쪽 `≡ 메뉴` 버튼 자리(`headerLeading`)를 비워 제목 캡슐이 절대 겹치지 않는다.
///
/// v0.3.13 빌드 25 — 링크 재생 중 재생바가 숨을 때 **상단 제목 캡슐(+파일 재생의 닫기 ✕)도 함께**
/// 부드럽게 숨는다(PlayerScreen 의 상단 바·왼쪽 `≡` 메뉴도 같은 `barsVisible` 을 보고 같이 숨는다).
/// 화면 탭 → 위(제목)·아래(재생바)가 함께 나타난다. 도구 시트가 열려 있는 동안(`controlsPinned`)은
/// 자동 숨김을 멈추고 컨트롤을 띄워 둔다.
struct MediaPlayerOverlay: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var controller: MediaPlayerController

    /// v0.3.9 — 왼쪽 위 `≡ 메뉴` 버튼과 제목 캡슐 사이 간격(메뉴 버튼 폭 + 14pt 이상).
    var headerLeading: CGFloat = 86
    /// v0.3.9 — 화면 맨 위에서 상단 줄이 내려올 거리(iPhone 위쪽 막대 아래로).
    var headerTop: CGFloat = 0
    /// v0.3.9 — 글자 입력 바가 떠 있으면 키보드 단축키를 잡지 않는다.
    var keyboardEnabled: Bool = true
    /// v0.3.9 — 하단 컨트롤 바 보임/숨김. PlayerScreen 의 [도구 열기] 버튼도 이 값을 본다.
    @Binding var barsVisible: Bool
    /// v0.3.13 빌드 25 — 도구창(아이폰 도구 시트 등)이 열려 있는지.
    /// true 인 동안은 자동 숨김을 멈추고(도구를 쓰는 중 상단 바·재생바가 사라지지 않게) 컨트롤을 보여 둔다.
    var controlsPinned: Bool = false
    /// v0.3.14 빌드 29 — 화면 가득 채운 영상(아이패드)에서 하단 재생바가 아래 단축모음 바·홈 인디케이터를 피할 여백.
    var bottomInset: CGFloat = 0

    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var hideWork: DispatchWorkItem?
    @State private var showPlaylistPicker = false
    @State private var showQualityPopover = false
    /// v0.3.9 — 재생목록 이름 목록·항목(다음 제목 계산) — 화면 PIN 길(`GET /api/playlists`).
    @State private var playlistNames: [String] = []
    @State private var playlistItems: [PlaylistItem] = []
    @State private var playlistMark = ""
    @State private var playlistBusy = false
    @State private var loadedKey = ""

    private var displayTime: Double {
        isScrubbing ? scrubTime : controller.displayTime
    }

    private var displayDuration: Double {
        controller.displayDuration
    }

    private var now: PlaylistNow? { session.pcState.playlistNow }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color.black
                AVPlayerLayerView(player: controller.player, videoGravity: .resizeAspect,
                                  reattachTick: controller.layerReattachTick)
                    .ignoresSafeArea()

                // 영상 영역 탭 받이 — 컨트롤 뒤에 깔린다(2단계 탭 · v0.3.11 레터박스 바깥 탭 → 도구 접기).
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { value in
                        handleVideoTap(at: value.location, in: geo.size)
                    })

                topRow

                VStack(spacing: 10) {
                    if controller.isLoading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .padding(14)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    if let message = controller.failedMessage, !message.isEmpty {
                        failureBox(message)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if barsVisible {
                        bottomBar(availableWidth: geo.size.width)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 8 + bottomInset)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                MediaKeyCatcher(enabled: keyboardEnabled, onKey: handleKey)
                    .frame(width: 1, height: 1)
                    .opacity(0.02)
            }
        }
        .onAppear {
            if !barsVisible { barsVisible = true }
            scheduleAutoHide()
        }
        .onDisappear {
            cancelAutoHide()
        }
        .onChange(of: barsVisible) { visible in
            // v0.3.13 빌드 25 — 상단(제목·≡ 메뉴)도 같은 값으로 숨고 나타난다.
            // 바깥(PlayerScreen 의 상단 막대 탭)에서 다시 보이게 하면 자동 숨김을 다시 건다.
            if visible {
                scheduleAutoHide()
            } else {
                cancelAutoHide()
            }
        }
        .onChange(of: controlsPinned) { pinned in
            // v0.3.13 빌드 25 — 도구창이 열려 있는 동안은 자동 숨김을 멈추고 컨트롤을 보여 둔다.
            if pinned {
                cancelAutoHide()
                if !barsVisible {
                    withAnimation(.easeInOut(duration: 0.18)) { barsVisible = true }
                }
            } else if controller.isPlaying {
                scheduleAutoHide()
            }
        }
        .onChange(of: controller.isPlaying) { playing in
            if playing {
                scheduleAutoHide()
            } else {
                cancelAutoHide()
            }
        }
        .onReceive(controller.$foregroundSyncTick) { _ in
            // v0.3.12 빌드 20 — 잠금 해제·다른 앱에서 복귀하면 진행바·재생 버튼·반복 버튼을
            // 현재 재생 위치에 다시 맞추고(드래그 중이던 값이 남지 않게), 하단바 자동 숨김도 다시 건다.
            isScrubbing = false
            scrubTime = controller.displayTime
            if controller.isPlaying { scheduleAutoHide() }
        }
        .task(id: playlistReloadKey) {
            await reloadPlaylistIfNeeded()
        }
    }

    // MARK: - 상단 줄 (제목 · 닫기 · AirPlay TV 배지)

    private var topRow: some View {
        HStack(spacing: 10) {
            if !controller.isHLS {
                Button {
                    controller.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("영상 닫기")
            }
            if !controller.title.isEmpty {
                Text(controller.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.5)))
            }
            Spacer(minLength: 10)
            if controller.isExternalPlaybackActive {
                // v0.3.8 — AirPlay TV로 보내는 중임을 알려 준다(이때는 TV 가 PC 주소에서 직접 받는다).
                Label("AirPlay TV", systemImage: "airplayvideo")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.blue.opacity(0.85)))
            }
        }
        .padding(.leading, headerLeading)
        .padding(.trailing, 12)
        .padding(.top, headerTop + 10)
        // v0.3.13 빌드 25 — 상단 제목 캡슐(과 파일 재생의 닫기 ✕)도 재생바와 함께 숨고 나타난다.
        .opacity(barsVisible ? 1 : 0)
        .allowsHitTesting(barsVisible)
        .animation(.easeInOut(duration: 0.18), value: barsVisible)
    }

    private func failureBox(_ message: String) -> some View {
        VStack(spacing: 10) {
            Text(message)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            // v0.3.8 — 실패한 영상을 새 아이템으로 다시 연다(예전에는 새로고침해도 안 열렸다).
            Button {
                controller.retryNow()
            } label: {
                Label("다시 시도", systemImage: "arrow.clockwise")
                    .font(.footnote.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.7)))
        .padding(.horizontal, 24)
    }

    // MARK: - 하단 컨트롤 바

    private func bottomBar(availableWidth: CGFloat) -> some View {
        let wide = availableWidth >= 700
        return VStack(spacing: 6) {
            timeRow
            if wide {
                wideControlRow
            } else {
                compactControlRow
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color.black.opacity(0.62))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.14), lineWidth: 1))
        )
    }

    /// 1행 — 왼쪽 현재 시간 · 재생바 · 오른쪽 전체 시간.
    /// v0.3.10 — 재생바를 직접 그려 미리 받아 둔(버퍼) 구간을 트랙 위에 반투명하게 보여 준다.
    private var timeRow: some View {
        HStack(spacing: 8) {
            Text(MediaPlayerOverlay.clock(displayTime))
                .font(.footnote.monospacedDigit().weight(.medium))
                .foregroundStyle(.white)
                .frame(minWidth: 36, alignment: .trailing)
            BufferedSeekBar(value: scrubBinding,
                            duration: max(1, displayDuration),
                            buffered: controller.bufferedRanges) { editing in
                noteActivity()
                if editing {
                    scrubTime = controller.displayTime
                    isScrubbing = true
                } else if isScrubbing {
                    isScrubbing = false
                    commitScrub(scrubTime)
                }
            }
            .frame(height: 28)
            .disabled(displayDuration <= 0)
            Text(MediaPlayerOverlay.clock(displayDuration))
                .font(.footnote.monospacedDigit().weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(minWidth: 36, alignment: .leading)
        }
    }

    /// 넓을 때(아이패드 가로 + 도구 접힘) — 시안처럼 한 줄: 좌 정보 · 가운데 조작 · 우 음량/화질/AirPlay/가리기.
    private var wideControlRow: some View {
        HStack(spacing: 8) {
            playlistInfo
                .frame(maxWidth: .infinity, alignment: .leading)
            centerControls
            rightControls(volumeSliderWidth: 72)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    /// 좁을 때(도구 펼침·세로) — 첫 줄 좌 정보 + 우 조작, 둘째 줄 가운데 조작.
    private var compactControlRow: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                playlistInfo
                Spacer(minLength: 4)
                rightControls(volumeSliderWidth: 44)
            }
            centerControls
        }
    }

    // MARK: 좌 — 내 재생목록 배지 · 현재/다음 번호 · 다음 제목

    private var playlistInfo: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Button {
                    noteActivity()
                    showPlaylistPicker = true
                } label: {
                    HStack(spacing: 3) {
                        Text(playlistBadgeText)
                            .font(.caption2.weight(.bold))
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 8, weight: .bold))
                    }
                    .foregroundStyle(Color(red: 0.45, green: 0.75, blue: 1.0))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.black.opacity(0.45)))
                    .overlay(Capsule().stroke(Color(red: 0.3, green: 0.62, blue: 1.0).opacity(0.85), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("내 재생목록 — 다른 재생목록 고르기")
                .popover(isPresented: $showPlaylistPicker) {
                    playlistPicker
                }

                if let now = now {
                    Text(countText(now))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Text(nextText)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var playlistBadgeText: String {
        if let name = now?.name, !name.isEmpty { return name }
        return "내 재생목록"
    }

    private func countText(_ now: PlaylistNow) -> String {
        var text = "현재 \(now.number)/\(now.count)"
        if now.hasNext, now.number + 1 <= now.count {
            text += " · 다음 \(now.number + 1)/\(now.count)"
        }
        return text
    }

    private var nextText: String {
        guard let now = now else { return "다음: 없음" }
        guard now.hasNext else { return "다음: 없음" }
        if let item = playlistItems.first(where: { $0.index == now.index + 1 }) {
            if !item.title.isEmpty { return "다음: \(item.title)" }
            return "다음: " + (item.wait ? "제목 찾는 중…" : "(제목 없음)")
        }
        if now.number + 1 <= now.count { return "다음: \(now.number + 1)/\(now.count)" }
        return "다음: 없음"
    }

    // MARK: 가운데 — 이전 트랙 · -10초 · 재생/일시정지 · +10초 · 다음 트랙

    private var centerControls: some View {
        HStack(spacing: 6) {
            circleControl(icon: "backward.end.fill", size: 34,
                          enabled: now?.hasPrev ?? false, label: "이전 트랙") {
                stepTrack("prev")
            }
            skipControl("-10초", label: "10초 전", action: { skip(by: -10) })
            circleControl(icon: controller.isPlaying ? "pause.fill" : "play.fill", size: 48,
                          prominent: true, enabled: true,
                          label: controller.isPlaying ? "일시정지" : "재생") {
                controller.togglePlay()
            }
            skipControl("+10초", label: "10초 후", action: { skip(by: 10) })
            circleControl(icon: "forward.end.fill", size: 34,
                          enabled: now?.hasNext ?? false, label: "다음 트랙") {
                stepTrack("next")
            }
            // v0.3.12 — 반복: 끔 → 전체 반복 → 한 곡 반복 → 끔.
            repeatControl
        }
    }

    /// v0.3.12 — 반복 버튼(아이콘만).
    /// 반복 끔 `repeat`(흐림) → 전체 반복 `repeat`(파란 강조) → 한 곡 반복 `repeat.1`(파란 강조) → 끔.
    private var repeatControl: some View {
        let mode = session.mediaRepeatMode
        let active = mode != .off
        return Button {
            noteActivity()
            session.cycleMediaRepeatMode()
        } label: {
            Image(systemName: mode.symbolName)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(0.45))
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(active ? Color(red: 0.16, green: 0.56, blue: 0.99) : Color.white.opacity(0.10))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("반복: \(mode.title) — 탭하면 바뀜")
    }

    private func circleControl(icon: String, size: CGFloat, prominent: Bool = false,
                               enabled: Bool, label: String,
                               action: @escaping () -> Void) -> some View {
        Button {
            noteActivity()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(prominent ? Color.white : Color.white.opacity(enabled ? 1 : 0.4))
                .frame(width: size, height: size)
                .background(
                    Circle().fill(prominent ? Color(red: 0.16, green: 0.56, blue: 0.99)
                                            : Color.white.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func skipControl(_ title: String, label: String,
                             action: @escaping () -> Void) -> some View {
        Button {
            noteActivity()
            action()
        } label: {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    // MARK: 우 — 음량 · 컴팩트 화질 · AirPlay · 가리기

    private func rightControls(volumeSliderWidth: CGFloat) -> some View {
        HStack(spacing: 6) {
            volumeControl(sliderWidth: volumeSliderWidth)
            if showsQuality {
                qualityButton
            }
            AirPlayVideoButton(tint: .white)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.white.opacity(0.14)))
                .accessibilityLabel("AirPlay")
            Button {
                hideBars()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("하단바 가리기")
        }
    }

    private var volumeIconName: String {
        if session.muted || session.volume <= 0.001 { return "speaker.slash.fill" }
        if session.volume < 0.34 { return "speaker.wave.1.fill" }
        if session.volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func volumeControl(sliderWidth: CGFloat) -> some View {
        HStack(spacing: 3) {
            // v0.3.9 — 음량 아이콘을 누르면 음소거 토글(아이콘도 소리 켬/음소거로 바뀐다).
            Button {
                noteActivity()
                session.muted.toggle()
            } label: {
                Image(systemName: volumeIconName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(session.muted ? Color.orange : Color.white)
                    .frame(width: 26, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.muted ? "음소거 해제" : "음소거")
            Slider(value: volumeBinding, in: 0...1)
                .frame(width: sliderWidth)
                .tint(.white)
                .accessibilityLabel("음량")
        }
        .padding(.horizontal, 5)
        .frame(height: 32)
        .background(Capsule().fill(Color.white.opacity(0.14)))
    }

    private var volumeBinding: Binding<Double> {
        Binding(get: { session.muted ? 0 : session.volume },
                set: { value in
                    noteActivity()
                    if session.muted { session.muted = false }
                    session.volume = max(0, min(1, value))
                })
    }

    private var showsQuality: Bool {
        controller.isHLS && !session.pcState.qualities.isEmpty
    }

    private var qualityLabel: String {
        if session.pcState.qualityMode != "manual" { return "자동" }
        if let quality = session.pcState.qualities.first(where: { $0.current }) {
            return quality.displayLabel
        }
        let height = session.pcState.qualityHeight
        if height > 0 { return height == 2160 ? "4K" : "\(height)p" }
        return "화질"
    }

    private var qualityButton: some View {
        Button {
            noteActivity()
            showQualityPopover = true
        } label: {
            HStack(spacing: 3) {
                Text(qualityLabel)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(Capsule().fill(Color(red: 0.16, green: 0.56, blue: 0.99).opacity(0.9)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("화질 \(qualityLabel)")
        .popover(isPresented: $showQualityPopover) {
            qualityPopover
        }
    }

    private var qualityPopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("화질 선택")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 4)
            Button {
                session.setQuality("auto")
                showQualityPopover = false
                noteActivity()
            } label: {
                qualityPopoverRow(title: "자동",
                                  selected: session.pcState.qualityMode != "manual",
                                  enabled: true)
            }
            .buttonStyle(.plain)
            ForEach(session.pcState.qualities) { quality in
                Button {
                    if quality.ok {
                        session.setQuality(String(quality.height))
                        showQualityPopover = false
                    } else {
                        session.showNotice(quality.why.isEmpty
                                           ? "이 화질은 지금 이 PC 에서 틀 수 없어요."
                                           : quality.why)
                    }
                    noteActivity()
                } label: {
                    qualityPopoverRow(title: quality.displayLabel,
                                      selected: session.pcState.qualityMode == "manual" && quality.current,
                                      enabled: quality.ok)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.bottom, 8)
        .frame(minWidth: 150)
    }

    private func qualityPopoverRow(title: String, selected: Bool, enabled: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.footnote.weight(selected ? .bold : .regular))
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
            Spacer(minLength: 8)
            if selected {
                Image(systemName: "checkmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.45)
    }

    // MARK: - 내 재생목록 고르기 팝업

    private var playlistPicker: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("다른 재생목록 고르기")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)
            if playlistNames.isEmpty {
                Text(playlistBusy ? "재생목록을 불러오는 중…" : "재생목록이 없어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(playlistNames, id: \.self) { name in
                            Button {
                                pickPlaylist(name)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: name == now?.name ? "checkmark.circle.fill" : "circle")
                                        .font(.footnote)
                                        .foregroundStyle(name == now?.name ? Color.accentColor : Color.secondary)
                                    Text(name)
                                        .font(.footnote)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(playlistBusy)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 8)
                }
                .frame(maxHeight: 240)
            }
        }
        .frame(minWidth: 220, idealWidth: 250)
    }

    private var playlistReloadKey: String {
        let name = now?.name ?? ""
        let index = now?.index ?? -1
        let count = now?.count ?? 0
        return "\(session.connection?.id.uuidString ?? "")|\(name)|\(index)|\(count)"
    }

    private func reloadPlaylistIfNeeded() async {
        guard session.connection != nil, session.pcState.hasScreenPlaylistAPI else { return }
        let key = playlistReloadKey
        if key == loadedKey { return }
        loadedKey = key
        let name = now?.name ?? ""
        do {
            let show = try await session.screenPlaylists(name: name)
            await MainActor.run {
                playlistNames = show.lists
                playlistItems = show.items
                playlistMark = show.mark
            }
        } catch {
            // 재생목록을 못 불러와도 재생·시크는 그대로 된다(다음 제목만 번호로 보인다).
        }
    }

    private func pickPlaylist(_ name: String) {
        showPlaylistPicker = false
        guard !playlistBusy else { return }
        playlistBusy = true
        Task {
            do {
                let show = try await session.screenPlaylists(name: name)
                if show.items.isEmpty {
                    await MainActor.run {
                        playlistBusy = false
                        session.showNotice("‘\(name)’ 재생목록은 비어 있어요.")
                    }
                    return
                }
                _ = try await session.screenPlaylistAct(["do": "play", "name": name, "index": 0, "mark": show.mark])
                await MainActor.run {
                    playlistBusy = false
                    playlistNames = show.lists
                    playlistItems = show.items
                    playlistMark = show.mark
                    session.pollState()
                    session.pollStateBurst()
                }
            } catch {
                await MainActor.run {
                    playlistBusy = false
                    session.showNotice(DuckCastSession.describe(error))
                }
            }
        }
    }

    // MARK: - 재생 조작

    private var scrubBinding: Binding<Double> {
        Binding(get: { isScrubbing ? scrubTime : controller.displayTime },
                set: { value in
                    if !isScrubbing { isScrubbing = true }
                    scrubTime = value
                })
    }

    private func commitScrub(_ value: Double) {
        let limit = displayDuration > 0 ? displayDuration : value
        let target = max(0, min(value, limit))
        if controller.isHLS {
            session.seekVodAbsolute(target)
        } else {
            controller.seek(to: target)
        }
    }

    private func skip(by delta: Double) {
        guard displayDuration > 0 else { return }
        let target = max(0, min(displayDuration, displayTime + delta))
        commitScrub(target)
    }

    private func stepTrack(_ direction: String) {
        guard let now = now else { return }
        if direction == "next" && !now.hasNext { return }
        if direction == "prev" && !now.hasPrev { return }
        session.stepPlaylist(direction)
    }

    // MARK: - 2단계 탭 · 3초 자동 숨김 · 키보드 단축키

    /// v0.3.11 — 지금 보이는 영상(원본 비율 · `resizeAspect`)의 사각형. 이 바깥이 검은 여백(레터박스)이다.
    private func videoContentRect(in container: CGSize) -> CGRect {
        let video = controller.videoSize
        guard video.width > 1, video.height > 1, container.width > 1, container.height > 1 else {
            // 영상 크기를 아직 모르면 전체를 영상으로 본다(예전처럼 두 단계 탭).
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / video.width, container.height / video.height)
        let fitted = CGSize(width: video.width * scale, height: video.height * scale)
        return CGRect(x: (container.width - fitted.width) / 2,
                      y: (container.height - fitted.height) / 2,
                      width: fitted.width, height: fitted.height)
    }

    private func handleVideoTap(at point: CGPoint, in container: CGSize) {
        // v0.3.11 — PC 화면 모드와 같이, 영상 바깥 바깥 테두리(레터박스 빈 여백)를 탭하면 도구(사이드바)를 접는다.
        // (재생 컨트롤 바 버튼들은 이 받이 위에 있어 그대로 동작한다.)
        if !videoContentRect(in: container).contains(point) {
            session.requestSidebarCollapse()
            return
        }
        if !barsVisible {
            // 1회 탭 — 하단바만 먼저 보여 준다(영상은 멈추지 않는다).
            withAnimation(.easeInOut(duration: 0.18)) { barsVisible = true }
            scheduleAutoHide()
        } else {
            // 하단바가 떠 있을 때 영상 탭 → 재생·일시정지.
            controller.togglePlay()
            scheduleAutoHide()
        }
    }

    private func handleKey(_ key: MediaShortcutKey) {
        if !barsVisible {
            withAnimation(.easeInOut(duration: 0.18)) { barsVisible = true }
        }
        switch key {
        case .skipBackward: skip(by: -10)
        case .skipForward: skip(by: 10)
        case .prevTrack: stepTrack("prev")
        case .nextTrack: stepTrack("next")
        case .volumeUp: changeVolume(0.1)
        case .volumeDown: changeVolume(-0.1)
        case .togglePlay: controller.togglePlay()
        }
        scheduleAutoHide()
    }

    private func changeVolume(_ delta: Double) {
        if session.muted { session.muted = false }
        session.volume = max(0, min(1, session.volume + delta))
    }

    private func noteActivity() {
        guard barsVisible else { return }
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        hideWork?.cancel()
        hideWork = nil
        guard barsVisible, controller.isPlaying, !controlsPinned else { return }
        let work = DispatchWorkItem {
            if controller.isPlaying {
                withAnimation(.easeInOut(duration: 0.18)) { barsVisible = false }
            }
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }

    private func cancelAutoHide() {
        hideWork?.cancel()
        hideWork = nil
    }

    private func hideBars() {
        cancelAutoHide()
        withAnimation(.easeInOut(duration: 0.18)) { barsVisible = false }
    }

    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

/// v0.3.10 — 링크 재생바(시크바).
/// - 트랙(반투명 회색) 위에 **미리 받아 둔(버퍼) 구간**을 더 밝게 겹쳐 보여 주고,
///   지금 재생 위치까지 파란색으로 채운다.
/// - 아무 곳이나 누르거나 끌어서 위치를 옮긴다(`Slider` 의 `onEditingChanged` 와 같은 때에 알린다).
struct BufferedSeekBar: View {
    @Binding var value: Double
    let duration: Double
    let buffered: [ClosedRange<Double>]
    let onEditingChanged: (Bool) -> Void

    @State private var dragging = false

    private let trackHeight: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let height = max(1, geo.size.height)
            let span = max(0.001, duration)
            let progress = CGFloat(min(1, max(0, value / span)))
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: width, height: trackHeight)
                    .position(x: width / 2, y: height / 2)
                ForEach(Array(buffered.indices), id: \.self) { index in
                    let range = buffered[index]
                    let lo = CGFloat(min(1, max(0, range.lowerBound / span)))
                    let hi = CGFloat(min(1, max(0, range.upperBound / span)))
                    let barWidth = max(2, width * (hi - lo))
                    Capsule()
                        .fill(Color.white.opacity(0.46))
                        .frame(width: barWidth, height: trackHeight)
                        .position(x: width * lo + barWidth / 2, y: height / 2)
                }
                Capsule()
                    .fill(Color(red: 0.25, green: 0.62, blue: 0.98))
                    .frame(width: max(0, width * progress), height: trackHeight)
                    .position(x: max(0, width * progress) / 2, y: height / 2)
                Circle()
                    .fill(Color.white)
                    .frame(width: dragging ? 16 : 12, height: dragging ? 16 : 12)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .position(x: min(max(0, width * progress), width), y: height / 2)
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        if !dragging {
                            dragging = true
                            onEditingChanged(true)
                        }
                        let x = min(max(0, gesture.location.x), width)
                        value = Double(x / width) * duration
                    }
                    .onEnded { gesture in
                        let x = min(max(0, gesture.location.x), width)
                        value = Double(x / width) * duration
                        dragging = false
                        onEditingChanged(false)
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("재생 위치")
        .accessibilityValue(MediaPlayerOverlay.clock(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(max(0, value + 10), max(0, duration))
            case .decrement: value = max(0, value - 10)
            default: break
            }
        }
    }
}

import SwiftUI
import AVKit
import AVFoundation
import UIKit

/// AVPlayer 를 그리는 UIView — 레이어 자체가 AVPlayerLayer.
struct AVPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.backgroundColor = .black
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        uiView.playerLayer.videoGravity = videoGravity
    }
}

final class PlayerLayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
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

/// PC 영상 링크(HLS) / PC 파일 바로 재생을 AVPlayer 로 보여 주는 덮개.
/// 원본 비율(`resizeAspect`)로 꽉 차게 그리고, AirPlay 로 TV 에 그대로 보낼 수 있다.
///
/// v0.3.3 · PC v0.10.2
/// - 화질 선택 UI: `/state` 의 `qualities`·`quality_mode` → `자동` + 지원하는 최대 화질(4K·1440p·1080p…).
///   `ok == false` 는 흐리게 두고 누르면 `why` 를 안내한다. 고르면 `POST /quality`.
/// - 시간 표시: `vod.start + currentTime` / 전체 길이는 `/state.duration`.
/// - 시크: 만든 구간 안이면 플레이어가 바로 옮기고, `vod.start` 이전·아직 안 만든 곳이면 `POST /vod-seek`.
struct MediaPlayerOverlay: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var controller: MediaPlayerController

    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0

    private var displayTime: Double {
        isScrubbing ? scrubTime : controller.displayTime
    }

    private var displayDuration: Double {
        controller.displayDuration
    }

    var body: some View {
        ZStack {
            Color.black
            AVPlayerLayerView(player: controller.player, videoGravity: .resizeAspect)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if !controller.isHLS {
                        Button {
                            controller.stop()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                        }
                        .buttonStyle(.plain)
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
                    Spacer(minLength: 0)
                    if controller.isExternalPlaybackActive {
                        // v0.3.8 — AirPlay TV로 보내는 중임을 알려 준다(이때는 TV 가 PC 주소에서 직접 받는다).
                        Label("AirPlay TV", systemImage: "airplayvideo")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(Color.blue.opacity(0.85)))
                    }
                    AirPlayVideoButton(tint: .white)
                        .frame(width: 44, height: 38)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                    Button {
                        controller.togglePlay()
                    } label: {
                        Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)

                Spacer(minLength: 0)

                if controller.isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .padding(14)
                        .background(Circle().fill(Color.black.opacity(0.5)))
                }
                if let message = controller.failedMessage, !message.isEmpty {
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

                Spacer(minLength: 0)

                bottomControls
                    .padding(.bottom, 12)
            }
        }
    }

    @ViewBuilder
    private var bottomControls: some View {
        VStack(spacing: 8) {
            // v0.3.3 — 화질 선택(자동 + 지원하는 최대 화질까지).
            if controller.isHLS && !session.pcState.qualities.isEmpty {
                qualityRow
            }
            if displayDuration > 0 {
                VStack(spacing: 4) {
                    Slider(value: scrubBinding, in: 0...max(1, displayDuration)) { editing in
                        if editing {
                            scrubTime = controller.displayTime
                            isScrubbing = true
                        } else if isScrubbing {
                            isScrubbing = false
                            commitScrub(scrubTime)
                        }
                    }
                    .tint(.white)
                    .padding(.horizontal, 18)

                    Text("\(MediaPlayerOverlay.clock(displayTime)) / \(MediaPlayerOverlay.clock(displayDuration))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.black.opacity(0.5)))
                }
            }
        }
    }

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

    private var qualityRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                qualityChip(title: "자동",
                            selected: session.pcState.qualityMode != "manual",
                            enabled: true) {
                    session.setQuality("auto")
                }
                ForEach(session.pcState.qualities) { quality in
                    qualityChip(title: quality.displayLabel,
                                selected: session.pcState.qualityMode == "manual" && quality.current,
                                enabled: quality.ok) {
                        if quality.ok {
                            session.setQuality(String(quality.height))
                        } else {
                            session.showNotice(quality.why.isEmpty
                                               ? "이 화질은 지금 이 PC 에서 틀 수 없어요."
                                               : quality.why)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
        }
    }

    private func qualityChip(title: String, selected: Bool, enabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(selected ? .bold : .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(selected ? Color.blue.opacity(0.9) : Color.black.opacity(0.55)))
                .overlay(Capsule().stroke(Color.white.opacity(selected ? 0.0 : 0.22), lineWidth: 1))
                .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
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

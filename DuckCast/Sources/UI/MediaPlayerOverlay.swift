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
struct MediaPlayerOverlay: View {
    @ObservedObject var controller: MediaPlayerController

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
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.7)))
                        .padding(.horizontal, 24)
                }
                if controller.duration > 0 {
                    Text("\(MediaPlayerOverlay.clock(controller.currentTime)) / \(MediaPlayerOverlay.clock(controller.duration))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Color.black.opacity(0.5)))
                        .padding(.bottom, 12)
                }
            }
        }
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

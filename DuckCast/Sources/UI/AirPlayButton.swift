import SwiftUI
import AVKit
import UIKit

/// 시스템 AirPlay 경로 고르기 버튼.
///
/// v0.3.10 — 영상(TV 화면) 송출용 AirPlay 버튼은 **`prioritizesVideoDevices = true`** 로 둔다.
/// 예전에는 false(소리 출력 경로)라 `AVRoutePickerView` 가 TV 를 오디오 전용 경로로 먼저 연결해
/// TV 가 '음악 재생'으로 인식하고 무한 버퍼링에 걸렸다.
/// 소리만 보내는 자리라면 `prioritizesVideoDevices: false` 로 소리 출력 경로를 고를 수 있다.
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .label
    /// true(기본) = 영상 기기(AirPlay 화면) 우선 — 링크 영상(TV) 송출용.
    var prioritizesVideoDevices: Bool = true

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = tint
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = prioritizesVideoDevices
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
        if uiView.prioritizesVideoDevices != prioritizesVideoDevices {
            uiView.prioritizesVideoDevices = prioritizesVideoDevices
        }
    }
}

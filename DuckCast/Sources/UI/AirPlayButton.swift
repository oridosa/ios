import SwiftUI
import AVKit
import UIKit

/// 시스템 AirPlay 경로 고르기 버튼(소리 출력 경로). 영상 전체를 TV로 보내려면 제어센터의 화면 미러링을 쓴다.
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .label

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = tint
        view.activeTintColor = .systemBlue
        view.prioritizesVideoDevices = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tint
    }
}

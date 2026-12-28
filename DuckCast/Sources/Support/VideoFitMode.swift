import AVFoundation

/// 화면 비율 모드 (v0.3.3) — 원본 비율 / 가득 채우기 / 늘리기.
enum VideoFitMode: String, CaseIterable, Identifiable, Hashable {
    case aspectFit
    case aspectFill
    case fill

    var id: String { rawValue }

    var label: String {
        switch self {
        case .aspectFit: return "원본 비율"
        case .aspectFill: return "가득 채우기"
        case .fill: return "늘리기"
        }
    }

    var gravity: AVLayerVideoGravity {
        switch self {
        case .aspectFit: return .resizeAspect
        case .aspectFill: return .resizeAspectFill
        case .fill: return .resize
        }
    }
}

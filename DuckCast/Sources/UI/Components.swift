import SwiftUI
import UIKit

/// 화면 위에 잠깐 뜨는 안내 문구.
struct NoticeToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(Color.black.opacity(0.8))
            )
            .padding(.horizontal, 24)
            .allowsHitTesting(false)
    }
}

/// 연결 중·다시 연결 중 화면 가운데 표시.
struct LoadingOverlay: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(.white)
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.7))
        )
    }
}

/// 연결 실패 화면.
struct FailureOverlay: View {
    let message: String
    let onRetry: () -> Void
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(.orange)
            Text("PC에 연결할 수 없어요")
                .font(.headline)
                .foregroundStyle(.white)
            Text(message)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("다시 시도", action: onRetry)
                    .buttonStyle(.borderedProminent)
                Button("돌아가기", action: onBack)
                    .buttonStyle(.bordered)
                    .tint(.white)
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(
            RoundedRectangle(cornerRadius: 20).fill(Color.black.opacity(0.78))
        )
        .padding(24)
    }
}

/// PC가 '대기 모드'(창을 PC로 돌려보낸 상태)일 때 영상 위에 뜨는 띠.
struct RestingBanner: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "pause.circle")
                .font(.system(size: 34))
            Text("PC가 대기 모드예요")
                .font(.subheadline.weight(.semibold))
            Text("오른쪽 도구의 '화면 전환'에서 'PC 전체 화면'이나 창을 골라 주세요.")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.7))
        )
        .padding(24)
    }
}

/// v0.3.6 · PC v0.10.4 (#807-5) — PC가 절전모드(화면 어두워짐)일 때 영상 위에 뜨는 띠.
struct SleepingBanner: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 34))
            Text("PC 화면 어두워짐 · 절전모드")
                .font(.subheadline.weight(.semibold))
            Text("PC에서 아무 키나 마우스를 누르거나, 왼쪽 위 메뉴의 [절전 해제]를 누르면 돌아와요.")
                .font(.caption)
                .multilineTextAlignment(.center)
        }
        .foregroundStyle(.white)
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 16).fill(Color.black.opacity(0.7))
        )
        .padding(24)
    }
}

/// 어두운 영상 위에 얹는 동그란 버튼 배경.
struct FloatingIconButton: View {
    let systemName: String
    var label: String? = nil
    var active: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemName)
                    .font(.system(size: 17, weight: .semibold))
                if let label = label {
                    Text(label)
                        .font(.footnote.weight(.semibold))
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, label == nil ? 12 : 14)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(active ? Color.blue.opacity(0.9) : Color.black.opacity(0.55))
            )
            .overlay(
                Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}

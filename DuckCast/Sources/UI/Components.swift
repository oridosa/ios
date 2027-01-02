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

/// v0.3.15 빌드 32 · PC v0.10.15 — PC 가 이 기기를 일시정지했을 때(`/ws {"paused": true}` · `/state.paused`) 화면 전체를 덮는 대기 막.
/// 로그아웃·연결 끊김이 아니다 — 소켓·폴링은 그대로 돌면서 `{"paused": false}` / `/state.paused == false` 를 기다리고,
/// 재개되면 이 막이 저절로 사라지고 그 자리에서 이어 간다.
struct PausedShieldView: View {
    let onDisconnect: () -> Void

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color.black.opacity(0.72))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 10) {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("PC에서 일시정지됐어요 · 재개 대기 중")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                Text("PC에서 이 기기의 [재개]를 누르면 바로 이어져요.\n연결은 그대로 열려 있어요.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                Button(role: .destructive) {
                    onDisconnect()
                } label: {
                    Label("연결 끊기", systemImage: "xmark.circle")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .padding(.top, 6)
            }
            .padding(22)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.black.opacity(0.78)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.14), lineWidth: 1))
            .padding(28)
        }
    }
}

/// v0.3.13 빌드 26 · 클로드 #890 — PC 끄기 카운트다운 배너(`/state.shutdown.left > 0`).
/// 화면 위쪽에 크게 `N초 뒤 PC를 꺼요` 와 `[취소]` 버튼을 보여 준다.
/// `[취소]` → `POST /api/shutdown cancel=1` (DuckCastSession.cancelShutdown).
struct ShutdownCountdownBanner: View {
    let seconds: Int
    let busy: Bool
    let onCancel: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "power")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)
            Text("\(seconds)초 뒤 PC를 꺼요")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Button(action: onCancel) {
                Group {
                    if busy {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Text("취소")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(minWidth: 52, minHeight: 34)
                .padding(.horizontal, 6)
                .background(Capsule().fill(Color.white.opacity(0.22)))
                .overlay(Capsule().stroke(Color.white.opacity(0.55), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityLabel("PC 끄기 취소")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(red: 0.72, green: 0.12, blue: 0.12).opacity(0.94))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.28), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.4), radius: 14, x: 0, y: 6)
        .frame(maxWidth: 420)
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

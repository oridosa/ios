import SwiftUI
import UIKit

/// 마우스 패드 모드가 켜져 있을 때만 화면 하단에 뜨는 `[좌클릭]` `[우클릭]` 버튼.
/// - 좌클릭을 꾹 누른 채 다른 손가락으로 커서를 밀면 마우스 드래그(`d`/`u` + `m`)가 된다.
/// - 우클릭은 탭 한 번.
struct TrackpadClickButtons: View {
    @EnvironmentObject var session: DuckCastSession
    @State private var leftDown = false

    var body: some View {
        HStack(spacing: 10) {
            leftButton
            // v0.3.12 · PC v0.10.10 (클로드 #867 규격 가) — 마우스 휠 클릭(가운데 단추).
            Button {
                session.noteUserInteraction()
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                let point = session.cursorPoint
                session.middleClick(x: Double(point.x), y: Double(point.y))
            } label: {
                label("휠클릭", systemImage: "cursorarrow", active: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("휠 클릭 (가운데 단추)")
            Button {
                session.noteUserInteraction()
                let point = session.cursorPoint
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                session.click(x: Double(point.x), y: Double(point.y), right: true)
            } label: {
                label("우클릭", systemImage: "cursorarrow.click.2", active: false)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            Capsule().fill(Color.black.opacity(0.5))
        )
        .overlay(
            Capsule().stroke(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    private var leftButton: some View {
        label("좌클릭", systemImage: "cursorarrow.click", active: leftDown)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        session.noteUserInteraction()
                        guard !leftDown else { return }
                        let point = session.cursorPoint
                        if session.controlEnabled && session.pcState.controlAllowed {
                            leftDown = true
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            session.dragDown(x: Double(point.x), y: Double(point.y))
                        } else if !session.controlEnabled {
                            session.showNotice("제어 모드를 켜면 눌러서 조종할 수 있어요.")
                        } else {
                            session.showNotice(session.controlHint())
                        }
                    }
                    .onEnded { _ in
                        guard leftDown else { return }
                        leftDown = false
                        let point = session.cursorPoint
                        session.dragUp(x: Double(point.x), y: Double(point.y))
                    }
            )
    }

    private func label(_ text: String, systemImage: String, active: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
            Text(text)
                .font(.footnote.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(
            Capsule().fill(active ? Color.blue.opacity(0.85) : Color.white.opacity(0.12))
        )
    }
}

import SwiftUI

struct ContentView: View {
    private let cheers: [String] = [
        "오늘도 화이팅! 🐥",
        "오리처럼 유유히~ 🌊",
        "인덕님 최고! ✨",
        "삐약삐약 성공! 🎉",
        "물갈퀴는 힘차게! 🦆",
        "맥 빌드 완료! 🛠️",
        "오리도사가 응원해요! 💛",
        "한 걸음 더! 👣"
    ]

    @State private var count: Int = 0
    @State private var cheerIndex: Int = 0

    var body: some View {
        VStack(spacing: 20) {
            Text("🐥")
                .font(.system(size: 96))
                .accessibilityLabel("귀여운 오리")

            Text("안녕, 인덕님!")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text("오리도사 맥 빌드 테스트 성공!")
                .font(.headline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)

            Text("누른 횟수: \(count)")
                .font(.title2)
                .fontWeight(.semibold)
                .monospacedDigit()
                .padding(.top, 8)

            Text(cheers[cheerIndex])
                .font(.title3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.yellow.opacity(0.25))
                )
                .animation(.easeInOut(duration: 0.2), value: cheerIndex)

            Button(action: tap) {
                Label("오리 눌러보기", systemImage: "hand.tap.fill")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .padding(.top, 8)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tap() {
        count += 1
        cheerIndex = Int.random(in: 0..<cheers.count)
    }
}

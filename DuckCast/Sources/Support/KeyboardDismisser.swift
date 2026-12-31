import UIKit

/// v0.3.2 — 키보드가 올라와 있을 때 글자 입력 칸 바깥의 다른 곳을 탭하면 키보드를 바로 내린다.
/// ("키패드 나오다가도 다른부분누르면 키보드 내려가게 해")
///
/// - 창(window)에 탭 인식기를 하나 붙이되 `cancelsTouchesInView = false`·동시 인식 허용이라
///   버튼 탭·영상 제어 터치는 그대로 전달된다(방해하지 않는다).
/// - 지금 글자를 받고 있는 입력 칸(`UITextField`·`UITextView` 등 `UITextInput`)의 네모 안을 누른 것은
///   커서 옮기기 등이므로 건드리지 않는다.
/// - 키보드 위 자주 쓰는 키 막대는 별도 키보드 창에 있어 이 인식기에 잡히지 않는다.
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()

    private final class WeakWindow {
        weak var value: UIWindow?
        init(_ value: UIWindow) { self.value = value }
    }

    private var windows: [WeakWindow] = []

    private override init() {
        super.init()
    }

    /// 지금 보이는 창들에 탭 인식기를 한 번씩만 설치한다(RootView·화면 전환 때 부른다).
    func install() {
        windows.removeAll { $0.value == nil }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for window in scene.windows where !window.isHidden && window.alpha > 0.01 {
                attach(to: window)
            }
        }
    }

    private func attach(to window: UIWindow) {
        guard !windows.contains(where: { $0.value === window }) else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.requiresExclusiveTouchType = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        windows.append(WeakWindow(window))
    }

    /// 탭된 창에서 지금 첫 응답자(first responder)인 글자 입력 칸을 찾는다.
    private func activeTextInput(in window: UIWindow) -> UIView? {
        func search(_ view: UIView) -> UIView? {
            if view.isFirstResponder, (view as? UITextInput) != nil {
                return view
            }
            for child in view.subviews {
                if let found = search(child) { return found }
            }
            return nil
        }
        return search(window)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let window = gesture.view as? UIWindow else { return }
        guard let input = activeTextInput(in: window) else { return }
        // v0.3.12 빌드 21 — PC 화면의 숨은 하드웨어 키 수신 칸은 바깥(PC 화면 등)을 눌러도 포커스를 지킨다.
        // (제어 모드에서 블루투스 키보드로 PC를 칠 때 화면을 누를 때마다 키가 끊기지 않게)
        if let field = input as? DuckTextField, field.keepsFocusOnOutsideTap { return }
        let point = gesture.location(in: window)
        let inputFrame = input.convert(input.bounds, to: window)
        // 입력 칸 안을 누른 것이면 키보드를 그냥 둔다(커서 옮기기·글자 고치기).
        if inputFrame.insetBy(dx: -2, dy: -2).contains(point) { return }
        _ = window.endEditing(true)
        _ = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                            to: nil, from: nil, for: nil)
    }

    // 버튼·영상 표면의 제스처와 함께 인식해 터치를 가로채지 않는다.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}

import SwiftUI
import UIKit

/// iOS/iPadOS 시스템 키보드(및 아이패드 외장 키보드)로 글자를 받아 DuckCast 제어 API 로 보낸다.
/// - 조합 중인 한글(마킹 텍스트)은 확정된 앞부분만 보낸다.
/// - Enter 는 키 명령(`k`), 확정된 글자는 `s`(text), 지우기는 Backspace 로 보낸다.
/// - v0.3.3 — 키보드 바로 위에 붙는 입력 바(`KeyboardInputBar`) 안에 놓인다(구 자주 쓰는 키 막대 제거).
struct SystemKeyboardField: UIViewRepresentable {
    @ObservedObject var session: DuckCastSession
    @Binding var focused: Bool
    var placeholder: String = "PC로 보낼 글자 입력"

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, focused: $focused)
    }

    func makeUIView(context: Context) -> DuckTextField {
        let field = DuckTextField()
        let coordinator = context.coordinator
        field.delegate = coordinator
        field.placeholder = placeholder
        field.font = .systemFont(ofSize: 17)
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        field.smartQuotesType = .no
        field.smartDashesType = .no
        field.smartInsertDeleteType = .no
        field.returnKeyType = .send
        field.clearButtonMode = .never
        field.textColor = .label
        field.addTarget(coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        coordinator.field = field
        field.onHardwareKey = { [weak coordinator] name in coordinator?.session.sendKey(name) }

        return field
    }

    func updateUIView(_ uiView: DuckTextField, context: Context) {
        context.coordinator.focused = $focused
        uiView.placeholder = placeholder
        if focused && !uiView.isFirstResponder {
            // 입력 바가 막 화면에 붙었을 때는 window 에 들어가기 전일 수 있어 조금 기다렸다가 다시 시도한다.
            context.coordinator.focusIfNeeded(uiView)
        } else if !focused && uiView.isFirstResponder {
            DispatchQueue.main.async { [weak uiView] in
                if let uiView = uiView, uiView.isFirstResponder {
                    uiView.resignFirstResponder()
                }
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        let session: DuckCastSession
        var focused: Binding<Bool>
        weak var field: DuckTextField?
        private var lastCommitted = ""

        init(session: DuckCastSession, focused: Binding<Bool>) {
            self.session = session
            self.focused = focused
        }

        /// 키보드 열기 — 아직 창에 안 붙었으면 잠깐 뒤에 다시 시도한다.
        func focusIfNeeded(_ field: DuckTextField, attempt: Int = 0) {
            guard focused.wrappedValue, !field.isFirstResponder else { return }
            if field.window != nil {
                _ = field.becomeFirstResponder()
                return
            }
            guard attempt < 8 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak field] in
                guard let self = self, let field = field else { return }
                self.focusIfNeeded(field, attempt: attempt + 1)
            }
        }

        @objc func editingChanged(_ textField: UITextField) {
            flush(textField)
        }

        private func setFocused(_ value: Bool) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.focused.wrappedValue != value {
                    self.focused.wrappedValue = value
                }
            }
        }

        func closeKeyboard() {
            setFocused(false)
            DispatchQueue.main.async { [weak self] in
                self?.field?.resignFirstResponder()
            }
        }

        /// 필드 글자 중 확정된 부분(마킹 텍스트 앞까지)만 지난번과 비교해 다른 부분을 보낸다.
        private func flush(_ textField: UITextField) {
            guard let text = textField.text else { return }
            let committed: String
            if let marked = textField.markedTextRange {
                let end = textField.offset(from: textField.beginningOfDocument, to: marked.start)
                committed = String(text.prefix(end))
            } else {
                committed = text
            }
            if committed == lastCommitted { return }

            let old = Array(lastCommitted)
            let new = Array(committed)
            var common = 0
            while common < old.count && common < new.count && old[common] == new[common] {
                common += 1
            }
            let deletions = old.count - common
            if deletions > 0 {
                for _ in 0..<deletions {
                    session.sendKey("Backspace")
                }
            }
            if new.count > common {
                session.sendText(String(new[common...]))
            }
            lastCommitted = committed
        }

        // MARK: - UITextFieldDelegate

        func textFieldDidBeginEditing(_ textField: UITextField) {
            setFocused(true)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            flush(textField)
            setFocused(false)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            flush(textField)
            session.sendKey("Enter")
            textField.text = ""
            lastCommitted = ""
            return false
        }

        func textField(_ textField: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            // 빈 칸에서 Backspace 를 누르면 델리게이트 range 가 (0,0), string 이 "" 로 온다 → PC로 Backspace 전송
            if string.isEmpty, range.length == 0, (textField.text ?? "").isEmpty, textField.markedTextRange == nil {
                session.sendKey("Backspace")
                return false
            }
            return true
        }
    }
}

/// v0.3.3 — 아이패드 키보드 바로 위에 붙는 글자 입력 바(`[키보드 열기]` 를 누르면 나타난다).
/// ControlPanelView 의 `.safeAreaInset(edge: .bottom)` 에 놓여 키보드가 올라오면 키보드 바로 위에 붙는다.
struct KeyboardInputBar: View {
    @ObservedObject var session: DuckCastSession
    @Binding var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            SystemKeyboardField(session: session, focused: $focused,
                                placeholder: "PC로 보낼 글자 입력 (한글·Enter 가능)")
                .frame(height: 38)
            Button {
                focused = false
                _ = UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                                    to: nil, from: nil, for: nil)
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("키보드 닫기")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemBackground))
                .shadow(color: .black.opacity(0.12), radius: 6, y: -1)
        )
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
    }
}

/// 아이패드 외장 키보드(매직키보드 등)의 방향키·Esc·Tab 같은 특수 키를 PC로 보내기 위한 텍스트 필드.
final class DuckTextField: UITextField {
    var onHardwareKey: ((String) -> Void)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            guard let key = press.key else { continue }
            if let name = DuckTextField.serverKeyName(for: key.keyCode) {
                onHardwareKey?(name)
                handled = true
            }
        }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    private static func serverKeyName(for usage: UIKeyboardHIDUsage) -> String? {
        switch usage {
        case .keyboardLeftArrow: return "ArrowLeft"
        case .keyboardRightArrow: return "ArrowRight"
        case .keyboardUpArrow: return "ArrowUp"
        case .keyboardDownArrow: return "ArrowDown"
        case .keyboardEscape: return "Escape"
        case .keyboardTab: return "Tab"
        case .keyboardDeleteForward: return "Delete"
        case .keyboardHome: return "Home"
        case .keyboardEnd: return "End"
        case .keyboardPageUp: return "PageUp"
        case .keyboardPageDown: return "PageDown"
        default: return nil
        }
    }
}

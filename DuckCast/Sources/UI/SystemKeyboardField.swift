import SwiftUI
import UIKit

/// iOS/iPadOS 시스템 키보드(및 아이패드 외장 키보드)로 글자를 받아 DuckCast 제어 API 로 보낸다.
/// - 조합 중인 한글(마킹 텍스트)은 확정된 앞부분만 보낸다.
/// - Enter 는 키 명령(`k`), 확정된 글자는 `s`(text), 지우기는 Backspace 로 보낸다.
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

        let accessory = KeyboardAccessoryBar()
        accessory.onKey = { [weak coordinator] key in coordinator?.session.sendKey(key) }
        accessory.onDone = { [weak coordinator] in coordinator?.closeKeyboard() }
        field.inputAccessoryView = accessory
        field.onHardwareKey = { [weak coordinator] name in coordinator?.session.sendKey(name) }

        return field
    }

    func updateUIView(_ uiView: DuckTextField, context: Context) {
        context.coordinator.focused = $focused
        uiView.placeholder = placeholder
        if focused && !uiView.isFirstResponder {
            DispatchQueue.main.async {
                if uiView.window != nil && !uiView.isFirstResponder {
                    uiView.becomeFirstResponder()
                }
            }
        } else if !focused && uiView.isFirstResponder {
            DispatchQueue.main.async {
                if uiView.isFirstResponder {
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

/// 시스템 키보드 위에 뜨는 자주 쓰는 키 막대(Enter·Backspace·방향키 등).
final class KeyboardAccessoryBar: UIView {
    var onKey: ((String) -> Void)?
    var onDone: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 48))
        backgroundColor = .secondarySystemBackground

        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 8
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -7),
            stack.heightAnchor.constraint(equalToConstant: 34),
        ])

        let items: [(String, String)] = [
            ("Enter", "Enter"), ("⌫", "Backspace"), ("Tab", "Tab"), ("Esc", "Escape"),
            ("←", "ArrowLeft"), ("↑", "ArrowUp"), ("↓", "ArrowDown"), ("→", "ArrowRight"),
            ("PgUp", "PageUp"), ("PgDn", "PageDown"), ("Home", "Home"), ("End", "End"),
        ]
        for (title, key) in items {
            stack.addArrangedSubview(makeButton(title: title) { [weak self] in
                self?.onKey?(key)
            })
        }
        stack.addArrangedSubview(makeButton(title: "키보드 닫기") { [weak self] in
            self?.onDone?()
        })
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeButton(title: String, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
        button.backgroundColor = .tertiarySystemFill
        button.layer.cornerRadius = 8
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

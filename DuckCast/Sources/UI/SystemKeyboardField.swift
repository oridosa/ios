import SwiftUI
import UIKit

/// iOS/iPadOS 시스템 키보드(및 아이패드 외장 키보드)로 글자를 받아 DuckCast 제어 API 로 보낸다.
/// - 조합 중인 한글(마킹 텍스트)은 확정된 앞부분만 보낸다.
/// - Enter 는 키 명령(`k`), 확정된 글자는 `s`(text), 지우기는 Backspace 로 보낸다.
/// - v0.3.4 — PC 입력칸을 누르면(`kb:2`) PC 가 보내 준 기존 글(`{"typing":true,"field":{"text":"…"}}`)을
///   입력바에 채운다. 처음 고칠 때는 PC 커서를 끝으로 옮기도록 `End` 를 먼저 보낸다.
///   블루투스 키보드를 쓰거나 가상키보드를 꺼 두면 `inputView` 를 빈 화면으로 바꿔 화면 키보드가 안 올라온다.
struct SystemKeyboardField: UIViewRepresentable {
    @ObservedObject var session: DuckCastSession
    @Binding var focused: Bool
    /// v0.3.12 — 입력칸의 지금 글(복사 아이콘 버튼이 이 값을 클립보드로 복사한다).
    @Binding var text: String
    var placeholder: String = "PC로 보낼 글자 입력"
    /// v0.3.12 빌드 21 — 자동으로 뜬 입력바: `GCKeyboard` 감지와 상관없이 가상키보드를 올리지 않고
    /// 하드웨어 키 입력은 그대로 받는다(블루투스 키보드가 감지에서 빠져도 쳐지게).
    var forceVirtualKeyboardOff: Bool = false
    /// v0.3.12 빌드 21 — PC 화면에서 제어 모드가 켜져 있는 동안 늘 하드웨어 키를 받는 숨은 입력칸.
    /// 화면에 보이지 않고, 가상키보드도 올리지 않으며, 바깥을 탭해도 포커스를 잃지 않는다.
    var backgroundKeyCatcher: Bool = false
    /// v0.3.12 빌드 21 — 앱이 다시 앞으로 나오면 +1 → 첫 응답자를 다시 잡게 한다.
    var regrabTick: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(session: session, focused: $focused, text: $text, background: backgroundKeyCatcher)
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
        coordinator.lastPrefillTick = -1
        coordinator.lastRegrabTick = regrabTick
        let virtualOff = session.suppressVirtualKeyboard || forceVirtualKeyboardOff || backgroundKeyCatcher
        coordinator.virtualKeyboardOff = virtualOff
        if virtualOff {
            field.inputView = UIView(frame: .zero)
        }
        if backgroundKeyCatcher {
            // v0.3.12 빌드 21 — 숨은 키 수신 칸: 보이지도 않고, 바깥 탭에도 포커스를 지킨다.
            field.keepsFocusOnOutsideTap = true
            field.tintColor = .clear
            field.textColor = .clear
        }
        field.onHardwareKey = { [weak coordinator] name in
            coordinator?.session.noteHardwareKeySeen()
            coordinator?.session.sendKey(name)
        }
        field.onHardwareActivity = { [weak coordinator] in coordinator?.session.noteHardwareKeySeen() }

        return field
    }

    func updateUIView(_ uiView: DuckTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.focused = $focused
        coordinator.text = $text
        if !backgroundKeyCatcher {
            uiView.placeholder = session.suppressVirtualKeyboard ? "PC로 보낼 글자 (블루투스 키보드)" : placeholder
        }

        // v0.3.4 — PC 입력칸의 기존 글을 채운다. (숨은 키 수신 칸은 PC 입력칸 글이 아니라 직접 친 글만 PC로 보낸다)
        if !backgroundKeyCatcher, coordinator.lastPrefillTick != session.typingPromptTick {
            coordinator.lastPrefillTick = session.typingPromptTick
            coordinator.applyPrefill(session.typingPrefill)
        }

        // v0.3.4 — 가상키보드 끄기: inputView 를 빈 화면으로 바꿔 화면 키보드를 막는다(하드웨어 키 입력은 그대로).
        let wantOff = session.suppressVirtualKeyboard || forceVirtualKeyboardOff || backgroundKeyCatcher
        if coordinator.virtualKeyboardOff != wantOff {
            coordinator.virtualKeyboardOff = wantOff
            uiView.inputView = wantOff ? UIView(frame: .zero) : nil
            if uiView.isFirstResponder {
                uiView.reloadInputViews()
            }
        }

        // v0.3.12 빌드 21 — 앱 복귀 신호가 바뀌면 첫 응답자를 다시 잡아 본다.
        if coordinator.lastRegrabTick != regrabTick {
            coordinator.lastRegrabTick = regrabTick
        }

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
        /// v0.3.12 — 입력칸 글을 SwiftUI 쪽(복사 버튼)과 맞춘다.
        var text: Binding<String>
        /// v0.3.12 빌드 21 — 숨은 하드웨어 키 수신 칸인지(입력바 입력칸이면 false).
        let background: Bool
        weak var field: DuckTextField?
        private var lastCommitted = ""
        /// v0.3.4 — 마지막으로 입력바에 비춘 PC 입력칸 글 번호.
        var lastPrefillTick = -1
        /// v0.3.4 — PC 글을 채운 뒤 첫 수정 전에 `End` 를 보내야 한다(PC 커서를 끝으로).
        var needsEndBeforeEdit = false
        /// v0.3.4 — 지금 inputView 를 빈 화면으로 꺼 두었는지.
        var virtualKeyboardOff = false
        /// v0.3.12 빌드 21 — 마지막으로 본 앱 복귀 신호.
        var lastRegrabTick = -1

        init(session: DuckCastSession, focused: Binding<Bool>, text: Binding<String>, background: Bool) {
            self.session = session
            self.focused = focused
            self.text = text
            self.background = background
        }

        /// 키보드 열기 — 아직 창에 안 붙었으면 잠깐 뒤에 다시 시도한다.
        /// v0.3.12 빌드 21 — 숨은 키 수신 칸은 다른 글자 입력칸(사이드바 입력칸 등)의 포커스를 뺏지 않는다.
        func focusIfNeeded(_ field: DuckTextField, attempt: Int = 0) {
            guard focused.wrappedValue, !field.isFirstResponder else { return }
            guard let window = field.window else {
                guard attempt < 12 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self, weak field] in
                    guard let self = self, let field = field else { return }
                    self.focusIfNeeded(field, attempt: attempt + 1)
                }
                return
            }
            if background, let responder = UIView.currentFirstResponder(in: window), responder !== field,
               responder is UITextInput, !(responder is DuckTextField) {
                return
            }
            _ = field.becomeFirstResponder()
        }

        /// v0.3.4 — PC 가 보낸 입력칸 글(`field.text`)로 필드를 채운다.
        func applyPrefill(_ text: String?) {
            guard let field = field else { return }
            let value = text ?? ""
            field.text = value
            // updateUIView 안에서 부르므로 상태 변경은 다음 틴으로 미룬다.
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                if self.text.wrappedValue != value { self.text.wrappedValue = value }
            }
            lastCommitted = value
            needsEndBeforeEdit = !value.isEmpty
            let end = field.endOfDocument
            field.selectedTextRange = field.textRange(from: end, to: end)
        }

        @objc func editingChanged(_ textField: UITextField) {
            if !background, text.wrappedValue != (textField.text ?? "") { text.wrappedValue = textField.text ?? "" }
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

            // PC 입력칸 글을 불러온 뒤 처음 고칠 때 — PC 커서를 먼저 끝으로 옮긴다.
            if needsEndBeforeEdit {
                needsEndBeforeEdit = false
                session.sendKey("End")
            }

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
            if background {
                // v0.3.12 빌드 21 — 숨은 수신 칸은 다음에 다시 잡았을 때 빈 칸에서 새로 시작한다.
                textField.text = ""
                lastCommitted = ""
                needsEndBeforeEdit = false
                return
            }
            setFocused(false)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            flush(textField)
            session.sendKey("Enter")
            textField.text = ""
            if text.wrappedValue != "" { text.wrappedValue = "" }
            lastCommitted = ""
            needsEndBeforeEdit = false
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

/// v0.3.3 — 글자 입력 바. v0.3.4 — 화면 아래 가운데에 뜨고(PlayerScreen), PC 입력칸을 누르면 그 글이 먼저 채워진다.
struct KeyboardInputBar: View {
    @ObservedObject var session: DuckCastSession
    @Binding var fieldFocused: Bool
    /// v0.3.12 빌드 21 — 자동으로 연 입력바: 하드웨어 키보드 감지와 상관없이 가상키보드 없이 하드웨어 키만 받는다.
    var forceVirtualKeyboardOff: Bool = false
    /// v0.3.12 빌드 21 — 앱 복귀 때 첫 응답자를 다시 잡는 신호.
    var regrabTick: Int = 0
    var onClose: () -> Void
    /// v0.3.12 — 입력칸의 지금 글(복사 아이콘 버튼용).
    @State private var currentText: String = ""
    @State private var copied = false
    @State private var copyResetWork: DispatchWorkItem?

    var body: some View {
        HStack(spacing: 8) {
            SystemKeyboardField(session: session, focused: $fieldFocused, text: $currentText,
                                placeholder: "PC로 보낼 글자 입력 (한글·Enter 가능)",
                                forceVirtualKeyboardOff: forceVirtualKeyboardOff,
                                regrabTick: regrabTick)
                .frame(height: 38)
            // v0.3.12 — 입력칸 글을 아이패드 클립보드로 복사(글자 없이 아이콘만, 복사하면 잠깐 체크).
            Button {
                copyCurrentText()
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .disabled(currentText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel(copied ? "복사됨" : "입력칸 글 복사")
            Button {
                onClose()
            } label: {
                Image(systemName: "keyboard.chevron.compact.down")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 38, height: 38)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("입력바 닫기")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemBackground))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        )
        .onAppear {
            if currentText.isEmpty { currentText = session.typingPrefill ?? "" }
        }
        .onDisappear {
            copyResetWork?.cancel()
            copyResetWork = nil
        }
    }

    private func copyCurrentText() {
        let value = currentText
        guard !value.isEmpty else { return }
        UIPasteboard.general.string = value
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        copied = true
        copyResetWork?.cancel()
        let work = DispatchWorkItem { [self] in copied = false }
        copyResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }
}

/// 아이패드 외장 키보드(매직키보드 · 블루투스 키보드)의 특수 키·조합키를 PC로 보내기 위한 텍스트 필드.
/// v0.3.4 (#767) — 조합키(Ctrl+C/V/X/A/S/F/Z/Y·Ctrl+Shift+Z·Ctrl+Backspace·Alt+Tab·Shift/Ctrl+방향키·Home/End)를
/// `UIKey.modifierFlags` 로 읽어 PC 규격(`{"t":"k","k":"Ctrl+C"}`)으로 보낸다. Cmd 는 Ctrl 로 바꾼다.
final class DuckTextField: UITextField {
    var onHardwareKey: ((String) -> Void)?
    /// v0.3.12 빌드 21 — PC 화면의 숨은 하드웨어 키 수신 칸. 바깥을 탭해도 포커스를 잃지 않는다.
    var keepsFocusOnOutsideTap = false
    /// v0.3.12 빌드 21 — 하드웨어 키가 실제로 들어왔다는 신호(`GCKeyboard` 감지가 빠졌을 때 대비).
    var onHardwareActivity: (() -> Void)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        var sawKey = false
        for press in presses {
            guard let key = press.key else { continue }
            sawKey = true
            if let name = DuckTextField.serverKeyName(for: key) {
                onHardwareKey?(name)
                handled = true
            }
        }
        if sawKey { onHardwareActivity?() }
        if !handled {
            super.pressesBegan(presses, with: event)
        }
    }

    /// 일반 키(꾸밈 없는) — PC `KEYS` 에 있는 이름만.
    private static func plainKeyName(for usage: UIKeyboardHIDUsage) -> String? {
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
        case .keyboardF2: return "F2"
        case .keyboardF5: return "F5"
        case .keyboardF11: return "F11"
        default: return nil
        }
    }

    private static func letter(for usage: UIKeyboardHIDUsage) -> String? {
        switch usage {
        case .keyboardA: return "A"
        case .keyboardC: return "C"
        case .keyboardF: return "F"
        case .keyboardS: return "S"
        case .keyboardV: return "V"
        case .keyboardX: return "X"
        case .keyboardY: return "Y"
        case .keyboardZ: return "Z"
        // v0.3.12 · PC v0.10.10 (클로드 #867 규격 가) — 탭·주소창·새로고침.
        case .keyboardW: return "W"
        case .keyboardT: return "T"
        case .keyboardL: return "L"
        case .keyboardR: return "R"
        default: return nil
        }
    }

    /// v0.3.4 — 꾸밈 키(조합키)까지 보고 PC 가 받는 키 이름을 만든다. 없으면 nil(그대로 글자 입력).
    static func serverKeyName(for key: UIKey) -> String? {
        let flags = key.modifierFlags
        let control = flags.contains(.control) || flags.contains(.command)   // Cmd → Ctrl
        let shift = flags.contains(.shift)
        let alt = flags.contains(.alternate)
        let usage = key.keyCode
        let plain = plainKeyName(for: usage)

        if alt && usage == .keyboardTab { return "Alt+Tab" }
        // v0.3.12 · PC v0.10.10 (규격 가) — Ctrl+Tab / Ctrl+Shift+Tab 탭 이동.
        if control && usage == .keyboardTab { return shift ? "Ctrl+Shift+Tab" : "Ctrl+Tab" }

        let arrows: Set<String> = ["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Home", "End"]
        if control {
            if usage == .keyboardDeleteOrBackspace { return "Ctrl+Backspace" }
            if let plain = plain, arrows.contains(plain) {
                return shift ? "Ctrl+Shift+\(plain)" : "Ctrl+\(plain)"
            }
            if let letter = letter(for: usage) {
                if letter == "Z" && shift { return "Ctrl+Shift+Z" }
                if letter == "T" && shift { return "Ctrl+Shift+T" }
                if shift { return nil }
                if ["C", "X", "V", "A", "S", "F", "Z", "Y", "W", "T", "L", "R"].contains(letter) {
                    return "Ctrl+\(letter)"
                }
            }
            return nil
        }
        if shift, let plain = plain, arrows.contains(plain) {
            return "Shift+\(plain)"
        }
        return plain
    }
}

// MARK: - v0.3.12 빌드 21 — 창 안의 지금 첫 응답자 찾기

extension UIView {
    /// 이 창에서 지금 첫 응답자인 뷰(글자 입력칸·버튼 등). 없으면 nil.
    static func currentFirstResponder(in window: UIWindow?) -> UIView? {
        guard let window = window else { return nil }
        func search(_ view: UIView) -> UIView? {
            if view.isFirstResponder { return view }
            for child in view.subviews {
                if let found = search(child) { return found }
            }
            return nil
        }
        return search(window)
    }
}

import SwiftUI
import UIKit
import Combine
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - 8. 외부 연결 (임시 외부 주소 · PC v0.10.4 · v0.3.6 · v0.3.14 명칭 통일)

/// v0.3.6 · PC v0.10.4 (#807-7, #809) — 앱 안에서 임시 외부 주소(외부 연결)를 켜고 끈다.
/// - `/state.door = {phase, left, most, can}` (집·밖 모두) · `/state.outside = {left, most}` (밖에서 들어온 앱에만)
/// - `POST /outside` `d=state|open(min=15|30|60|240)|close|code`
/// - 집 안 와이파이의 앱만 열기·새 코드가 된다. 밖에서 들어온 앱은 남은 시간 보기와 닫기만.
struct OutsideCard: View {
    @EnvironmentObject var session: DuckCastSession
    /// v0.3.13 — 펼침 상태를 도구창(ControlPanelView)이 가진다(카드 바로가기로 펼칠 수 있게).
    @Binding var expanded: Bool
    @State private var now = Date()
    @State private var showOutsideCloseConfirm = false
    /// v0.3.9 — 주소+코드 QR 그림. 상태가 바뀔 때만 다시 만든다(1초 카운트다운마다 새로 그리지 않게).
    @State private var qrImage: UIImage?
    /// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 한 줄 대화 입력칸.
    @State private var chatDraft = ""
    /// v0.3.14 빌드 31 — 한 줄 대화 입력칸 포커스(Enter 로 보낸 뒤에도 유지).
    @FocusState private var chatFocused: Bool
    /// v0.3.15 빌드 32 · PC v0.10.15 — 내 기기(`me == true`) 줄의 [끊기] 확인 알림.
    @State private var showSelfKickConfirm = false
    @State private var selfKickTarget: PCConnectedDevice? = nil
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    /// v0.3.10 · 클로드 #846-3 — 카드를 펴 둔 동안만 10초마다 상태를 새로 받는다(다른 기기가 코드를 썼을 때 QR/코드 갱신).
    private let slowTicker = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    static let durations: [Int] = [15, 30, 60, 240]

    static func durationLabel(_ minutes: Int) -> String {
        switch minutes {
        case 240: return "4시간"
        case 60: return "1시간"
        default: return "\(minutes)분"
        }
    }

    private var isOutsideConnection: Bool { session.connection?.isOutside == true }
    private var phase: String { session.outsideControlPhase }
    private var remaining: Int { session.outsideControlRemaining(now: now) }

    private var summary: String {
        switch phase {
        case "open": return "켜짐 · \(ConnectionCard.clock(remaining))"
        case "opening": return "여는 중…"
        default: return ""
        }
    }

    /// QR 에 들어가는 꼴: `https://주소/#dc=1&c=코드8자` (첫 화면의 '밖 주소로 연결' 칸에 그대로 넣어도 된다).
    /// v0.3.9 · PC v0.10.7 (클로드 #842) — `/outside` 응답의 `link` 가 있으면 그 글자 그대로 쓴다(없으면 구버전 PC 폴백 조합).
    private var shareLink: String {
        let link = session.outsideControlLink
        if !link.isEmpty { return link }
        let addr = session.outsideControlAddress
        let code = session.outsideControlCode
        guard !addr.isEmpty, !code.isEmpty else { return addr }
        if addr.contains("#") { return addr }
        let base = addr.hasSuffix("/") ? String(addr.dropLast()) : addr
        return "\(base)/#dc=1&c=\(code)"
    }

    var body: some View {
        CompactCard(title: "외부 연결", systemImage: "globe", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            // v0.3.15 빌드 32 · PC v0.10.15 — 내 기기(me == true)를 내가 끊을 때는 한 번 묻는다(끊으면 바로 이 연결이 닫힌다).
            // (바깥 체인의 [밖 주소 닫기] 알림과 다른 뷰에 붙여 두 알림이 함께 동작하게 한다.)
            .alert("이 기기를 끊을까요?", isPresented: $showSelfKickConfirm) {
                Button("끊기", role: .destructive) {
                    if let target = selfKickTarget { session.changeDevice(target, action: "kick") }
                    selfKickTarget = nil
                }
                Button("취소", role: .cancel) { selfKickTarget = nil }
            } message: {
                Text("지금 보고 있는 이 기기의 연결을 PC에서 끊어요. 끊으면 PC에서 새 코드를 받아야 다시 들어올 수 있어요.")
            }
        }
        .onReceive(ticker) { date in now = date }
        .onReceive(slowTicker) { _ in
            // v0.3.10 · 클로드 #846-3 — 펴 둔 동안만 10초마다 새로고침(다른 기기가 코드를 쓰면 QR·코드가 바로 갱신된다).
            guard expanded, phase == "open", !isOutsideConnection, !session.outsideControlBusy else { return }
            session.refreshOutsideState()
        }
        .onAppear { refreshQR() }
        .onChange(of: expanded) { open in
            if open {
                refreshQR()
                session.refreshOutsideState(quiet: false)
            }
        }
        .onChange(of: phase) { newPhase in
            if expanded && newPhase == "open" { session.refreshOutsideState() }
            refreshQR()
        }
        .onChange(of: shareLink) { _ in refreshQR() }
        .alert("밖 주소 닫기", isPresented: $showOutsideCloseConfirm) {
            Button("닫기", role: .destructive) { session.closeOutside() }
            Button("취소", role: .cancel) {}
        } message: {
            Text("이 앱은 밖 주소로 연결돼 있어요. 닫으면 이 연결도 끊기고, PC에서 새 주소를 열어야 다시 들어올 수 있어요.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if phase == "opening" {
            HStack(alignment: .top, spacing: 8) {
                ProgressView().controlSize(.small)
                Text(session.outsideControlStep.isEmpty
                     ? "밖 주소를 여는 중… (터널 연결을 확인하고 있어요 · 2~3분 걸려요)"
                     : session.outsideControlStep)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = session.outsideControlNote, !note.isEmpty {
                errorRow(note)
            }
            if !isOutsideConnection {
                closeButton(title: "여기서 그만두기")
            }
        } else if phase == "open" {
            openContent
        } else {
            offContent
        }

        if !session.outsideControlHint.isEmpty && !noteShownInContent {
            Text(session.outsideControlHint)
                .font(.caption2)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
        if phase != "opening", let note = session.outsideControlNote, !note.isEmpty {
            // v0.3.7 — /state.door.why 와 같은 문구면 두 번 보여 주지 않는다.
            let whyText = session.outsideControlWhy.trimmingCharacters(in: .whitespacesAndNewlines)
            if !(!whyText.isEmpty && note.trimmingCharacters(in: .whitespacesAndNewlines) == whyText) {
                errorRow(note)
            }
        }
        // v0.3.15 빌드 32 · PC v0.10.15 — 허용 작업 상태(켜기는 PC 에서만, 앱은 상태와 [끄기]만).
        if session.pcState.hasDoorJobs && session.pcState.doorJobs.on {
            jobsSection(session.pcState.doorJobs)
        }
        // v0.3.14 빌드 31 · PC v0.10.15 — 지금 외부 연결로 들어와 있는 기기 목록(종류 · 연결 시각 · 조종 여부).
        if let info = deviceInfo {
            devicesSection(info)
        }
        // v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — 한 줄 대화(외부 연결이 열려 있는 동안만).
        if session.chatAvailable {
            chatSection
        }
    }

    // MARK: - v0.3.14 한 줄 대화 (외부 연결 화면과 실시간 · 1초 폴링 · 최근 50줄)

    private var chatSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                Text("한 줄 대화")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DuckTheme.text2)
                Spacer(minLength: 0)
                Text("최근 50줄")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
            }
            if session.chatItems.isEmpty {
                Text("외부 연결 웹 화면과 여기 사이에 한 줄 메모를 주고받아요.")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(session.chatItems) { item in
                                chatRow(item)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 150)
                    // v0.3.14 빌드 31 — 도구상자를 다시 열거나 카드를 펼칠 때(onAppear)도 항상 맨 아래(최신)에서 시작.
                    .onAppear { scrollChatToBottom(proxy, animated: false) }
                    .onChange(of: session.chatItems.last?.n) { _ in
                        scrollChatToBottom(proxy, animated: true)
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("한 줄 (300자까지)", text: $chatDraft)
                    .textFieldStyle(.plain)
                    .font(.footnote)
                    .foregroundStyle(DuckTheme.text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .focused($chatFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        sendChatDraft()
                        // v0.3.14 빌드 31 — Enter 로 보낸 뒤에도 입력칸 포커스를 그대로 유지해 연달아 이어 적을 수 있게.
                        refocusChatField()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DuckTheme.field)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(DuckTheme.hairline, lineWidth: 0.8)
                    )
                Button {
                    sendChatDraft()
                } label: {
                    Group {
                        if session.chatSending {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("보내기")
                                .font(.system(size: 12.5, weight: .bold))
                        }
                    }
                    .frame(minWidth: 44)
                }
                .buttonStyle(BlueActionButtonStyle(disabled: chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.chatSending))
                .disabled(chatDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.chatSending)
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.accentColor.opacity(0.35), lineWidth: 1)
        )
    }

    private func chatRow(_ item: PCChatItem) -> some View {
        let mine = item.from == "app"
        let who: String
        if item.from == "pc" { who = "PC" }
        else if item.from == "web" { who = "웹" }
        else if item.from == "app" { who = (item.name.isEmpty ? "앱" : item.name) }
        else { who = item.name.isEmpty ? item.from : item.name }
        return VStack(alignment: .leading, spacing: 1) {
            Text(who + (mine ? " · 나" : ""))
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(DuckTheme.text3)
            Text(item.text)
                .font(.caption)
                .foregroundStyle(DuckTheme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(mine ? Color.accentColor.opacity(0.22) : Color.white.opacity(0.06))
        )
        .id(item.id)
    }

    /// v0.3.14 빌드 31 — 한 줄 대화를 맨 아래(최신)로 내린다. 도구상자를 다시 열거나 카드를 펼칠 때(onAppear)와
    /// 새 글이 올 때마다 불린다. 레이아웃이 끝난 다음 틱에 내려야 `onAppear` 직후에도 맨 아래로 간다.
    private func scrollChatToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        guard let last = session.chatItems.last else { return }
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(last.id, anchor: .bottom)
                }
            } else {
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }

    /// v0.3.14 빌드 31 — Enter 제출로 SwiftUI 가 포커스를 놓은 다음 틱에 다시 잡는다(연속 대화).
    private func refocusChatField() {
        DispatchQueue.main.async {
            chatFocused = true
        }
        // 기기에 따라 시스템이 포커스를 조금 늦게 놓는 경우까지 한 번 더 잡아 준다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            if !chatFocused {
                chatFocused = true
            }
        }
    }

    // MARK: - v0.3.14 빌드 31 · PC v0.10.15 — 접속 기기 목록

    private struct DeviceListInfo {
        let devices: [PCConnectedDevice]
        let count: Int
    }

    /// 목록이 비어 있어도 PC 가 수(`count`)를 알려 주면 `들어온 N대` 로 보여 준다. 둘 다 모르면(옛 PC) nil.
    private var deviceInfo: DeviceListInfo? {
        let devices = session.pcState.connectedDevices
        let count = session.pcState.connectedDeviceCount
        if devices.isEmpty && count < 0 { return nil }
        return DeviceListInfo(devices: devices, count: max(count, devices.count))
    }

    private func devicesSection(_ info: DeviceListInfo) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "laptopcomputer.and.iphone")
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                Text("접속 기기")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(DuckTheme.text2)
                Spacer(minLength: 0)
                if !info.devices.isEmpty {
                    Text("\(info.count)대")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
                }
            }
            if info.devices.isEmpty {
                Text("들어온 \(info.count)대")
                    .font(.caption)
                    .foregroundStyle(DuckTheme.text)
            } else {
                ForEach(info.devices) { device in
                    deviceRow(device)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white.opacity(0.05)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(DuckTheme.hairline, lineWidth: 0.8)
        )
    }

    private func deviceRow(_ device: PCConnectedDevice) -> some View {
        let timeText = device.connectedText.isEmpty
            ? (device.connectedAt > 0 ? OutsideCard.clockTime(device.connectedAt) : "")
            : device.connectedText
        let busy = session.deviceActionBusyId == device.id
        // v0.3.15 빌드 32 — 밖에서 들어온 앱은 지금 조종 중인 기기만 내릴 수 있다(올리기·재개는 집 안 앱·PC 전용).
        let canAct = !isOutsideConnection || device.using
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(device.kindLabel.isEmpty ? "기기" : device.kindLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DuckTheme.text)
                    .fixedSize()
                if !device.displayName.isEmpty && device.displayName != device.kindLabel {
                    Text(device.displayName)
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !timeText.isEmpty {
                    Text("· \(timeText)")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                        .fixedSize()
                }
                if device.isMe {
                    Text("나")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(DuckTheme.green)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(DuckTheme.green.opacity(0.18)))
                        .fixedSize()
                }
                Spacer(minLength: 0)
                let badge = OutsideCard.deviceStatusBadge(device)
                Text(badge.text)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(badge.color)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(badge.color.opacity(0.18)))
                    .fixedSize()
            }
            if canAct {
                HStack(spacing: 5) {
                    if device.paused {
                        // 일시정지됨 — [재개]는 집 안 앱·PC 에서만(밖이면 home_only).
                        if !isOutsideConnection {
                            deviceActionButton("재개", disabled: busy) { session.changeDevice(device, action: "resume") }
                        }
                    } else {
                        if device.controlling {
                            deviceActionButton("보기만", disabled: busy) { session.changeDevice(device, action: "view") }
                        } else if !isOutsideConnection {
                            // 보기만 권한 — [조종 허용]은 집 안 앱·PC 에서만(밖이면 home_only).
                            deviceActionButton("조종 허용", disabled: busy) { session.changeDevice(device, action: "control") }
                        }
                        deviceActionButton("일시정지", disabled: busy) { session.changeDevice(device, action: "pause") }
                    }
                    Spacer(minLength: 0)
                    if busy {
                        ProgressView().controlSize(.small)
                    }
                    deviceActionButton("끊기", tint: .red, disabled: busy) {
                        requestKick(device)
                    }
                }
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.06)))
    }

    /// v0.3.15 빌드 32 · PC v0.10.15 — 기기 한 줄의 상태 배지.
    /// `hand` 는 권한, `using` 은 지금 실제로 조종 중인지다 — `조종 중` 은 `using == true` 일 때만 붙는다.
    static func deviceStatusBadge(_ device: PCConnectedDevice) -> (text: String, color: Color) {
        if device.paused { return ("일시정지", .orange) }
        if device.using { return ("조종 중", Color.accentColor) }
        if device.controlling { return ("조종 가능", DuckTheme.green) }
        return ("보기만", DuckTheme.text2)
    }

    /// v0.3.15 빌드 32 — 기기 줄의 작은 동작 단추(보기만·조종 허용·일시정지·재개·끊기).
    private func deviceActionButton(_ title: String, tint: Color = DuckTheme.text, disabled: Bool = false,
                                    action: @escaping () -> Void) -> some View {
        Button {
            action()
        } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .buttonStyle(.bordered)
        .tint(tint)
        .controlSize(.small)
        .disabled(disabled || session.deviceActionBusyId != nil)
    }

    /// `me == true` 인 줄(내 기기)의 [끊기]는 한 번 물어본 뒤 끊는다(끊으면 이 연결이 바로 닫힌다).
    private func requestKick(_ device: PCConnectedDevice) {
        if device.isMe {
            selfKickTarget = device
            showSelfKickConfirm = true
        } else {
            session.changeDevice(device, action: "kick")
        }
    }

    /// v0.3.15 빌드 32 · PC v0.10.15 — 허용 작업 상태 한 줄(켜짐일 때만) + [끄기] (`POST /outside d=jobs_off`).
    private func jobsSection(_ jobs: PCDoorJobs) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.caption2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("허용 작업: \(jobs.folder.isEmpty ? "폴더" : jobs.folder)\(jobs.busy ? " (작업 중)" : "")")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DuckTheme.text)
                    .fixedSize(horizontal: false, vertical: true)
                Text("켜기는 PC에서만 할 수 있어요")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button {
                session.offAllowedJobs()
            } label: {
                if session.jobsBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Text("끄기")
                        .font(.system(size: 11.5, weight: .semibold))
                }
            }
            .buttonStyle(.bordered)
            .tint(.orange)
            .controlSize(.small)
            .disabled(session.jobsBusy || session.pcPaused)
            .accessibilityLabel("허용 작업 끄기")
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.07)))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.orange.opacity(0.30), lineWidth: 0.8)
        )
    }

    private static let deviceClockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// 연결 시각(epoch 초) → `01:42` (기기 시간대).
    static func clockTime(_ epoch: Double) -> String {
        deviceClockFormatter.string(from: Date(timeIntervalSince1970: epoch))
    }

    private func sendChatDraft() {
        let text = chatDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !session.chatSending else { return }
        // v0.3.14 빌드 28 · 클로드 #898 — 보내기가 실패하면 적은 글을 입력칸에 그대로 남겨 다시 보낼 수 있게 한다.
        // 성공했을 때만 입력칸을 비우고(그사이 더 적은 글이 있으면 덮어쓰지 않는다), 같은 글 번호(`id`)로 다시 보낸다.
        Task {
            let ok = await session.sendChat(text)
            await MainActor.run {
                if ok, chatDraft.trimmingCharacters(in: .whitespacesAndNewlines) == text {
                    chatDraft = ""
                }
            }
        }
    }

    /// v0.3.10 — 본문의 주소/코드 자리에 `note` 안내를 대신 보여 주고 있어 아래 줄에 또 쓰지 않는다.
    private var noteShownInContent: Bool {
        guard !isOutsideConnection, phase == "open", !session.outsideControlHint.isEmpty else { return false }
        if session.outsideControlAddress.isEmpty { return true }
        return session.outsideControlCode.isEmpty && !session.outsideControlUsed
    }

    /// v0.3.10 · 클로드 #846-2 — 도는 스피너 대신 PC 가 준 `note` 문구만 보여 준다(집 와이파이가 아닌데 집 주소로 붙은 앱).
    private func noteOnlyRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: 꺼짐

    @ViewBuilder
    private var offContent: some View {
        if isOutsideConnection {
            Text("외부 연결이 꺼져 있어요.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text("PC 덕캐스트를 잠깐 밖(LTE·다른 와이파이)에서도 열 수 있게 임시 주소를 만들어요. 집 안 와이파이의 앱에서만 열고 새 코드를 받을 수 있고, 들어올 때는 8자리 코드와 PC 화면 PIN 이 있어야 해요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                ForEach(OutsideCard.durations, id: \.self) { minutes in
                    Button {
                        session.openOutside(minutes: minutes)
                    } label: {
                        Text(OutsideCard.durationLabel(minutes))
                            .font(.footnote.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 34)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!session.outsideControlCan || session.outsideControlBusy)
                    .opacity(session.outsideControlCan ? 1 : 0.45)
                    .accessibilityLabel("외부 연결 \(OutsideCard.durationLabel(minutes)) 동안 켜기")
                }
            }
            if !session.outsideControlCan {
                // v0.3.7 · PC v0.10.5 (규격 가) — /state.door.why 로 can 이 false 인 까닭을 버튼 바로 아래에 즉시 보여 준다.
                let whyText = session.outsideControlWhy.trimmingCharacters(in: .whitespacesAndNewlines)
                // v0.3.6 · #812 — PC 가 d=state 의 error 로 까닭을 주면 그 문구만 보여 주고, 기본 안내는 error 가 없을 때만 띄운다.
                let errorText = (session.outsideControlNote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !whyText.isEmpty {
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "hourglass")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        Text(whyText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                } else if errorText.isEmpty {
                    Text("지금은 PC에서 열 수 없어요. PC 덕캐스트 화면이 잠겨 있거나 송출이 꺼져 있을 수 있어요.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if session.outsideControlBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("여는 중…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: 켜짐

    @ViewBuilder
    private var openContent: some View {
        HStack(spacing: 6) {
            Image(systemName: "timer")
                .foregroundStyle(.orange)
            Text("남은 시간 \(ConnectionCard.clock(remaining))")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
            if session.outsideControlMost > 0 {
                Text("(최대 \(max(1, session.outsideControlMost / 60))분)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                session.refreshOutsideState(quiet: false)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("외부 연결 상태 새로고침")
        }

        if !isOutsideConnection {
            if session.outsideControlAddress.isEmpty {
                // 주소를 아직 못 받았을 때만 잠깐 도는 표시를 보여 준다.
                // v0.3.10 · 클로드 #846-2 — PC 가 note 를 주면(집 와이파이가 아닌데 집 주소로 붙은 앱) 스피너 대신 그 문구만.
                if !session.outsideControlHint.isEmpty {
                    noteOnlyRow(session.outsideControlHint)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("주소를 받아오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                // v0.3.9 — 주소·코드가 오면 아이패드 카드 안에 바로 QR·주소·8자리 코드를 보여 준다.
                // v0.3.9 · PC v0.10.7 (클로드 #842) — 코드는 1회용이라 쓴 뒤엔 PC 가 `code: ""`, `used: true` 를 준다.
                //   그때는 주소만 그대로 두고 코드 자리에 "이미 썼어요" + [새 코드] 만 보여 준다(무한 "받아오는 중…" 금지).
                if let image = qrImage {
                    qrView(image)
                }
                addressRow
                if !session.outsideControlCode.isEmpty {
                    codeRow
                    Button {
                        UIPasteboard.general.string = shareLink
                        session.showNotice("밖 주소+코드를 복사했어요")
                    } label: {
                        Label("주소+코드 한 번에 복사", systemImage: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(shareLink.isEmpty)
                } else if session.outsideControlUsed {
                    usedCodeRow
                } else if !session.outsideControlHint.isEmpty {
                    // v0.3.10 · 클로드 #846-2 — PC 가 note 를 주면 도는 스피너 대신 그 문구만 보여 준다(무한 스피너 방지).
                    noteOnlyRow(session.outsideControlHint)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("코드를 받아오는 중…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 6) {
                if !session.outsideControlUsed { newCodeButton }
                closeButton(title: "외부 연결 끄기")
            }
        } else {
            Text("PC 화면과 글자는 클라우드플레어 서버를 거쳐요. 데이터는 1080p 30fps 한 시간에 1.7GB쯤(720p 0.75GB) 들어요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            closeButton(title: "외부 연결 끄기")
        }
    }

    /// v0.3.9 — 코드를 이미 쓴 상태(`used == true`): 코드 자리에 "이미 썼어요" 와 [새 코드] 버튼만.
    private var usedCodeRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("코드")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text("이미 썼어요")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.orange)
            }
            Spacer(minLength: 0)
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.orange)
            .controlSize(.small)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
    }

    @ViewBuilder
    private var newCodeButton: some View {
        if session.outsideControlUsed {
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.orange)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        } else {
            Button {
                session.requestNewOutsideCode()
            } label: {
                Label("새 코드", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.bordered)
            .disabled(session.outsideControlBusy || !session.outsideControlCan)
        }
    }

    private func closeButton(title: String) -> some View {
        Button(role: .destructive) {
            if isOutsideConnection {
                showOutsideCloseConfirm = true
            } else {
                session.closeOutside()
            }
        } label: {
            Label(title, systemImage: "xmark.circle")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .tint(.red)
        .disabled(session.outsideControlBusy)
    }

    /// v0.3.9 — 주소+코드(또는 PC 가 준 `link`)가 바뀔 때만 QR 그림을 새로 만든다.
    private func refreshQR() {
        let hasTarget = !session.outsideControlAddress.isEmpty
            && (!session.outsideControlLink.isEmpty || !session.outsideControlCode.isEmpty)
        guard hasTarget else {
            if qrImage != nil { qrImage = nil }
            return
        }
        qrImage = QRCodeView.makeImage(shareLink)
    }

    private func qrView(_ image: UIImage) -> some View {
        VStack(spacing: 4) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: 132, height: 132)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            Text("밖에서 아이패드로 찍으면 주소와 코드가 들어가요")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("외부 연결 QR 코드")
    }

    private var addressRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("주소")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(session.outsideControlAddress)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = session.outsideControlAddress
                session.showNotice("밖 주소를 복사했어요")
            } label: {
                Label("복사", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
    }

    private var codeRow: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("코드")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(session.outsideControlCode)
                    .font(.system(.footnote, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            Button {
                UIPasteboard.general.string = session.outsideControlCode
                session.showNotice("코드를 복사했어요")
            } label: {
                Label("복사", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
    }

    private func errorRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// v0.3.9 — `CoreImage.CIQRCodeGenerator` 로 만든 QR 그림(`외부 연결` 카드 안 표시용).
/// 주소+코드(`https://주소#dc=1&c=코드8자`)를 그대로 담는다.
struct QRCodeView {
    private static let context = CIContext(options: nil)

    static func makeImage(_ text: String) -> UIImage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        // 작은 모듈을 12배로 키워 만들고 화면에서는 `.interpolation(.none)` 으로 또렷하게 그린다.
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

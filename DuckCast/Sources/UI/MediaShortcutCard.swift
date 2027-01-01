import SwiftUI
import UIKit

// v0.3.13 (빌드 23) — 예전 `영상 · 재생목록 · 파일` 한 카드를 **`재생목록`** 과 **`파일`** 두 카드로 나눴다.
//  - `재생목록`: `[ 유튜브·영상 링크 ] [ 현재 주소 ] [ ▶ 바로 재생 ]` + `PC 영상` / `내 재생목록` + 지금 재생 중.
//  - `파일`: PC 파일 주고받기(8766) 상태 + [파일 주고받기 열기] → FilesSheet.

/// v0.3.13 — 재생목록 카드.
/// - 링크를 넣고 `[▶ 바로 재생]` → PC 가 링크를 HLS 조각으로 바꾸면 `/state.vod.hls` 를
///   `MediaPlayerController`(AVPlayer + AirPlay)가 연다.
/// - **`현재 주소`**(v0.3.13 · PC v0.10.12): `GET /current_url` 로 PC 브라우저의 지금 주소를 읽어 링크 칸에 채운다.
///   PC 가 아직 v0.10.11 이면 "PC 덕캐스트를 v0.10.12로 업데이트하면 쓸 수 있어요" 안내 토스트만 띄운다.
/// - PC v0.10.1(`/state.api.playlists == 1`)이면 화면 PIN 쿠키(8765)만으로 재생목록을 보고 고친다.
///   구버전 PC 는 8766 파일 서버의 8자리 파일 PIN 으로 한 번 로그인한다.
struct PlaylistCard: View {
    @EnvironmentObject var session: DuckCastSession
    /// v0.3.3 — ControlPanelView 가 만든 재생목록 모델을 클립보드 카드와 함께 쓴다.
    @ObservedObject var model: MediaPlaylistModel
    /// v0.3.13 — 펼침 상태를 도구창(ControlPanelView)이 가진다.
    @Binding var expanded: Bool

    @State private var pinText = ""
    @State private var pendingURL: String?
    @State private var opening = false
    @State private var showAllItems = false
    @State private var showScanner = false
    /// v0.3.3 — 지금 재생 중인 영상 URL 자동 채움(✕로 지우면 이 재생에서는 다시 채우지 않는다).
    @State private var lastAutoFilledURL = ""
    @State private var autoFillDismissed = false
    /// v0.3.14 — `＋ 추가` 피커 시트에 넘길 대상(`최근 재생`·`현재 재생 중` 항목 하나).
    @State private var addTarget: PlaylistAddTarget?
    /// v0.3.6 (#807-4) — 링크 입력칸 포커스(탭하면 자동으로 채워진/보여 주던 URL 을 지운다).
    @FocusState private var linkFocused: Bool

    private var nowPlaying: PlaylistNow? { session.pcState.playlistNow }
    private var trimmedLink: String { session.linkDraft.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pinDigits: Int { pinText.filter { $0.isNumber }.count }

    /// v0.3.4 — 컴팩트 탭 요약(지금 트는 영상 / 재생 중).
    private var cardSummary: String {
        if opening { return "여는 중…" }
        if session.pcState.mode == "media" {
            let title = session.pcState.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return title.isEmpty ? "재생 중" : String(title.prefix(14))
        }
        if !session.currentPlayURL.isEmpty { return "링크 있음" }
        if !model.playlists.isEmpty { return "\(model.playlists.count)개 목록" }
        return ""
    }

    var body: some View {
        CompactCard(title: "재생목록", systemImage: "list.bullet",
                    summary: cardSummary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                linkRow
                if !session.pcState.streaming {
                    Text("PC 덕캐스트에서 [화면 보내기]가 꺼져 있어요. 재생목록 재생·링크 바로 재생은 화면 보내기를 켠 상태에서 돼요.")
                        .font(.caption2)
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                currentPlaySection
                recentSection
                playlistSection
            }
        }
        .onAppear {
            prepare()
            applyAutoFillIfNeeded(force: true)
        }
        .onChange(of: expanded) { open in
            if open {
                prepare()
                Task { await model.syncAndRefresh() }
            }
        }
        .onChange(of: session.connection?.id) { _ in prepare() }
        .onChange(of: session.pcState.filesPort) { _ in prepare() }
        .onChange(of: session.pcState.apiPlaylists) { _ in prepare() }
        .onChange(of: session.currentPlayURL) { url in
            // v0.3.3 — 영상이 바뀌면 새 URL 을 링크 칸에 자동으로 채운다.
            if url.isEmpty {
                lastAutoFilledURL = ""
                autoFillDismissed = false
            } else {
                applyAutoFillIfNeeded()
            }
        }
        .onReceive(session.$refreshTick.dropFirst()) { _ in
            Task { await model.syncAndRefresh() }
        }
        .onReceive(session.$mediaActive) { active in
            if active { opening = false }
        }
        .onChange(of: session.pcState.vodHLS) { value in
            if !value.isEmpty { opening = false }
        }
        .onChange(of: linkFocused) { focused in
            guard focused else { return }
            // v0.3.6 (#807-4) — 직접 치려고 입력칸을 탭(포커스)하면 채워진 URL·placeholder 를 깨끗이 지워 바로 타이핑하게.
            autoFillDismissed = true
            // v0.3.13 빌드 26 · 클로드 #890 — 가려서 채운 비밀 주소도 탭하면 지운다(고치면 기억한 원본은 버려진다).
            if session.secretCurrentURL != nil, !session.secretCurrentDisplay.isEmpty,
               session.linkDraft == session.secretCurrentDisplay {
                clearLinkField()
                return
            }
            let text = session.linkDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty && (text == clipboardFirstURL || text == session.currentPlayURL || text == lastAutoFilledURL) {
                clearLinkField()
            }
        }
        .fullScreenCover(isPresented: $showScanner) {
            // v0.3.7 — QR 인식 직후 비동기로 연결(인증서 고정 + 파일 PIN 로그인)이 끝난 뒤,
            // 성공했을 때만 스캐너를 닫는다. 실패 문구·다시 찍기는 QRScannerScreen 이 맡는다.
            QRScannerScreen(onCode: { code in
                if FileConnection.parseQR(code) == nil {
                    return "PC 덕캐스트 [파일 주고받기] 탭에 있는 QR 코드를 찍어 주세요."
                }
                let error = await model.connectQR(code)
                if error == nil {
                    await MainActor.run {
                        pinText = ""
                        startOpeningIfNeeded()
                    }
                }
                return error
            }, onClose: {
                showScanner = false
            })
        }
        // v0.3.14 — `＋ 추가` 피커 시트: `내 재생목록` / 사용자가 만든 플레이리스트 중 어디에 넣을지 고른다.
        .sheet(item: $addTarget) { target in
            AddToPlaylistSheet(model: model, target: target)
        }
    }

    private func prepare() {
        guard session.connection != nil else { return }
        model.prepareForScreenOrFiles(session: session)
    }

    /// 지금 재생 중인 영상 URL 이 바뀌었으면 링크 칸에 자동으로 채운다(✕로 지운 뒤에는 안 채운다).
    private func applyAutoFillIfNeeded(force: Bool = false) {
        let url = session.currentPlayURL
        guard !url.isEmpty else { return }
        // v0.3.13 빌드 26 · 클로드 #890 — 가려 둔 비밀 주소(`host/…`)는 원문을 칸에 다시 채우지 않는다.
        if session.secretCurrentURL == url, !session.secretCurrentDisplay.isEmpty,
           session.linkDraft == session.secretCurrentDisplay { return }
        if !force && url == lastAutoFilledURL { return }
        lastAutoFilledURL = url
        guard !autoFillDismissed else { return }
        if session.linkDraft != url {
            session.linkDraft = url
        }
    }

    private func clearLinkField() {
        session.linkDraft = ""
        autoFillDismissed = true
    }

    // MARK: - 링크 입력 줄 (v0.3.13: [ 유튜브·영상 링크 ] [ 현재 주소 ] [ ▶ 바로 재생 ])

    /// 클립보드 1번 항목의 URL — 입력칸이 비어 있을 때 회색 placeholder 로 보여 준다.
    private var clipboardFirstURL: String {
        guard let first = session.clipItems.first, !first.url.isEmpty else { return "" }
        return first.url
    }

    /// 입력칸이 비어 있을 때 [바로 재생] 이 쓸 주소 — 클립보드 1번, 없으면 지금 재생 중인 링크.
    private var suggestedURL: String {
        if !clipboardFirstURL.isEmpty { return clipboardFirstURL }
        return session.currentPlayURL
    }

    /// 포커스 중에는 URL 대신 일반 안내만 띄운다(탭하면 보여 주던 URL 이 깨끗이 사라진다).
    private var promptText: String {
        if linkFocused { return "유튜브·영상 링크 (https://…)" }
        if !suggestedURL.isEmpty { return suggestedURL }
        return "유튜브·영상 링크"
    }

    private var linkRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    TextField("", text: $session.linkDraft, prompt: Text(promptText))
                        .textFieldStyle(.plain)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .font(.footnote)
                        .foregroundStyle(DuckTheme.text)
                        .focused($linkFocused)
                    if !session.linkDraft.isEmpty {
                        // v0.3.3 — 지우기(✕) 버튼.
                        Button {
                            clearLinkField()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(DuckTheme.text3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("링크 지우기")
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DuckTheme.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(DuckTheme.hairline, lineWidth: 0.8)
                )

                // v0.3.13 · PC v0.10.12 — 원탭 `현재 주소` (주소창 → 복사 2단계 생략).
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.fetchCurrentURL()
                } label: {
                    Group {
                        if session.currentURLBusy {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("현재 주소")
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .frame(minWidth: 48)
                }
                .buttonStyle(DarkChipButtonStyle())
                .disabled(session.currentURLBusy)
                .accessibilityLabel("PC 브라우저의 현재 주소를 링크 칸에 채우기")

                Button {
                    playTapped()
                } label: {
                    Group {
                        if model.busy || opening {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("바로 재생")
                                .font(.system(size: 12.5, weight: .bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                    }
                    .frame(minWidth: 52)
                }
                .buttonStyle(BlueActionButtonStyle(disabled: (trimmedLink.isEmpty && suggestedURL.isEmpty) || model.busy || opening))
                .disabled((trimmedLink.isEmpty && suggestedURL.isEmpty) || model.busy || opening)
                .accessibilityLabel("링크 바로 재생")
            }
            if opening {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("PC 가 링크를 여는 중… 잠시 뒤 AVPlayer 로 열려요")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                }
            } else {
                Text(trimmedLink.isEmpty && !suggestedURL.isEmpty
                     ? "빈 칸이면 회색 주소(클립보드 1번)로 바로 재생해요."
                     : "링크를 넣고 [바로 재생]하면 PC 가 열어요.")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
                    .lineLimit(1)
            }
        }
    }

    private func playTapped() {
        // v0.3.6 (#807-4) — 칸이 비어 있으면 흐릿하게 떠있는 클립보드 1번 URL(또는 지금 링크)로 바로 재생.
        // v0.3.13 빌드 26 · 클로드 #890 — `현재 주소` 가 secret == true 라 가려(`host/…`) 채운 칸은
        // 메모리에 둔 원본 주소로 재생한다(칸에는 가린 글이 그대로 남고, 칸을 고치면 원본은 버려진다).
        let masked = session.secretCurrentDisplay
        let secretOriginal = session.secretCurrentURL
        let usingSecret = !masked.isEmpty && trimmedLink == masked
            && !(secretOriginal ?? "").isEmpty
        let url: String
        if trimmedLink.isEmpty {
            url = suggestedURL
        } else if usingSecret, let original = secretOriginal {
            url = original
        } else {
            url = trimmedLink
        }
        guard !url.isEmpty else { return }
        if !url.lowercased().hasPrefix("http://") && !url.lowercased().hasPrefix("https://") {
            session.showNotice("비밀 주소라 가려 둔 링크예요. 재생하려면 원문 주소를 직접 넣어 주세요.")
            return
        }
        if trimmedLink.isEmpty {
            session.linkDraft = url
        }
        prepare()
        if model.loggedIn {
            let basePlayId = session.pcState.playId
            Task { await beginPlay(url, fromPlayId: basePlayId) }
        } else {
            pendingURL = url
            model.errorMessage = "한 번만 8자리 파일 PIN(또는 파일 QR)으로 연결하면 PC 에서 바로 틀어요."
        }
    }

    private func beginPlay(_ url: String, fromPlayId: Int) async {
        let ok = await model.playLink(url: url)
        await MainActor.run {
            if ok {
                session.notePlayedURL(url, fromPlayId: fromPlayId)
                opening = true
                session.pollState()
                session.pollStateBurst()
                // v0.3.14 빌드 27 · PC v0.10.13 — 실제로 열린 링크가 PC `recent` 에 적히므로 잠시 뒤 목록을 새로 받는다.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    Task { await model.refresh(silent: true) }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 20) {
                    if opening { opening = false }
                }
            }
        }
    }

    private func startOpeningIfNeeded() {
        guard let pending = pendingURL, model.loggedIn else { return }
        pendingURL = nil
        let basePlayId = session.pcState.playId
        Task { await beginPlay(pending, fromPlayId: basePlayId) }
    }

    // MARK: - 8자리 파일 PIN / QR (구버전 PC · 화면 PIN 길이 없을 때)

    @ViewBuilder
    private var pinRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PC 덕캐스트 [파일 주고받기] 탭의 8자리 파일 PIN 이나 그 QR 이 필요해요. 한 번 연결하면 이 기기에 기억해요.")
                .font(.caption2)
                .foregroundStyle(DuckTheme.text2)
            HStack(spacing: 6) {
                TextField("8자리 파일 PIN", text: $pinText)
                    .keyboardType(.numberPad)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.footnote, design: .monospaced))
                Button("연결") { connectTapped() }
                    .buttonStyle(.bordered)
                    .disabled(pinDigits != 8 || model.busy)
                Button {
                    showScanner = true
                } label: {
                    Image(systemName: "qrcode.viewfinder")
                }
                .buttonStyle(.bordered)
            }
            if session.pcState.filesPort == 0 {
                Text("지금 PC 상태에 파일 서버(8766)가 안 보여요. PC 덕캐스트에서 [파일 주고받기]를 켜 주세요.")
                    .font(.caption2)
                    .foregroundStyle(Color.orange)
            }
        }
    }

    private func connectTapped() {
        let pin = pinText
        Task {
            await model.connect(pin: pin)
            await MainActor.run {
                if model.loggedIn {
                    pinText = ""
                    startOpeningIfNeeded()
                }
            }
        }
    }

    @ViewBuilder
    private var messageRow: some View {
        if let error = model.errorMessage, !error.isEmpty {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(DuckTheme.text)
                Spacer(minLength: 0)
                Button("닫기") { model.clearMessages() }
                    .font(.caption2)
            }
        } else if let status = model.statusMessage, !status.isEmpty {
            Text(status)
                .font(.caption)
                .foregroundStyle(DuckTheme.text2)
        }
    }

    // MARK: - ▶ 현재 재생 중 · 최근 재생 · ＋ 추가 피커 (v0.3.14 · PC v0.10.13 #894/#895)

    /// v0.3.14 빌드 27 · PC v0.10.13 — `/state.now`(지금 실제로 열린 영상). 없으면 옛 PC.
    private var nowInfo: PCNowPlaying? { session.pcState.nowPlaying }

    /// `/state.now.id` — 지금 재생 중인 링크의 `최근 재생` 번호(`＋ 추가`에 쓴다).
    private var currentRecentId: String {
        (session.pcState.nowPlaying?.id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 지금 재생 중인 항목의 제목 — `/state.now` → `/state.playlist` → `/state.title` → 주소 호스트 순.
    private var currentPlayTitle: String {
        if let now = nowInfo, !now.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return now.title
        }
        if let now = nowPlaying, !now.title.isEmpty { return now.title }
        let title = session.pcState.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let url = session.currentPlayURL
        if !url.isEmpty, let host = URL(string: url)?.host, !host.isEmpty { return host }
        return "재생 중"
    }

    private var currentPlaySubtitle: String {
        if let now = nowInfo {
            if !now.list.isEmpty {
                return now.count > 0 ? "\(now.list) · \(now.number)/\(now.count)" : now.list
            }
            if !now.id.isEmpty { return "링크 바로 재생" }
        }
        if let now = nowPlaying, !now.name.isEmpty {
            if now.name == MediaPlaylistModel.recentPlaylistName {
                return "링크 바로 재생 · 최근 재생"
            }
            return "\(now.name) · \(now.number)/\(now.count)"
        }
        let url = session.currentPlayURL
        if !url.isEmpty, let host = URL(string: url)?.host, !host.isEmpty { return host }
        return "링크 재생"
    }

    /// 지금 무언가 재생 중인지(`/state.now` 또는 목록 정보 또는 링크 재생 상태).
    private var isPlayingNow: Bool {
        nowInfo != nil || nowPlaying != nil || session.pcState.mode == "media"
    }

    /// 이전/다음 버튼을 보여 줄지 — 목록에서 튼 것이고 여러 편일 때만(링크 바로 재생·작업 목록 1편은 숨김).
    private var showsTransport: Bool {
        guard let now = nowPlaying else { return false }
        return now.count > 1 || now.name != MediaPlaylistModel.recentPlaylistName
    }

    /// 이 주소가 지금 재생 중인지(구 PC·앱 `UserDefaults` 폴백 최근 재생에서만 쓴다).
    private func isPlayingURL(_ url: String) -> Bool {
        guard isPlayingNow else { return false }
        guard nowInfo?.id.isEmpty ?? true else { return false }
        let current = session.currentPlayURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty else { return false }
        return current == url.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 강조 행 안의 `재생 중` 배지.
    private var playingBadge: some View {
        Text("재생 중")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor))
    }

    @ViewBuilder
    private var currentPlaySection: some View {
        if isPlayingNow {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "play.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Color.accentColor)
                    Text("현재 재생 중")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(DuckTheme.text2)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    if showsTransport {
                        Button {
                            step("prev")
                        } label: {
                            Image(systemName: "backward.end.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!(nowPlaying?.hasPrev ?? false) || model.busy)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(currentPlayTitle)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(DuckTheme.text)
                            .lineLimit(1)
                        Text(currentPlaySubtitle)
                            .font(.caption2)
                            .foregroundStyle(DuckTheme.text2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    addButton(url: session.currentPlayURL, recentId: currentRecentId,
                              title: currentPlayTitle, host: "",
                              enabled: !(currentRecentId.isEmpty && session.currentPlayURL.isEmpty))
                    if showsTransport {
                        Button {
                            step("next")
                        } label: {
                            Image(systemName: "forward.end.fill")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(!(nowPlaying?.hasNext ?? false) || model.busy)
                    }
                }
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.16))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.60), lineWidth: 1)
                )
            }
        }
    }

    /// 최근 재생 한 줄 — PC v0.10.13+ 의 `recent`(id 기반) 또는 옛 PC용 앱의 `UserDefaults` 폴백.
    private enum RecentEntry: Identifiable {
        case pc(PCRecentLink)
        case local(RecentPlayedItem)

        var id: String {
            switch self {
            case .pc(let row): return "pc:" + row.id
            case .local(let item): return "local:" + item.url
            }
        }
    }

    /// 최근 재생 목록 — PC 가 `recent` 필드를 주면 그 값(최신순 5개 · id 기반), 아니면 앱의 `UserDefaults` 최근 재생.
    private var recentEntries: [RecentEntry] {
        if !model.pcRecent.isEmpty {
            return model.pcRecent.prefix(5).map { .pc($0) }
        }
        return session.recentPlayed.map { .local($0) }
    }

    @ViewBuilder
    private var recentSection: some View {
        let entries = recentEntries
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
                    Text("최근 재생")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(DuckTheme.text2)
                    Spacer(minLength: 0)
                    Text("최대 5개 · 최신순")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text3)
                }
                ForEach(entries) { entry in
                    recentRow(entry)
                }
            }
        }
    }

    private func recentTitle(_ row: PCRecentLink) -> String {
        let trimmed = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if !row.host.isEmpty { return row.host }
        return row.isFile ? "PC 파일" : "링크"
    }

    /// PC `최근 재생` 줄이 지금 재생 중인지 — `/state.now.id` 와 일치.
    private func isPCRecentPlaying(_ row: PCRecentLink) -> Bool {
        let nowId = currentRecentId
        return !nowId.isEmpty && nowId == row.id
    }

    @ViewBuilder
    private func recentRow(_ entry: RecentEntry) -> some View {
        switch entry {
        case .pc(let row):
            let playing = isPCRecentPlaying(row)
            HStack(spacing: 6) {
                Button {
                    playPCRecent(row)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .accessibilityLabel(playing ? "재생 중 · 다시 재생" : "다시 재생")
                VStack(alignment: .leading, spacing: 1) {
                    Text(recentTitle(row))
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text)
                        .lineLimit(1)
                    if !row.host.isEmpty {
                        Text(row.host)
                            .font(.caption2)
                            .foregroundStyle(DuckTheme.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if playing { playingBadge }
                addButton(recentId: row.id, title: recentTitle(row), host: row.host, enabled: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(playing ? Color.accentColor.opacity(0.16) : DuckTheme.inner)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(playing ? DuckTheme.accentStroke : Color.clear, lineWidth: 1)
            )
        case .local(let item):
            let playing = isPlayingURL(item.url)
            HStack(spacing: 6) {
                Button {
                    replayRecent(item)
                } label: {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(model.busy)
                .accessibilityLabel(playing ? "재생 중 · 다시 재생" : "다시 재생")
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.displayTitle)
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text)
                        .lineLimit(1)
                    if !item.host.isEmpty {
                        Text(item.host)
                            .font(.caption2)
                            .foregroundStyle(DuckTheme.text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if playing { playingBadge }
                addButton(url: item.url, title: item.title.isEmpty ? item.displayTitle : item.title,
                          host: item.host, enabled: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(playing ? Color.accentColor.opacity(0.16) : DuckTheme.inner)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(playing ? DuckTheme.accentStroke : Color.clear, lineWidth: 1)
            )
        }
    }

    /// PC v0.10.13+ `최근 재생` 항목 다시 틀기 — `do=play_recent id=..`.
    private func playPCRecent(_ row: PCRecentLink) {
        prepare()
        guard model.screenMode else {
            session.showNotice("PC 덕캐스트를 v0.10.13으로 업데이트하면 최근 재생에서 다시 틀 수 있어요")
            return
        }
        Task {
            let ok = await model.playRecent(id: row.id)
            await MainActor.run {
                if ok {
                    session.pollState()
                    session.pollStateBurst()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        Task { await model.refresh(silent: true) }
                    }
                }
            }
        }
    }

    /// 옛 PC(앱 `UserDefaults` 최근 재생) — 주소로 링크 바로 재생.
    private func replayRecent(_ item: RecentPlayedItem) {
        prepare()
        session.linkDraft = item.url
        guard model.loggedIn else {
            session.showNotice("PC 재생목록에 한 번 연결하면 다시 재생할 수 있어요.")
            return
        }
        let basePlayId = session.pcState.playId
        Task { await beginPlay(item.url, fromPlayId: basePlayId) }
    }

    /// `＋`(추가) 아이콘 — 탭하면 재생목록 피커 시트가 뜬다.
    /// PC `최근 재생` 항목은 `recentId`(PC v0.10.13+ `do=add recent=..`), 옛 PC 폴백은 `url` 로 담는다.
    private func addButton(url: String = "", recentId: String = "", clipId: String? = nil,
                           title: String, host: String = "", enabled: Bool) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            addTarget = PlaylistAddTarget(url: url, title: title, host: host, recentId: recentId, clipId: clipId)
        } label: {
            Image(systemName: "plus.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(enabled ? Color(red: 0.50, green: 0.76, blue: 1.0) : DuckTheme.text3)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled || model.busy)
        .accessibilityLabel("재생목록에 추가")
    }

    private func step(_ direction: String) {
        if model.loggedIn {
            Task {
                if direction == "next" {
                    await model.next()
                } else {
                    await model.prev()
                }
                await MainActor.run {
                    session.pollState()
                    session.pollStateBurst()
                }
            }
        } else {
            session.stepPlaylist(direction)
        }
    }

    // MARK: - 재생목록 (아래 `PC 영상` / `내 재생목록`)

    /// 목록 이름 — PC 가 준 목록(`PC 영상` · `내 재생목록` …)을 먼저 보여 주고, 비어 있으면 기본 두 이름을 보여 준다.
    /// v0.3.14 — 링크 바로 재생용 숨은 작업 목록(`최근 재생`)은 칩에 보여 주지 않는다.
    private var playlistNames: [String] {
        var names: [String] = []
        for fixed in ["PC 영상", "내 재생목록"] where model.playlists.contains(fixed) {
            names.append(fixed)
        }
        for name in model.playlists
            where !names.contains(name) && name != MediaPlaylistModel.recentPlaylistName {
            names.append(name)
        }
        if names.isEmpty { names = ["PC 영상", "내 재생목록"] }
        return names
    }

    @ViewBuilder
    private var playlistSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.loggedIn && !model.screenMode && !session.pcState.hasScreenPlaylistAPI { pinRow }
            messageRow

            if model.loggedIn || model.screenMode || session.pcState.hasScreenPlaylistAPI {
                // v0.3.13 — `PC 영상` / `내 재생목록` 목록 고르기.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(playlistNames, id: \.self) { name in
                            let selected = model.playlistName == name
                                || (model.playlistName.isEmpty && name == "내 재생목록")
                            Button {
                                Task { await model.selectPlaylist(name) }
                            } label: {
                                Text(name)
                                    .font(.caption.weight(selected ? .bold : .regular))
                                    .foregroundStyle(selected ? Color.white : DuckTheme.text2)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule().fill(selected ? Color.accentColor : DuckTheme.inner)
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 1)
                }
                if model.items.isEmpty {
                    if model.busy && model.playlists.isEmpty {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("재생목록을 불러오는 중…")
                                .font(.caption2)
                                .foregroundStyle(DuckTheme.text2)
                        }
                    } else {
                        Text("이 재생목록은 비어 있어요. 위 `최근 재생`이나 `현재 재생 중` 옆 ＋를 누르면 여기 담겨요.")
                            .font(.caption2)
                            .foregroundStyle(DuckTheme.text2)
                    }
                } else {
                    itemList
                }
            } else {
                Text("재생목록 목록·항목 재생은 PC [파일 주고받기]의 8자리 파일 PIN 을 한 번 넣으면 여기 바로 보여요.")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text2)
            }
        }
    }

    private var itemList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(visibleItems) { item in
                itemRow(item)
            }
            if model.items.count > 5 {
                Button(showAllItems ? "접기" : "\(model.items.count)편 모두 보기") {
                    showAllItems.toggle()
                }
                .font(.caption.weight(.medium))
                .buttonStyle(.borderless)
                .foregroundStyle(Color.accentColor)
            }
        }
    }

    /// v0.3.14 — 재생 중인 항목은 행 배경·테두리 강조 + `재생 중` 배지(목록 번호 또는 제목 일치).
    private func isItemPlaying(_ item: PlaylistItem) -> Bool {
        if let playing = playingIndex, playing == item.index { return true }
        // v0.3.14 빌드 27 · PC v0.10.13 — `/state.now`: 목록에서 튼 것이면 list·index 가 맞는다.
        if let now = session.pcState.nowPlaying, !now.list.isEmpty,
           now.list == model.playlistName, now.index == item.index { return true }
        guard session.pcState.mode == "media" else { return false }
        let title = session.pcState.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        return item.title.trimmingCharacters(in: .whitespacesAndNewlines) == title
    }

    private func itemRow(_ item: PlaylistItem) -> some View {
        let playing = isItemPlaying(item)
        return HStack(spacing: 6) {
            Button {
                playItem(item)
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(model.busy)
            .accessibilityLabel(playing ? "재생 중 · 다시 재생" : "재생")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title.isEmpty ? (item.wait ? "제목 찾는 중…" : "(제목 없음)") : item.title)
                    .font(.caption)
                    .foregroundStyle(DuckTheme.text)
                    .lineLimit(1)
                if item.isFile {
                    Text("PC 파일 · \(item.path)")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if item.wait {
                    Text("PC 가 제목을 찾고 있어요 · 잠시 뒤 저절로 바뀌어요")
                        .font(.caption2)
                        .foregroundStyle(DuckTheme.text2)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if playing { playingBadge }
            // v0.3.2 — 순서 바꾸기·삭제도 8765 화면 PIN 길에서 바로 된다(PC v0.10.1).
            Button {
                moveItem(item, by: -1)
            } label: {
                Image(systemName: "arrow.up")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(item.index == 0 || model.busy)
            Button {
                moveItem(item, by: 1)
            } label: {
                Image(systemName: "arrow.down")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(item.index >= model.items.count - 1 || model.busy)
            Button(role: .destructive) {
                removeItem(item)
            } label: {
                Image(systemName: "trash")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.borderless)
            .disabled(model.busy)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(playing ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(playing ? DuckTheme.accentStroke : Color.clear, lineWidth: 1)
        )
    }

    private var visibleItems: [PlaylistItem] {
        if showAllItems || model.items.count <= 5 { return model.items }
        return Array(model.items.prefix(5))
    }

    private var playingIndex: Int? {
        guard let now = nowPlaying, now.name == model.playlistName else { return nil }
        return now.index
    }

    private func playItem(_ item: PlaylistItem) {
        Task {
            await model.play(item.index)
            await MainActor.run {
                session.pollState()
                session.pollStateBurst()
            }
        }
    }

    private func moveItem(_ item: PlaylistItem, by: Int) {
        Task {
            await model.move(item.index, by: by)
            await MainActor.run { session.pollState() }
        }
    }

    private func removeItem(_ item: PlaylistItem) {
        Task {
            await model.remove(item.index)
            await MainActor.run { session.pollState() }
        }
    }
}

// MARK: - 4. 파일 (PC 파일 주고받기 · 파일 PIN/QR · 파일 열기)

/// v0.3.13 — `영상 · 재생목록 · 파일` 카드에서 분리한 **`파일`** 카드.
/// 파일 주고받기(8766) 상태와 [파일 주고받기 열기]만 깔끔하게 둔다.
struct FilesCard: View {
    @EnvironmentObject var session: DuckCastSession
    @Binding var expanded: Bool
    /// ControlPanelView 가 `FilesSheet` 를 띄운다.
    @Binding var showFiles: Bool

    private var summary: String {
        if session.pcState.filesPort > 0 { return "포트 \(session.pcState.filesPort)" }
        return ""
    }

    var body: some View {
        CompactCard(title: "파일", systemImage: "folder", summary: summary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 8) {
                if session.pcState.filesPort > 0 {
                    Text("PC 파일 서버가 켜져 있어요 (포트 \(session.pcState.filesPort)).")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                } else if session.connection?.isOutside == true {
                    Text("밖 주소에서는 파일 주고받기는 안 돼요. 재생목록·링크는 그대로 돼요.")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                } else {
                    Text("PC 덕캐스트 [파일 주고받기]를 켜면 파일 PIN·QR이 생겨요.")
                        .font(.caption)
                        .foregroundStyle(DuckTheme.text2)
                }
                Text("PC와 아이패드 사이에 파일을 주고받고, PC 폴더의 영상을 재생목록에 넣어요.")
                    .font(.caption2)
                    .foregroundStyle(DuckTheme.text3)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    showFiles = true
                } label: {
                    Label("파일 주고받기 열기", systemImage: "folder.badge.gearshape")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.bordered)
                .tint(DuckTheme.accent)
            }
        }
    }
}

// MARK: - v0.3.13 다크 패널 버튼 모양

/// 패널 안의 차분한 회색 버튼(`현재 주소` 등).
struct DarkChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(DuckTheme.text)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.18 : 0.11))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(DuckTheme.controlStroke, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 파란 강조 버튼(`바로 재생` 등).
struct BlueActionButtonStyle: ButtonStyle {
    var disabled: Bool = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.white.opacity(disabled ? 0.55 : 1))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(disabled ? 0.35 : (configuration.isPressed ? 0.8 : 1)))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - v0.3.14 — ＋ 추가 플레이리스트 피커

/// `＋`(추가) 아이콘이 띄우는 피커 시트에 넘기는 대상.
/// PC v0.10.13+ `최근 재생` 줄은 `recentId`(PC 가 준 id), 옛 PC·현재 재생 중은 `url` 로 담는다.
struct PlaylistAddTarget: Identifiable {
    let id = UUID()
    var url: String = ""
    let title: String
    var host: String = ""
    var recentId: String = ""
    var clipId: String? = nil

    /// 보여 줄 호스트 — PC `recent.host` 가 있으면 그걸 쓰고, 없으면 주소에서 뽑는다.
    var displayHost: String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed.hasPrefix("www.") ? String(trimmed.dropFirst(4)) : trimmed
        }
        let h = URL(string: url)?.host ?? ""
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }
}

/// v0.3.14 — `최근 재생`·`현재 재생 중` 항목 옆 `＋` → 어느 재생목록에 넣을지 고르는 시트.
/// 고르면 기존 `add` API(`POST /api/playlist do=add` · 구버전은 8766)로 원탭 저장한다.
struct AddToPlaylistSheet: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var model: MediaPlaylistModel
    let target: PlaylistAddTarget
    @Environment(\.dismiss) private var dismiss
    @State private var addingName: String?
    @State private var errorText: String?

    /// 넣을 수 있는 목록 — `내 재생목록` + 사용자가 만든 재생목록(`PC 영상`·숨은 작업 목록은 뺌).
    private var candidates: [String] {
        var names: [String] = ["내 재생목록"]
        for name in model.playlists
            where !names.contains(name) && name != "PC 영상"
                && name != MediaPlaylistModel.recentPlaylistName {
            names.append(name)
        }
        return names
    }

    private var listTitle: String {
        let trimmed = target.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return target.displayHost.isEmpty ? "링크" : target.displayHost
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(listTitle)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(2)
                        if !target.displayHost.isEmpty {
                            Text(target.displayHost)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } header: {
                    Text("어느 재생목록에 넣을까요?")
                }
                Section {
                    ForEach(candidates, id: \.self) { name in
                        Button {
                            add(to: name)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "list.bullet")
                                    .foregroundStyle(Color.accentColor)
                                Text(name)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                if addingName == name {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "plus.circle.fill")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy || addingName != nil)
                    }
                } footer: {
                    if let errorText = errorText, !errorText.isEmpty {
                        Text(errorText)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    } else {
                        Text("＋로 넣은 항목만 재생목록에 남아요.")
                            .font(.caption2)
                    }
                }
            }
            .navigationTitle("재생목록에 추가")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("닫기") { dismiss() }
                        .font(.footnote.weight(.bold))
                }
            }
            .preferredColorScheme(.dark)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func add(to name: String) {
        addingName = name
        errorText = nil
        Task {
            let ok = await model.addLinkToPlaylist(url: target.url, title: target.title,
                                                   playlist: name, recentId: target.recentId,
                                                   clipId: target.clipId)
            await MainActor.run {
                addingName = nil
                if ok {
                    let added = model.statusMessage ?? ""
                    if !added.isEmpty { session.showNotice(added) }
                    dismiss()
                } else {
                    errorText = model.errorMessage ?? "재생목록에 넣지 못했어요."
                }
            }
        }
    }
}

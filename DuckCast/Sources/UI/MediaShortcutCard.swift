import SwiftUI

/// 사이드바의 **[영상 바로 재생 & 재생목록]** 카드(v0.3.2).
///
/// - 링크를 넣고 `[바로 재생]` → PC 가 링크를 HLS 조각으로 바꾸면 `/state.vod.hls` 를
///   `MediaPlayerController`(AVPlayer + AirPlay)가 연다.
/// - PC v0.10.1(`/state.api.playlists == 1`)이면 화면 PIN 쿠키(8765)만으로 재생목록을 보고 고친다 —
///   8766 파일 서버·8자리 파일 PIN 없이 목록 고르기·링크 넣기·재생·삭제·순서·이전/다음이 된다.
///   PC 파일(`path`)을 새로 넣는 것만 8766([파일 주고받기])에 남는다.
/// - PC v0.10.0 이하(`api.playlists` 없음)는 기존처럼 8766 파일 서버에 8자리 파일 PIN(또는 파일 QR)으로
///   한 번 로그인한다(토큰은 키체인에 남아 다음부터 자동).
///
/// v0.3.8 — 예전의 `재생목록 · 파일` 카드(`FilesCard`)를 흡수해 **한 카드**가 됐다:
/// 맨 위 URL 바로 재생 → 지금 재생 중 → `[재생목록 | 파일]` 탭(재생목록: 목록·항목 재생, 파일: PC 파일 서버 상태 + [재생목록 · 파일 열기]).
struct MediaShortcutCard: View {
    @EnvironmentObject var session: DuckCastSession
    /// v0.3.3 — ControlPanelView 가 만든 재생목록 모델을 클립보드 카드와 함께 쓴다.
    @ObservedObject var model: MediaPlaylistModel
    /// v0.3.8 — `파일` 탭의 [재생목록 · 파일 열기] → ControlPanelView 가 `FilesSheet` 를 띄운다.
    @Binding var showFiles: Bool

    /// v0.3.8 — 한 카드 안 두 섹션(재생목록 / 파일) 탭.
    private enum CardSection: String {
        case playlist
        case files
    }

    init(model: MediaPlaylistModel, showFiles: Binding<Bool>) {
        _model = ObservedObject(wrappedValue: model)
        _showFiles = showFiles
    }

    @State private var section: CardSection = .playlist
    @State private var pinText = ""
    @State private var pendingURL: String?
    @State private var opening = false
    /// v0.3.4 — 카드 컴팩트 탭(오른쪽 위). 리스트를 다 보이는 토글은 `showAllItems`.
    @State private var cardExpanded = false
    @State private var showAllItems = false
    @State private var showScanner = false
    /// v0.3.3 — 지금 재생 중인 영상 URL 자동 채움(✕로 지우면 이 재생에서는 다시 채우지 않는다).
    @State private var lastAutoFilledURL = ""
    @State private var autoFillDismissed = false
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
        CompactCard(title: "영상 · 재생목록 · 파일", systemImage: "play.rectangle.on.rectangle",
                    summary: cardSummary, expanded: $cardExpanded) {
            linkRow
            if !session.pcState.streaming {
                Text("PC 덕캐스트에서 [화면 보내기]가 꺼져 있어요. 재생목록 재생·링크 바로 재생은 화면 보내기를 켠 상태에서 돼요.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            nowPlayingRow
            // v0.3.8 — 재생목록과 파일을 한 카드 안 탭으로 합쳤다(예전의 `재생목록 · 파일` 카드 흡수).
            Picker("보기", selection: $section) {
                Text("재생목록").tag(CardSection.playlist)
                Text("파일").tag(CardSection.files)
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("재생목록 또는 파일 보기")
            if section == .playlist {
                playlistTab
            } else {
                filesTab
            }
        }
        .onAppear {
            prepare()
            applyAutoFillIfNeeded(force: true)
        }
        .onChange(of: cardExpanded) { open in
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
    }

    private func prepare() {
        guard session.connection != nil else { return }
        model.prepareForScreenOrFiles(session: session)
    }

    /// 지금 재생 중인 영상 URL 이 바뀌었으면 링크 칸에 자동으로 채운다(✕로 지운 뒤에는 안 채운다).
    private func applyAutoFillIfNeeded(force: Bool = false) {
        let url = session.currentPlayURL
        guard !url.isEmpty else { return }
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

    // MARK: - v0.3.8 — 한 카드 안 탭: 재생목록 / 파일

    @ViewBuilder
    private var playlistTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.loggedIn && !model.screenMode && !session.pcState.hasScreenPlaylistAPI { pinRow }
            messageRow
            if model.loggedIn || model.screenMode || session.pcState.hasScreenPlaylistAPI {
                playlistSection
            } else {
                Text("재생목록 목록·항목 재생은 PC [파일 주고받기]의 8자리 파일 PIN 을 한 번 넣으면 여기 바로 보여요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if model.screenMode || session.pcState.hasScreenPlaylistAPI {
                Text("화면 PIN 으로 바로 연결돼 있어요. PC 파일을 새로 목록에 넣을 때만 [파일] 탭의 [재생목록 · 파일 열기]에서 [재생목록에 추가]를 써 주세요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// v0.3.8 — 예전 `재생목록 · 파일` 카드 내용: PC 파일 서버 상태 + [재생목록 · 파일 열기].
    @ViewBuilder
    private var filesTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.pcState.filesPort > 0 {
                Text("PC 파일 서버가 켜져 있어요 (포트 \(session.pcState.filesPort)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if session.connection?.isOutside == true {
                Text("밖 주소에서는 파일 주고받기는 안 돼요. 재생목록·링크는 그대로 돼요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("PC 덕캐스트에서 [파일 주고받기]를 켜면 8자리 파일 PIN 이 생겨요. QR 을 찍거나 PIN 을 넣으면 파일을 주고받고, 영상을 바로 틀고, 재생목록을 고칠 수 있어요.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button {
                showFiles = true
            } label: {
                Label("재생목록 · 파일 열기", systemImage: "folder.badge.gearshape")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
    }

    // MARK: - 링크 칸 placeholder (v0.3.6 · #807-4)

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
        return "유튜브·영상 링크 (https://…)"
    }

    // MARK: - 링크 바로 재생

    private var linkRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("", text: $session.linkDraft, prompt: Text(promptText))
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .font(.footnote)
                    .focused($linkFocused)
                if !session.linkDraft.isEmpty {
                    // v0.3.3 — 지우기(✕) 버튼.
                    Button {
                        clearLinkField()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("링크 지우기")
                }
                Button {
                    playTapped()
                } label: {
                    if model.busy || opening {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("바로 재생", systemImage: "play.fill")
                            .font(.footnote.weight(.semibold))
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled((trimmedLink.isEmpty && suggestedURL.isEmpty) || model.busy || opening)
            }
            if opening {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("PC 가 링크를 여는 중… 잠시 뒤 AVPlayer 로 열려요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(trimmedLink.isEmpty && !suggestedURL.isEmpty
                     ? "칸이 비어 있으면 회색 글씨로 뜬 주소(클립보드 1번)로 [바로 재생]해요. 칸을 탭하면 깨끗이 지워지고 바로 칠 수 있어요."
                     : "PC 가 링크를 HLS 조각으로 바꾸면 AVPlayer + AirPlay 로 바로 열려요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func playTapped() {
        // v0.3.6 (#807-4) — 칸이 비어 있으면 흐릿하게 떠있는 클립보드 1번 URL(또는 지금 링크)로 바로 재생.
        let url = trimmedLink.isEmpty ? suggestedURL : trimmedLink
        guard !url.isEmpty else { return }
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

    // MARK: - 8자리 파일 PIN / QR

    @ViewBuilder
    private var pinRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PC 덕캐스트 [파일 주고받기] 탭의 8자리 파일 PIN 이나 그 QR 이 필요해요. 한 번 연결하면 이 기기에 기억해요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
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
                    .foregroundStyle(.orange)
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
                    .foregroundStyle(.orange)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                Button("닫기") { model.clearMessages() }
                    .font(.caption2)
            }
        } else if let status = model.statusMessage, !status.isEmpty {
            Text(status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 지금 재생 중 (8765 `/state.playlist` — 파일 로그인 없이도 보인다)

    @ViewBuilder
    private var nowPlayingRow: some View {
        if let now = nowPlaying {
            VStack(alignment: .leading, spacing: 6) {
                Text("지금 재생 중")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button {
                        step("prev")
                    } label: {
                        Image(systemName: "backward.end.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!now.hasPrev || model.busy)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(now.title.isEmpty ? now.name : now.title)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                        Text("\(now.name) · \(now.number)/\(now.count)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)

                    Button {
                        step("next")
                    } label: {
                        Image(systemName: "forward.end.fill")
                    }
                    .buttonStyle(.bordered)
                    .disabled(!now.hasNext || model.busy)
                }
            }
        }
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

    // MARK: - 재생목록

    @ViewBuilder
    private var playlistSection: some View {
        if !model.playlists.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.playlists, id: \.self) { name in
                        Button {
                            Task { await model.selectPlaylist(name) }
                        } label: {
                            Text(name)
                                .font(.caption.weight(model.playlistName == name ? .bold : .regular))
                                .foregroundStyle(model.playlistName == name ? Color.white : Color.primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(model.playlistName == name ? Color.blue : Color(.secondarySystemBackground))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
        }
        if model.items.isEmpty {
            if model.busy && model.playlists.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("재생목록을 불러오는 중…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("이 재생목록은 비어 있어요. 위에 링크를 넣고 [바로 재생]하면 여기에 들어가요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(visibleItems) { item in
                    HStack(spacing: 6) {
                        Button {
                            playItem(item)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.title.isEmpty ? (item.wait ? "제목 찾는 중…" : "(제목 없음)") : item.title)
                                .font(.caption)
                                .lineLimit(1)
                            if item.isFile {
                                Text("PC 파일 · \(item.path)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else if item.wait {
                                Text("PC 가 제목을 찾고 있어요 · 잠시 뒤 저절로 바뀌어요")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                        if let playing = playingIndex, playing == item.index {
                            Text("재생 중")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.blue)
                        }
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
                }
                if model.items.count > 5 {
                    Button(showAllItems ? "접기" : "\(model.items.count)편 모두 보기") {
                        showAllItems.toggle()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }
        }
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

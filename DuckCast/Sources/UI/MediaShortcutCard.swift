import SwiftUI

/// 사이드바의 **[영상 바로 재생 & 재생목록]** 카드(v0.3.1).
///
/// - 링크를 넣고 `[바로 재생]` → PC 가 링크를 HLS 조각으로 바꾸면 `/state.vod.hls` 를
///   `MediaPlayerController`(AVPlayer + AirPlay)가 연다.
/// - 지금 트는 재생목록(이름·번호·제목·이전/다음)은 8765 `/state.playlist` 로 파일 로그인 없이도 보인다.
///   이전/다음도 8765 `POST /playlist`(`d=next|prev`)만으로 된다(PC 가 TV 로 보고 있으면 PC 가 거절).
/// - 목록 고르기·항목 재생·링크 넣기는 8766 파일 서버에 8자리 파일 PIN(또는 파일 QR)이 한 번 필요하고,
///   토큰은 키체인에 남아 다음부터 자동이다.
struct MediaShortcutCard: View {
    @EnvironmentObject var session: DuckCastSession
    @StateObject private var model = MediaPlaylistModel()

    @State private var linkText = ""
    @State private var pinText = ""
    @State private var pendingURL: String?
    @State private var opening = false
    @State private var expanded = false
    @State private var showScanner = false

    private var filePort: Int { session.pcState.filesPort > 0 ? session.pcState.filesPort : 8766 }
    private var nowPlaying: PlaylistNow? { session.pcState.playlistNow }
    private var trimmedLink: String { linkText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pinDigits: Int { pinText.filter { $0.isNumber }.count }

    var body: some View {
        PanelCard(title: "영상 바로 재생 & 재생목록", systemImage: "play.rectangle.on.rectangle") {
            linkRow
            if !session.pcState.streaming {
                Text("PC 덕캐스트에서 [화면 보내기]가 꺼져 있어요. 재생목록 재생·링크 바로 재생은 화면 보내기를 켠 상태에서 돼요.")
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            if !model.loggedIn { pinRow }
            messageRow
            nowPlayingRow
            if model.loggedIn {
                playlistSection
            } else {
                Text("재생목록 목록·항목 재생은 PC [파일 주고받기]의 8자리 파일 PIN 을 한 번 넣으면 여기 바로 보여요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { prepare() }
        .onChange(of: session.connection?.id) { _ in prepare() }
        .onChange(of: session.pcState.filesPort) { _ in prepare() }
        .onReceive(session.$refreshTick.dropFirst()) { _ in
            Task { await model.syncAndRefresh() }
        }
        .onReceive(session.$mediaActive) { active in
            if active { opening = false }
        }
        .onChange(of: session.pcState.vodHLS) { value in
            if !value.isEmpty { opening = false }
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerScreen(onCode: { code in
                if FileConnection.parseQR(code) == nil {
                    return "PC 덕캐스트 [파일 주고받기] 탭에 있는 QR 코드를 찍어 주세요."
                }
                Task {
                    let error = await model.connectQR(code)
                    await MainActor.run {
                        if error == nil {
                            showScanner = false
                            pinText = ""
                            startOpeningIfNeeded()
                        } else {
                            model.errorMessage = error
                        }
                    }
                }
                return nil
            }, onClose: {
                showScanner = false
            })
        }
    }

    private func prepare() {
        guard let connection = session.connection else { return }
        model.prepare(host: connection.host, port: filePort)
    }

    // MARK: - 링크 바로 재생

    private var linkRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                TextField("유튜브·영상 링크 (https://…)", text: $linkText)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .font(.footnote)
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
                .disabled(trimmedLink.isEmpty || model.busy || opening)
            }
            if opening {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("PC 가 링크를 여는 중… 잠시 뒤 AVPlayer 로 열려요")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("PC 가 링크를 HLS 조각으로 바꾸면 AVPlayer + AirPlay 로 바로 열려요.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func playTapped() {
        let url = trimmedLink
        guard !url.isEmpty else { return }
        if model.loggedIn {
            Task { await beginPlay(url) }
        } else {
            pendingURL = url
            model.errorMessage = "한 번만 8자리 파일 PIN(또는 파일 QR)으로 연결하면 PC 에서 바로 틀어요."
        }
    }

    private func beginPlay(_ url: String) async {
        let ok = await model.playLink(url: url)
        await MainActor.run {
            if ok {
                opening = true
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
        Task { await beginPlay(pending) }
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
            Text("이 재생목록은 비어 있어요. 위에 링크를 넣고 [바로 재생]하면 여기에 들어가요.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(visibleItems) { item in
                    HStack(spacing: 8) {
                        Button {
                            playItem(item)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                        Text(item.title.isEmpty ? "(제목 없음)" : item.title)
                            .font(.caption)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let playing = playingIndex, playing == item.index {
                            Text("재생 중")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.blue)
                        }
                    }
                }
                if model.items.count > 5 {
                    Button(expanded ? "접기" : "\(model.items.count)편 모두 보기") {
                        expanded.toggle()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    private var visibleItems: [PlaylistItem] {
        if expanded || model.items.count <= 5 { return model.items }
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
}

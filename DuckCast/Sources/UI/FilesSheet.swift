import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// PC 파일 주고받기(https 8766) + 영상 재생목록 + 바로 재생을 한 시트에서 다룬다.
///
/// v0.3.3 개편
/// - 상단 바: 왼쪽 `로그아웃` · 오른쪽 `✕` 아이콘.
/// - 탭 순서 `[재생목록]` · `[파일]` — 열자마자 재생목록 탭이 먼저 보인다.
/// - 재생목록 탭: 위 `[ 내 재생목록 ] [ 2 ] [ ＋ ]` 탭 → 가운데 `1, 2, 3…` 리스트(스와이프로 삭제·순서)
///   → 리스트 맨 아래 `＋ 링크 붙여넣기`. 현재 재생 바는 사이드바에만 둔다.
struct FilesSheet: View {
    @EnvironmentObject var session: DuckCastSession
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = FilesModel()

    /// 0 = 재생목록(기본), 1 = 파일
    @State private var tab = 0
    @State private var showScanner = false
    @State private var pinInput = ""
    @State private var showImporter = false
    @State private var newListName = ""
    @State private var newURL = ""
    @State private var showNewListAlert = false
    @State private var showAddLinkAlert = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !model.loggedIn {
                    loginView
                } else {
                    Picker("", selection: $tab) {
                        Text("재생목록").tag(0)
                        Text("파일").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 14)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                    if tab == 0 {
                        playlistsView
                    } else {
                        filesView
                    }
                }
                messageBar
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("재생목록 · 파일")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if model.loggedIn {
                        Button("로그아웃") {
                            model.logout()
                        }
                        .font(.footnote)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("닫기")
                }
            }
        }
        .onAppear {
            let port = session.pcState.filesPort > 0 ? session.pcState.filesPort : 8766
            model.prepare(host: session.connection?.host ?? "", port: port)
        }
        .fullScreenCover(isPresented: $showScanner) {
            QRScannerScreen(onCode: { code in
                if FileConnection.parseQR(code) != nil {
                    Task {
                        let error = await model.connectQR(code)
                        await MainActor.run {
                            if error == nil { showScanner = false } else { model.errorMessage = error }
                        }
                    }
                    return nil
                }
                return "PC 덕캐스트 [파일 주고받기] 탭에 있는 QR 코드를 찍어 주세요."
            }, onClose: {
                showScanner = false
            })
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result, !urls.isEmpty {
                Task { await model.upload(urls: urls) }
            }
        }
        .sheet(item: $model.sharePayload) { payload in
            ActivityView(items: [payload.url])
                .presentationDetents([.medium, .large])
        }
        .alert("새 재생목록", isPresented: $showNewListAlert) {
            TextField("목록 이름", text: $newListName)
            Button("만들기") {
                let name = newListName
                newListName = ""
                Task { await model.createPlaylist(name) }
            }
            Button("취소", role: .cancel) {
                newListName = ""
            }
        } message: {
            Text("새 재생목록 이름을 넣어 주세요.")
        }
        .alert("링크 붙여넣기", isPresented: $showAddLinkAlert) {
            TextField("https://…", text: $newURL)
            Button("추가") {
                let url = newURL
                newURL = ""
                Task {
                    await model.addURL(url)
                    session.pollState()
                }
            }
            Button("취소", role: .cancel) {
                newURL = ""
            }
        } message: {
            Text(model.playlistName.isEmpty ? "어느 재생목록에 넣을지 먼저 골라 주세요." : "'\(model.playlistName)' 재생목록에 넣어요.")
        }
    }

    // MARK: - 안내 막대

    private var messageBar: some View {
        Group {
            if let error = model.errorMessage, !error.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Button("닫기") { model.errorMessage = nil }
                        .font(.caption2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
            } else if let status = model.statusMessage, !status.isEmpty {
                HStack(spacing: 8) {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("닫기") { model.statusMessage = nil }
                        .font(.caption2)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(.systemBackground))
            }
        }
    }

    // MARK: - 로그인 (QR / 8자리 PIN)

    private var loginView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                PanelCard(title: "PC 파일 서버", systemImage: "lock.shield") {
                    if !model.host.isEmpty {
                        Text(model.hostPort)
                            .font(.system(.footnote, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Text("PC 덕캐스트의 [파일 주고받기] 탭에 있는 QR 을 찍거나, 그 화면의 8자리 파일 PIN 을 넣어 주세요.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if session.pcState.filesPort == 0 {
                        Text("지금 화면 상태에서 PC 파일 서버가 꺼져 있을 수 있어요. PC 덕캐스트에서 [파일 주고받기]를 켜 주세요.")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    Button {
                        showScanner = true
                    } label: {
                        Label("파일 QR 찍기", systemImage: "qrcode.viewfinder")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Text("또는 8자리 파일 PIN")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("12345678", text: $pinInput)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.title3, design: .monospaced))
                        Button("연결") {
                            let pin = pinInput
                            Task { await model.connect(pin: pin) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(pinInput.filter { $0.isNumber }.count != 8 || model.busy)
                    }
                    if model.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("PC 파일 서버에 들어가는 중…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("파일 PIN 입력만 할 때는 처음 한 번 본 PC 인증서를 이 기기에 고정해 다음부터 견줘요. QR 을 찍으면 인증서 지문까지 한 번에 맞춰요.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
        }
    }

    // MARK: - 파일 탭

    private var filesView: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    Task { await model.goUp() }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(model.dir.isEmpty || model.busy)

                Text(model.currentPath.isEmpty ? "폴더" : model.currentPath)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)

                Button {
                    Task { await model.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Button {
                    showImporter = true
                } label: {
                    Label("올리기", systemImage: "square.and.arrow.up")
                        .font(.footnote.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(model.busy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)

            HStack {
                Text("남은 자리 \(formatBytes(model.freeBytes))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if model.more {
                    Text("· 파일이 많아 일부만 보여요")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)

            if let uploading = model.uploadingName {
                HStack(spacing: 8) {
                    ProgressView(value: model.uploadProgress)
                    Text("올리는 중: \(uploading)")
                        .font(.caption2)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }
            if let downloading = model.downloadName {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("받는 중: \(downloading)")
                        .font(.caption2)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            }

            List {
                if model.items.isEmpty {
                    Text("아직 파일이 없어요. PC 의 이 폴더에 넣으면 저절로 여기에 보여요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.items) { item in
                    fileRow(item)
                }
            }
            .listStyle(.plain)
        }
    }

    private func fileRow(_ item: FileItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.isDir ? "folder.fill" : fileIcon(item.name))
                .foregroundStyle(item.isDir ? Color.blue : Color.secondary)
                .frame(width: 24)
            if item.isDir {
                Button {
                    Task { await model.open(dir: item.id) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("폴더")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text("\(formatBytes(item.size)) · \(shortDate(item.modified))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Menu {
                    let ext = (item.name as NSString).pathExtension.lowercased()
                    let isVideo = FileTypeMap.canPlayDirectly(ext) || videoExtensions.contains(ext)
                    if isVideo {
                        Button {
                            play(item)
                        } label: {
                            Label("바로 재생", systemImage: "play.circle")
                        }
                        Button {
                            Task {
                                await model.addFile(item)
                                session.pollState()
                            }
                        } label: {
                            Label("재생목록에 추가", systemImage: "text.badge.plus")
                        }
                    }
                    Button {
                        Task { await model.download(item) }
                    } label: {
                        Label("받기 (공유/파일에 저장)", systemImage: "arrow.down.circle")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .foregroundStyle(.blue)
                        .frame(width: 34, height: 34)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv", "ts",
                                                  "m2ts", "mts", "mpg", "mpeg", "flv", "3gp"]

    private func fileIcon(_ name: String) -> String {
        let ext = (name as NSString).pathExtension.lowercased()
        if videoExtensions.contains(ext) { return "film" }
        if ["jpg", "jpeg", "png", "gif", "heic", "webp"].contains(ext) { return "photo" }
        if ["mp3", "m4a", "wav", "flac", "aac"].contains(ext) { return "music.note" }
        return "doc"
    }

    private func play(_ item: FileItem) {
        let ext = (item.name as NSString).pathExtension.lowercased()
        guard let source = model.playbackSource(for: item) else {
            model.errorMessage = "파일 PIN을 다시 넣어 주세요."
            return
        }
        if !FileTypeMap.canPlayDirectly(ext) {
            // AVPlayer 가 직접 못 여는 형식 — 재생목록에 넣고 PC 가 HLS 로 바꿔 주게 안내.
            session.showNotice("이 형식(\(ext))은 아이패드에서 바로 못 틀어요. [재생목록에 추가] 후 재생목록에서 재생하면 PC 가 HLS 로 바꿔 보내요.")
            return
        }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            session.playLocalFile(source)
        }
    }

    // MARK: - 재생목록 탭 (v0.3.3 개편)

    private var playlistsView: some View {
        VStack(spacing: 0) {
            // 상단 [ 내 재생목록 ] [ 2 ] [ ＋ ] 탭 방식
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.playlists, id: \.self) { name in
                        Button {
                            Task { await model.selectPlaylist(name) }
                        } label: {
                            Text(name)
                                .font(.footnote.weight(model.playlistName == name ? .bold : .regular))
                                .foregroundStyle(model.playlistName == name ? Color.white : Color.primary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(
                                    Capsule().fill(model.playlistName == name ? Color.blue : Color(.secondarySystemBackground))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        showNewListAlert = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.blue)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color(.secondarySystemBackground)))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy)
                    .accessibilityLabel("새 재생목록 만들기")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 2)
            }
            .padding(.top, 8)
            .padding(.bottom, 6)

            List {
                if model.playlistItems.isEmpty {
                    Text("아직 항목이 없어요. 맨 아래 ＋ 로 링크를 붙여넣어 주세요.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(model.playlistItems) { item in
                    playlistRow(item)
                }
                // 리스트 맨 아래 ＋ 링크 붙여넣기 버튼
                Section {
                    Button {
                        showAddLinkAlert = true
                    } label: {
                        Label("링크 붙여넣기", systemImage: "plus.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .disabled(model.busy || model.playlistName.isEmpty)
                }
            }
            .listStyle(.insetGrouped)
            .refreshable {
                await model.loadPlaylists()
            }
        }
    }

    private func playlistRow(_ item: PlaylistItem) -> some View {
        Button {
            Task {
                await model.play(item.index)
                session.pollState()
            }
        } label: {
            HStack(spacing: 10) {
                Text("\(item.index + 1).")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 26, alignment: .trailing)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? (item.wait ? "제목 찾는 중…" : "(제목 없음)") : item.title)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if item.isFile {
                        Text("PC 파일: \(item.path)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if item.wait {
                        Text("PC 가 제목을 찾고 있어요 · 잠시 뒤 저절로 바뀌어요")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if item.wait {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.blue)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task {
                    await model.remove(item.index)
                    session.pollState()
                }
            } label: {
                Label("삭제", systemImage: "trash")
            }
            Button {
                Task { await model.move(item.index, by: -1) }
            } label: {
                Label("위로", systemImage: "arrow.up")
            }
            .tint(.gray)
            .disabled(item.index == 0 || model.busy)
            Button {
                Task { await model.move(item.index, by: 1) }
            } label: {
                Label("아래로", systemImage: "arrow.down")
            }
            .tint(.gray)
            .disabled(item.index >= model.playlistItems.count - 1 || model.busy)
        }
    }

    private func formatBytes(_ value: Int64) -> String {
        if value < 1024 { return "\(value)B" }
        var size = Double(value)
        let units = ["KB", "MB", "GB", "TB"]
        var index = -1
        repeat {
            size /= 1024
            index += 1
        } while size >= 1024 && index < units.count - 1
        return (size >= 100 ? String(format: "%.0f", size) : String(format: "%.1f", size)) + units[index]
    }

    private func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M월 d일 HH:mm"
        return formatter.string(from: date)
    }
}

/// 공유 시트(받은 파일을 '파일에 저장' 등으로 넘긴다).
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

import SwiftUI
import UIKit

// MARK: - 3. 클립보드 (별도 컴팩트 탭 · PC v0.10.2 → v0.3.12 · PC v0.10.10 규격 다)

/// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 앱 `클립보드` 카드.
/// - `texts`: 최근 5개 글(검수 코드 같은 비밀 글은 `비밀일 수 있는 글 · N자`). 글자 없는 복사 아이콘(`doc.on.doc`)
///   하나로 `UIPasteboard.general.string` 에 복사(누르면 잠깐 `checkmark`). 비밀 글은 [보기]로 내용을 펼쳐 본다.
/// - `images`: 최신 2장 썸네일 + 복사 아이콘 — 원본(`w` 없이)을 받아 `UIPasteboard.general.image` 에 복사.
/// - `items`: 틀 수 있는 링크 — 재생·재생목록 담기·붙여넣기를 아이콘 버튼으로 간결하게.
struct ClipboardCard: View {
    @EnvironmentObject var session: DuckCastSession
    @ObservedObject var model: MediaPlaylistModel
    /// v0.3.13 — 펼침 상태를 도구창(ControlPanelView)이 가진다(카드 바로가기로 펼칠 수 있게).
    @Binding var expanded: Bool
    /// 복사 직후 잠깐 `checkmark` 로 바뀐 항목.
    @State private var copiedTextId: String?
    @State private var copiedImageId: String?
    @State private var copiedLinkId: String?
    /// 비밀 글 내용을 펼쳐 볼 항목.
    @State private var revealedTextIds = Set<String>()
    @State private var revealingId: String?

    private var hasAny: Bool {
        !session.clipItems.isEmpty || !session.clipTexts.isEmpty || !session.clipImages.isEmpty
    }

    var body: some View {
        CompactCard(title: "클립보드", systemImage: "doc.on.clipboard",
                    summary: clipSummary, expanded: $expanded) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("PC에서 복사·캡처한 글과 이미지 · 30분 뒤 사라져요")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        session.refreshClipboard()
                        loadThumbs()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(session.clipLoading)
                    .accessibilityLabel("클립보드 새로고침")
                }
                if session.pcState.viewOnly {
                    // v0.3.15 빌드 32 · PC v0.10.15 — 보기만 모드에서는 클립보드가 403 view_only 로 막혀 있다.
                    Text("보기만 모드에서는 클립보드를 볼 수 없어요. 화면과 한 줄 대화만 할 수 있어요.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let error = session.clipError, !error.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                        Spacer(minLength: 0)
                    }
                }
                if !session.pcState.viewOnly {
                    if session.clipLoading && !hasAny {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("PC에서 복사한 글을 불러오는 중…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if !hasAny && !session.clipOn {
                        Text("PC 덕캐스트에서 'PC에서 복사한 내용을 아이패드 앱에 보여 주기'가 꺼져 있어요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if !hasAny {
                        Text("PC에서 글을 복사(Ctrl+C)하거나 화면을 캡처하면 여기에 떠요.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        if !session.clipTexts.isEmpty { textsSection }
                        if !session.clipImages.isEmpty { imagesSection }
                        if !session.clipItems.isEmpty { linksSection }
                    }
                }
            }
        }
        .onChange(of: expanded) { open in
            if open {
                session.refreshClipboard()
                loadThumbs()
            }
        }
        .onChange(of: session.clipImages) { _ in loadThumbs() }
        .onReceive(session.$refreshTick.dropFirst()) { _ in
            if expanded { session.refreshClipboard(silent: true) }
        }
    }

    private var clipSummary: String {
        guard session.clipLoaded else { return "" }
        var parts: [String] = []
        if !session.clipTexts.isEmpty { parts.append("글 \(session.clipTexts.count)") }
        if !session.clipImages.isEmpty { parts.append("이미지 \(session.clipImages.count)") }
        if !session.clipItems.isEmpty { parts.append("링크 \(session.clipItems.count)") }
        return parts.isEmpty ? "0개" : parts.joined(separator: " · ")
    }

    private func loadThumbs() {
        let images = session.clipImages
        guard !images.isEmpty else { return }
        Task { @MainActor in
            for image in images { session.loadClipThumbnail(image) }
        }
    }

    // MARK: 글(texts)

    private var textsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("글")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            ForEach(session.clipTexts) { item in
                textRow(item)
            }
        }
    }

    private func textRow(_ item: PCClipTextItem) -> some View {
        let revealed = revealedTextIds.contains(item.id) ? session.clipTextData[item.id] : nil
        let showingSecret = (item.secret || item.preview.isEmpty) && revealed == nil
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                if let revealed = revealed {
                    Text(revealed)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else if showingSecret {
                    Label(item.displayText, systemImage: "lock.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(item.displayText)
                        .font(item.link.isEmpty ? .system(size: 12, design: .monospaced) : .footnote)
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text(ageText(item.age))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture {
                if !item.link.isEmpty {
                    session.linkDraft = item.link
                    session.showNotice("링크 칸에 채웠어요")
                }
            }

            VStack(spacing: 6) {
                if item.secret || (item.preview.isEmpty && item.needsFetch) {
                    Button {
                        reveal(item)
                    } label: {
                        if revealingId == item.id {
                            ProgressView().controlSize(.small).frame(width: 30, height: 30)
                        } else {
                            Image(systemName: revealed != nil ? "eye.slash" : "eye")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 30, height: 30)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(revealed != nil ? "글 내용 숨기기" : "글 내용 보기")
                }
                if !item.link.isEmpty {
                    Button {
                        playLinkText(item.link)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Color.blue)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.borderless)
                    .disabled(model.busy)
                    .accessibilityLabel("링크 바로 재생")
                }
                copyIconButton(copied: copiedTextId == item.id, label: "글 복사") {
                    copyText(item)
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    private func reveal(_ item: PCClipTextItem) {
        if revealedTextIds.contains(item.id) {
            revealedTextIds.remove(item.id)
            return
        }
        revealingId = item.id
        Task { @MainActor in
            let text = await session.clipFullText(for: item)
            revealingId = nil
            if text != nil { revealedTextIds.insert(item.id) }
        }
    }

    private func copyText(_ item: PCClipTextItem) {
        Task { @MainActor in
            let ok = await session.copyClipText(item)
            guard ok else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.showNotice("글을 복사했어요")
            copiedTextId = item.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                if copiedTextId == item.id { copiedTextId = nil }
            }
        }
    }

    private func playLinkText(_ url: String) {
        let basePlayId = session.pcState.playId
        session.linkDraft = url
        Task {
            let ok = await model.playLink(url: url)
            await MainActor.run {
                if ok {
                    session.notePlayedURL(url, fromPlayId: basePlayId)
                    session.pollState()
                    session.pollStateBurst()
                }
            }
        }
    }

    // MARK: 이미지(images · 최신 2장)

    private var imagesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("이미지")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            ForEach(session.clipImages) { image in
                imageRow(image)
            }
        }
    }

    private func imageRow(_ image: PCClipImage) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                if let data = session.clipImageThumbs[image.id], let picture = UIImage(data: data) {
                    Image(uiImage: picture)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        Color(.tertiarySystemBackground)
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .frame(width: 84, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 1))

            VStack(alignment: .leading, spacing: 2) {
                Text(image.width > 0 && image.height > 0 ? "\(image.width)×\(image.height) PNG" : "캡처 이미지")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text(image.bytes > 0 ? "\(ageText(image.age)) · \(byteText(image.bytes))" : ageText(image.age))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            copyIconButton(copied: copiedImageId == image.id, label: "이미지 복사") {
                copyImage(image)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    private func copyImage(_ image: PCClipImage) {
        Task { @MainActor in
            let ok = await session.copyClipImage(image)
            guard ok else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            session.showNotice("이미지를 복사했어요")
            copiedImageId = image.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                if copiedImageId == image.id { copiedImageId = nil }
            }
        }
    }

    // MARK: 링크(items · 틀 수 있는 링크)

    private var linksSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !session.clipTexts.isEmpty {
                Text("틀 수 있는 링크")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            ForEach(session.clipItems) { item in
                linkRow(item)
            }
        }
    }

    private func linkRow(_ item: PCClipItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                session.linkDraft = item.url
                session.showNotice("링크 칸에 채웠어요")
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title.isEmpty ? (item.host.isEmpty ? "링크" : item.host) : item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    Text(item.url)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(item.host) · \(ageText(item.age))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Button {
                    play(item)
                } label: {
                    Label("링크 재생", systemImage: "play.fill")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.busy)
                .accessibilityLabel("링크 재생 — \(item.title.isEmpty ? item.url : item.title)")

                Button {
                    add(item)
                } label: {
                    Image(systemName: "plus")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.busy)
                .accessibilityLabel("재생목록에 넣기")

                copyIconButton(copied: copiedLinkId == item.id, label: "링크 복사") {
                    UIPasteboard.general.string = item.url
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    session.showNotice("링크를 복사했어요")
                    copiedLinkId = item.id
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        if copiedLinkId == item.id { copiedLinkId = nil }
                    }
                }

                Button {
                    session.linkDraft = item.url
                    session.showNotice("링크 칸에 붙여넣었어요")
                } label: {
                    Image(systemName: "arrow.down.doc")
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("링크 칸에 붙여넣기")

                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.secondarySystemBackground)))
    }

    /// v0.3.12 — 글자 없이 복사 아이콘만(`doc.on.doc`), 누르면 잠깐 `checkmark`.
    private func copyIconButton(copied: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(copied ? Color.green : Color.blue)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(.systemBackground)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.black.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(copied ? "복사됨" : label)
    }

    private func ageText(_ age: Int) -> String {
        if age < 60 { return "방금" }
        if age < 3600 { return "\(age / 60)분 전" }
        return "\(age / 3600)시간 전"
    }

    private func byteText(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes)B" }
        if bytes < 1024 * 1024 { return String(format: "%.0fKB", Double(bytes) / 1024.0) }
        return String(format: "%.1fMB", Double(bytes) / 1024.0 / 1024.0)
    }

    private func play(_ item: PCClipItem) {
        session.linkDraft = item.url
        let basePlayId = session.pcState.playId
        Task {
            let ok = await model.playLink(url: item.url, clipId: item.id)
            await MainActor.run {
                if ok {
                    session.notePlayedURL(item.url, fromPlayId: basePlayId)
                    session.pollState()
                    session.pollStateBurst()
                }
            }
        }
    }

    private func add(_ item: PCClipItem) {
        Task {
            let ok = await model.addClipToPlaylist(clipId: item.id, fallbackURL: item.url)
            await MainActor.run {
                if ok {
                    session.showNotice("재생목록에 넣었어요")
                    session.pollState()
                }
            }
        }
    }
}

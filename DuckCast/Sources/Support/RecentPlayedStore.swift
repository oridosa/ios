import Foundation

/// v0.3.14 — 앱에서 링크를 바로 재생할 때마다 자동으로 쌓이는 **`최근 재생`** 한 줄(최대 5개 · 최신순).
///
/// `DuckCastSession.recentPlayed` 가 `UserDefaults`(`duckcast.recentPlayed.v1`)에 JSON 으로 저장한다.
/// 중복은 맨 위로 올리고, 6번째부터는 가장 오래된 항목을 자동으로 지운다.
/// (PC 가 나중에 `/api/playlists` 응답에 `recent` 필드를 주면 `PlaylistShow.recent` 가 우선 쓰인다.)
struct RecentPlayedItem: Identifiable, Equatable, Codable {
    let url: String
    var title: String
    var playedAt: Double

    var id: String { url }

    /// 제목이 아직 없으면 주소의 호스트(또는 `"링크"`)로 대신 보여 준다.
    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return host.isEmpty ? "링크" : host
    }

    /// 주소의 호스트(`www.` 는 뗀다).
    var host: String {
        let value = URL(string: url)?.host ?? ""
        return value.hasPrefix("www.") ? String(value.dropFirst(4)) : value
    }
}

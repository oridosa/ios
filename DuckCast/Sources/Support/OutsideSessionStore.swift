import Foundation

/// v0.3.4 (#787) — 임시 외부 주소 세션(주소 + token + 남은 시간).
///
/// PC v0.10.3 의 밖 주소는 코드가 한 번 쓰면 끝이고 새 코드는 PC 앞에서만 나오기 때문에,
/// 아이패드가 앱을 정리했을 때 다시 들어오려면 들어간 뒤 받은 token 을 기억해야 한다.
/// 주소와 token 은 **키체인(ThisDeviceOnly)에만** 두고 최근 연결 목록에는 남기지 않는다.
/// 남은 시간이 다 되거나 401·410 을 받으면 바로 지운다.
struct OutsideSession: Codable, Equatable {
    var host: String
    var token: String
    /// 저장한 때 남아 있던 초.
    var left: Int
    /// PC 가 열어 둔 전체 시간(초).
    var most: Int
    /// 저장한 시각(epoch seconds).
    var savedAt: Double

    var remaining: Int {
        max(0, Int(Double(left) - (Date().timeIntervalSince1970 - savedAt)))
    }

    var connection: DuckConnection {
        var c = DuckConnection(host: host, port: 443, pin: "", name: "밖 주소")
        c.outside = true
        c.token = token
        return c
    }
}

enum OutsideSessionStore {
    private static let account = "outside-session"

    static func load() -> OutsideSession? {
        guard let text = KeychainStore.string(account: account),
              let data = text.data(using: .utf8),
              let session = try? JSONDecoder().decode(OutsideSession.self, from: data) else {
            return nil
        }
        return session
    }

    static func save(host: String, token: String, left: Int, most: Int) {
        let session = OutsideSession(host: host, token: token, left: max(0, left), most: max(0, most),
                                     savedAt: Date().timeIntervalSince1970)
        if let data = try? JSONEncoder().encode(session),
           let text = String(data: data, encoding: .utf8) {
            KeychainStore.set(text, account: account)
        }
    }

    /// `/state.outside` 로 남은 시간이 갱신될 때 — 지금 시각 기준으로 다시 적어 같은 마감 시각을 유지한다.
    static func touch(left: Int, most: Int) {
        guard let current = load(), current.token.count > 0 else { return }
        let now = Date().timeIntervalSince1970
        // 2초마다 /state 가 와도 키체인을 자주 쓰지 않게 5초에 한 번만 다시 적는다(마감 10초 전부터는 매번).
        if left > 10, now - current.savedAt < 5, most <= 0 || current.most == most { return }
        save(host: current.host, token: current.token, left: left, most: most > 0 ? most : current.most)
    }

    static func clear() {
        KeychainStore.delete(account: account)
    }
}

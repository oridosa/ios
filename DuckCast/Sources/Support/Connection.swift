import Foundation

enum ConnectionParseError: LocalizedError {
    case empty
    case invalidURL
    case notDuckCast(String)

    var errorDescription: String? {
        switch self {
        case .empty:
            return "QR 코드에 주소가 없어요."
        case .invalidURL:
            return "덕캐스트 주소를 읽지 못했어요."
        case .notDuckCast(let why):
            return why
        }
    }
}

/// PC DuckCast 가 QR 코드와 주소에 넣는 값: `http://<IP>:<port>/?pin=<PIN>`
///
/// v0.3.4 — PC v0.10.3 '임시 외부 주소'(`https://….trycloudflare.com/#dc=1&c=코드8자`)도 받는다.
/// 밖 주소는 포트 443 · https/wss · 화면 PIN 은 QR 에 없어서 손으로 넣고, 들어갈 때 `/outside/enter` 로
/// 일회용 코드 + PIN 을 한 번만 바꿔 token 을 받는다.
struct DuckConnection: Codable, Hashable, Identifiable {
    var id: UUID
    var host: String
    var port: Int
    var pin: String
    var name: String
    var lastUsed: Date
    /// v0.3.4 — 임시 외부 주소(https 443 · wss · `#dc=1&c=…`).
    var outside: Bool
    /// 외부 주소 QR 의 8자 일회용 코드(들어갈 때 한 번만 쓴다).
    var code: String
    /// `/outside/enter` 가 준 로그인 토큰. 메모리에만 둔다(키체인은 `OutsideSessionStore`).
    var token: String?

    enum CodingKeys: String, CodingKey {
        case id, host, port, pin, name, lastUsed, outside, code
    }

    init(id: UUID = UUID(), host: String, port: Int = 8765, pin: String = "",
         name: String = "", lastUsed: Date = Date(),
         outside: Bool = false, code: String = "", token: String? = nil) {
        self.id = id
        self.host = host
        self.port = port
        self.pin = pin
        self.name = name
        self.lastUsed = lastUsed
        self.outside = outside
        self.code = code
        self.token = token
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 8765
        pin = try c.decodeIfPresent(String.self, forKey: .pin) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        lastUsed = try c.decodeIfPresent(Date.self, forKey: .lastUsed) ?? Date()
        outside = try c.decodeIfPresent(Bool.self, forKey: .outside) ?? false
        code = try c.decodeIfPresent(String.self, forKey: .code) ?? ""
        token = nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(host, forKey: .host)
        try c.encode(port, forKey: .port)
        try c.encode(pin, forKey: .pin)
        try c.encode(name, forKey: .name)
        try c.encode(lastUsed, forKey: .lastUsed)
        try c.encode(outside, forKey: .outside)
        try c.encode(code, forKey: .code)
    }

    var isOutside: Bool { outside }

    var displayName: String {
        if !name.isEmpty { return name }
        return outside ? "밖 주소 · \(host)" : hostPort
    }

    var hostPort: String {
        if outside { return host }
        return host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    var maskedPin: String {
        if outside { return "밖 주소" }
        return pin.isEmpty ? "PIN 없음" : "PIN " + String(repeating: "•", count: max(2, pin.count))
    }

    func httpURL(path: String, query: [URLQueryItem] = [], includePin: Bool = true) -> URL? {
        var comps = URLComponents()
        comps.scheme = outside ? "https" : "http"
        comps.host = host
        comps.port = outside ? nil : port
        comps.path = path
        var items = query
        // 밖 주소는 주소에 pin= 을 붙이지 않는다(token 을 쿠키로 보낸다).
        if !outside && includePin && !pin.isEmpty {
            items.append(URLQueryItem(name: "pin", value: pin))
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url
    }

    /// DuckCast 화면 송출 WebSocket (`/ws?fmt=h264&page=ios-xxxx&pin=...`).
    /// `page` 는 v0.9.0 부터 쓰는 연결 이름표다. 같은 `page` 로 새로 붙으면 PC 가 옛 연결을 정리하고,
    /// 다른 `page`(아이폰·아이패드)는 서로 끊지 않는다(옛 버전은 모르는 값을 그냥 무시한다).
    /// 로그인 쿠키 토큰이 있으면 주소에 `pin=` 을 싣지 않는다.
    /// v0.3.4 · PC v0.10.3 — `mode=smooth|instant` 를 붙이면 PC 가 보는 기기마다 다르게 보낸다.
    /// v0.3.9 · PC v0.10.7 (클로드 #842) — `why` 로 소켓을 새로 여는 까닭을 보낸다
    /// (`start`·`retry`·`restart`·`mode`·`frames`·`state`·`audio`·`media`·`back`). PC 진단 로그(`app_reopen`)에 남는다.
    /// v0.3.11 — `audio: false` 를 주면 `&audio=0` 을 붙인다(즉각 모드는 소리 없이 영상만 — PC 가 나중에
    /// 이 파라미터를 지원하면 오디오 믹싱까지 덜 수 있게 확장만 열어 둔다. 모르는 PC 는 그냥 무시한다).
    /// v0.3.11 빌드 18 · 클로드 #859 (규격 라) — `away`: 앱이 백그라운드에 있던 시간(초, 정수, 없으면 0)을
    /// `&away=<초>` 로 항상 싣는다(모르는 PC 는 그냥 무시한다).
    func webSocketURL(page: String, token: String? = nil, mode: String? = nil, why: String? = nil,
                      audio: Bool? = nil, away: Int = 0) -> URL? {
        var comps = URLComponents()
        comps.scheme = outside ? "wss" : "ws"
        comps.host = host
        comps.port = outside ? nil : port
        comps.path = "/ws"
        var items = [
            URLQueryItem(name: "fmt", value: "h264"),
            URLQueryItem(name: "page", value: page),
        ]
        if let mode = mode, !mode.isEmpty {
            items.append(URLQueryItem(name: "mode", value: mode))
        }
        if let why = why, !why.isEmpty {
            items.append(URLQueryItem(name: "why", value: why))
        }
        if audio == false {
            items.append(URLQueryItem(name: "audio", value: "0"))
        }
        items.append(URLQueryItem(name: "away", value: String(max(0, away))))
        if !outside && token == nil && !pin.isEmpty {
            items.append(URLQueryItem(name: "pin", value: pin))
        }
        comps.queryItems = items
        return comps.url
    }

    /// 앱 실행/연결마다 새로 만드는 WebSocket 이름표(`ios-<무작위 12자리>`).
    /// PC 는 영문 소문자·숫자만 남겨 16자까지 받으므로 `ios` + 12자리로 맞춘다.
    static func makePageId() -> String {
        let random = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        return "ios-\(random.prefix(12))"
    }

    static func sanitizePin(_ raw: String) -> String {
        String(raw.filter { $0.isNumber }.prefix(8))
    }

    /// 밖 주소 QR 의 8자 일회용 코드(영문 대문자·숫자만).
    static func sanitizeCode(_ raw: String) -> String {
        let filtered = raw.uppercased().filter { ($0 >= "A" && $0 <= "Z") || ($0 >= "0" && $0 <= "9") }
        return String(filtered.prefix(8))
    }

    /// `#dc=1&c=코드8자` 조각을 이름→값 표로.
    static func fragmentParams(_ fragment: String) -> [String: String] {
        var out: [String: String] = [:]
        for part in fragment.split(separator: "&") {
            let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = pair.first?.lowercased(), !key.isEmpty else { continue }
            let raw = pair.count > 1 ? pair[1] : ""
            out[key] = raw.removingPercentEncoding ?? raw
        }
        return out
    }

    /// QR 문자열이나 손으로 넣은 주소에서 host / port / pin (또는 밖 주소 코드)을 뽑는다.
    static func parse(_ rawInput: String) throws -> DuckConnection {
        let raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { throw ConnectionParseError.empty }
        var text = raw
        let lower = text.lowercased()
        if lower.hasPrefix("duckcast://") {
            text = "http://" + String(text.dropFirst("duckcast://".count))
        } else if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "http://" + text
        }
        guard var comps = URLComponents(string: text) else {
            throw ConnectionParseError.invalidURL
        }
        let scheme = comps.scheme?.lowercased() ?? ""
        let fragment = comps.fragment ?? ""
        let params = fragmentParams(fragment)
        if params["dc"] == "1" || (params["c"] != nil && params["pin"] == nil) {
            // v0.3.4 — PC v0.10.3 임시 외부 주소: `https://….trycloudflare.com/#dc=1&c=코드8자`
            guard scheme == "https" else {
                throw ConnectionParseError.notDuckCast("밖 주소는 https://…/#dc=1&c=코드 주소예요.")
            }
            guard let host = comps.host, !host.isEmpty else {
                throw ConnectionParseError.invalidURL
            }
            let code = sanitizeCode(params["c"] ?? "")
            guard code.count == 8 else {
                throw ConnectionParseError.notDuckCast("밖 주소의 8자리 코드를 읽지 못했어요. PC 화면의 밖 주소 QR을 다시 찍어 주세요.")
            }
            return DuckConnection(host: host, port: 443, pin: "", name: "밖 주소",
                                  outside: true, code: code)
        }
        if scheme == "https" {
            throw ConnectionParseError.notDuckCast("파일 주고받기 QR 같아요. PC 덕캐스트의 화면 송출 주소(QR)를 찍어 주세요.")
        }
        guard let host = comps.host, !host.isEmpty else {
            throw ConnectionParseError.invalidURL
        }
        let port = comps.port ?? 8765
        guard port > 0 && port <= 65535 else {
            throw ConnectionParseError.invalidURL
        }
        var pin = ""
        if let items = comps.queryItems {
            for item in items where item.name.lowercased() == "pin" {
                if let value = item.value { pin = value }
                break
            }
        }
        if pin.isEmpty, let fragment = comps.fragment, !fragment.isEmpty {
            // 파일 QR 처럼 `#pin=1234` 또는 `#1234` 가 붙는 경우도 받아 둔다.
            let f = fragment.trimmingCharacters(in: .whitespaces)
            if let range = f.range(of: "pin=", options: .caseInsensitive) {
                pin = String(f[range.upperBound...])
            } else if f.allSatisfy({ $0.isNumber }) {
                pin = f
            }
        }
        pin = sanitizePin(pin)
        return DuckConnection(host: host, port: port, pin: pin, name: "")
    }
}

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
struct DuckConnection: Codable, Hashable, Identifiable {
    var id: UUID
    var host: String
    var port: Int
    var pin: String
    var name: String
    var lastUsed: Date

    init(id: UUID = UUID(), host: String, port: Int = 8765, pin: String = "",
         name: String = "", lastUsed: Date = Date()) {
        self.id = id
        self.host = host
        self.port = port
        self.pin = pin
        self.name = name
        self.lastUsed = lastUsed
    }

    var displayName: String {
        name.isEmpty ? "\(hostPort)" : name
    }

    var hostPort: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    var maskedPin: String {
        pin.isEmpty ? "PIN 없음" : "PIN " + String(repeating: "•", count: max(2, pin.count))
    }

    func httpURL(path: String, query: [URLQueryItem] = [], includePin: Bool = true) -> URL? {
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = host
        comps.port = port
        comps.path = path
        var items = query
        if includePin && !pin.isEmpty {
            items.append(URLQueryItem(name: "pin", value: pin))
        }
        comps.queryItems = items.isEmpty ? nil : items
        return comps.url
    }

    /// DuckCast 화면 송출 WebSocket (`/ws?fmt=h264&page=ios-xxxx&pin=...`).
    /// `page` 는 v0.9.0 부터 쓰는 연결 이름표다. 같은 `page` 로 새로 붙으면 PC 가 옛 연결을 정리하고,
    /// 다른 `page`(아이폰·아이패드)는 서로 끊지 않는다(옛 버전은 모르는 값을 그냥 무시한다).
    /// 로그인 쿠키 토큰이 있으면 주소에 `pin=` 을 싣지 않는다.
    func webSocketURL(page: String, token: String? = nil) -> URL? {
        var comps = URLComponents()
        comps.scheme = "ws"
        comps.host = host
        comps.port = port
        comps.path = "/ws"
        var items = [
            URLQueryItem(name: "fmt", value: "h264"),
            URLQueryItem(name: "page", value: page),
        ]
        if token == nil && !pin.isEmpty {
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

    /// QR 문자열이나 손으로 넣은 주소에서 host / port / pin 을 뽑는다.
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
        if comps.scheme?.lowercased() == "https" {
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

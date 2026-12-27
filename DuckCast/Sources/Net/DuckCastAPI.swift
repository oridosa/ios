import Foundation

enum DuckCastAPIError: LocalizedError {
    case badURL
    case pinIncorrect
    case http(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "주소를 만들지 못했어요."
        case .pinIncorrect:
            return "PIN이 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요."
        case .http(let code, let message):
            if code == 401 || code == 403 {
                return "PIN이 필요하거나 맞지 않아요. QR 코드를 다시 찍어 주세요. (\(code))"
            }
            if code == 503 {
                return "PC 덕캐스트에서 '송출 시작'을 눌러 주세요. (\(code))"
            }
            if !message.isEmpty {
                return "\(message) (\(code))"
            }
            return "PC가 응답하지 않아요. (\(code))"
        case .network(let message):
            return "PC에 연결하지 못했어요: \(message)"
        }
    }
}

/// `/pin?pin=` 의 302 리다이렉트(HTML 페이지)를 따라가지 않고 Set-Cookie 만 읽는다.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// DuckCast HTTP API: PIN 로그인(쿠키 토큰), `/state`, POST 명령.
enum DuckCastAPI {
    static let userAgent = "DuckCast-iOS/0.1"

    // MARK: - PIN 로그인
    /// GET `/pin?pin=######` → 302의 `Set-Cookie: duckcast_pin=<token>` 을 뽑는다.
    /// POST 계열(`/windows`, `/rotate` 등)은 서버가 쿠키만 인정하므로 이 토큰이 필요하다.
    static func login(connection: DuckConnection) async throws -> String? {
        guard !connection.pin.isEmpty else { return nil }
        guard let url = connection.httpURL(path: "/pin",
                                           query: [URLQueryItem(name: "pin", value: connection.pin)],
                                           includePin: false) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request, delegate: NoRedirectDelegate())
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if let token = parsePinCookie(http) {
                return token
            }
            if http.statusCode == 429 {
                throw DuckCastAPIError.http(429, "시도가 너무 많아요. 잠시 뒤에 다시 해 주세요.")
            }
            if http.statusCode == 403 {
                throw DuckCastAPIError.pinIncorrect
            }
            if http.statusCode == 302 {
                return nil
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            if text.contains("PIN 이 맞지 않아요") || text.contains("PIN") && text.contains("맞지") {
                throw DuckCastAPIError.pinIncorrect
            }
            throw DuckCastAPIError.http(http.statusCode, "")
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPIError.network(error.localizedDescription)
        }
    }

    static func parsePinCookie(_ response: HTTPURLResponse) -> String? {
        var headers: [String] = []
        for (key, value) in response.allHeaderFields {
            let name = String(describing: key).lowercased()
            if name == "set-cookie" {
                headers.append(String(describing: value))
            }
        }
        for header in headers {
            guard let range = header.range(of: "duckcast_pin=") else { continue }
            let rest = header[range.upperBound...]
            let value = rest.split(separator: ";").first.map(String.init) ?? ""
            if !value.isEmpty {
                return value
            }
        }
        return nil
    }

    // MARK: - 상태
    static func fetchState(connection: DuckConnection, token: String?) async throws -> PCState {
        guard let url = connection.httpURL(path: "/state") else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw DuckCastAPIError.pinIncorrect
            }
            if http.statusCode == 503 {
                throw DuckCastAPIError.http(503, "송출이 멈췄어요.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw DuckCastAPIError.http(http.statusCode, "")
            }
            guard let state = PCState.parse(data) else {
                throw DuckCastAPIError.network("상태를 읽지 못했어요.")
            }
            return state
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPIError.network(error.localizedDescription)
        }
    }

    // MARK: - POST 명령
    static func post(connection: DuckConnection, path: String, form: [String: String],
                     token: String?) async throws -> [String: Any] {
        guard let url = connection.httpURL(path: path) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = formBody(form).data(using: .utf8)

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 401 || http.statusCode == 403 {
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 404 {
                return ["ok": false, "error": "PC 덕캐스트 버전이 낮아 이 기능을 쓸 수 없어요."]
            }
            if http.statusCode == 503 {
                throw DuckCastAPIError.http(503, "송출이 멈췄어요.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw DuckCastAPIError.http(http.statusCode, "")
            }
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return json
            }
            return ["ok": true]
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPIError.network(error.localizedDescription)
        }
    }

    static func formBody(_ form: [String: String]) -> String {
        form.keys.sorted().map { key in
            "\(urlEncode(key))=\(urlEncode(form[key] ?? ""))"
        }.joined(separator: "&")
    }

    static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

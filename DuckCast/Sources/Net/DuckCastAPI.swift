import Foundation
import UIKit

enum DuckCastAPIError: LocalizedError {
    case badURL
    case pinIncorrect
    /// 403 응답 본문의 `error` 필드(full·kicked·wrong_pin 등)로 구분한 거절.
    case denied(String, String)
    case http(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .badURL:
            return "주소를 만들지 못했어요."
        case .pinIncorrect:
            return "PIN이 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요."
        case .denied(let reason, let message):
            switch reason {
            case "full":
                let base = message.isEmpty ? "다른 기기가 이미 보고 있어요." : message
                return "\(base) PC 덕캐스트 앱에서 보는 기기를 정리하거나 잠시 뒤 다시 시도해 주세요."
            case "kicked":
                return "PC에서 이 기기를 내보냈어요. PC에서 PIN을 새로 만든 뒤 QR 코드를 다시 찍어 주세요."
            case "wrong_pin", "pin":
                return "PIN이 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요."
            default:
                if !message.isEmpty {
                    return message
                }
                return "PC가 이 기기를 허락하지 않아요. (403)"
            }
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
    static let appVersion = "0.3.1"

    /// PC v0.10.0 시청자 목록에 `'아이패드 앱'`/`'아이폰 앱'`으로 뜨게 기기 이름을 붙인다.
    /// 예: `DuckCast-iOS/0.3.1 (iPad)`
    static let userAgent: String = {
        let idiom = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        return "DuckCast-iOS/\(appVersion) (\(idiom))"
    }()

    /// `/state` 에 함께 실어 보내는 재생 정보(v0.10.0 자동 화질·HLS).
    struct StateQuery {
        var ct: Double = 0
        var ahead: Double = 0
        var gen: Int = -1
        var vp9: Bool = false
    }

    /// 403·401 본문(JSON)의 `error`·`message` 를 읽는다.
    /// PC 덕캐스트는 `{"error":"full","reason":true,"message":"다른 기기가 이미 보고 있어요."}` 꼴로 답한다.
    static func parseDenied(_ data: Data) -> (reason: String, message: String)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let reason = object["error"] as? String, !reason.isEmpty else { return nil }
        return (reason, object["message"] as? String ?? "")
    }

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
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                let pageText = String(data: data, encoding: .utf8) ?? ""
                if pageText.contains("내보냈") {
                    throw DuckCastAPIError.denied("kicked", "PC에서 내보낸 기기예요.")
                }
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
    static func fetchState(connection: DuckConnection, token: String?,
                           query: StateQuery = StateQuery()) async throws -> PCState {
        // v0.10.0 — `ct`, `ahead`, `gen`, `vp9=0` 을 함께 물어 자동 화질·HLS 가 맞게 돈다.
        let items = [
            URLQueryItem(name: "ct", value: String(format: "%.1f", max(0, query.ct))),
            URLQueryItem(name: "ahead", value: String(format: "%.1f", max(0, query.ahead))),
            URLQueryItem(name: "gen", value: String(query.gen)),
            URLQueryItem(name: "vp9", value: query.vp9 ? "1" : "0"),
        ]
        // 로그인 토큰(쿠키)이 있으면 주소에 pin= 을 싣지 않는다.
        guard let url = connection.httpURL(path: "/state", query: items, includePin: token == nil) else {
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
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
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
        guard let url = connection.httpURL(path: path, includePin: token == nil) else {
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
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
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

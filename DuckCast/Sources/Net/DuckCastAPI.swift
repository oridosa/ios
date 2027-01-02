import Foundation
import UIKit

enum DuckCastAPIError: LocalizedError {
    case badURL
    case pinIncorrect
    /// 403 응답 본문의 `error` 필드(full·kicked·wrong_pin 등)로 구분한 거절.
    case denied(String, String)
    case http(Int, String)
    case network(String)
    /// v0.3.4 · PC v0.10.3 — 밖 주소 문(`/outside/enter`)이 거절했다. `tries` 는 남은 기회(모르면 nil).
    case outsideDenied(String, tries: Int?)
    /// v0.3.4 — 밖 주소가 닫혔거나(410) token 이 만료됐다(401).
    case outsideClosed(String)
    /// v0.3.6 · #803 — 밖 주소의 호스트를 찾지 못했다(DNS). 주소가 닫히면 Cloudflare 가 530 이나 '없는 주소'를 준다.
    case hostNotFound(String)
    /// v0.3.13 · PC v0.10.12 — 지금 PC 판이 낮아 이 기능(현재 주소·프라이버시)을 쓸 수 없다(404).
    case featureNeedsUpdate(String)
    /// v0.3.13 — PC 가 안내 문구만 돌려줬을 때(그대로 보여 준다).
    case message(String)

    var errorDescription: String? {
        switch self {
        case .featureNeedsUpdate(let version):
            return "PC 덕캐스트를 v\(version)로 업데이트하면 쓸 수 있어요"
        case .message(let text):
            return text
        case .badURL:
            return "주소를 만들지 못했어요."
        case .pinIncorrect:
            return "PIN이 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요."
        case .outsideDenied(let message, let tries):
            if let tries = tries {
                if tries <= 0 {
                    return "여러 번 틀려서 밖 주소가 닫혔어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요."
                }
                return "\(message) (남은 기회 \(tries)번)"
            }
            return message
        case .outsideClosed(let message):
            return message.isEmpty
                ? "밖 주소가 닫혔어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요."
                : message
        case .hostNotFound(let message):
            return "주소를 찾지 못했어요. 주소가 닫혔는지 확인해 주세요. (\(message))"
        case .denied(let reason, let message):
            // v0.3.7 · PC v0.10.5 (규격 라) — PC 가 message 에 까닭과 할 일을 적어 내려 주면 그대로 보여 준다.
            switch reason {
            case "full":
                if !message.isEmpty { return message }
                return "다른 기기가 이미 보고 있어요. PC 덕캐스트 앱에서 보는 기기를 정리하거나 잠시 뒤 다시 시도해 주세요."
            case "kicked":
                if !message.isEmpty { return message }
                return "PC에서 이 기기를 내보냈어요. PC에서 PIN을 새로 만든 뒤 QR 코드를 다시 찍어 주세요."
            case "wrong_pin", "pin":
                return "PIN이 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요."
            // v0.3.15 빌드 32 · PC v0.10.15 — 보기만 모드(403 view_only) · 일시정지(423 paused)는 로그아웃·고장이 아니다.
            case "view_only":
                if !message.isEmpty { return message }
                return "지금은 보기만 할 수 있어요. 조종하려면 PC에서 이 기기의 조종을 켜 주세요."
            case "paused":
                if !message.isEmpty { return message }
                return "PC에서 이 기기를 잠시 멈췄어요. 다시 켜 주면 바로 이어져요."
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

/// v0.3.2 · PC v0.10.1 — 8765 화면 서버의 재생목록 API(`/api/playlists`, `/api/playlist`) 오류.
/// PC 가 JSON `error` 로 돌려준 문구(403 앱 아님 · 404 PIN 꺼짐/못 쓰는 PC · 409 목록 바뀜 · 400 잘못된 요청)는
/// 그대로 보여 준다.
enum ScreenPlaylistError: LocalizedError {
    case notConnected
    case tooLarge
    case http(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConnected:
            return "PC 화면에 먼저 연결해 주세요."
        case .tooLarge:
            return "보낸 내용이 너무 커요(8KB 한도). 링크를 조금 줄여 주세요."
        case .http(let code, let message):
            if !message.isEmpty {
                return message
            }
            if code == 401 || code == 403 {
                return "PIN이 필요하거나 맞지 않아요. PC 화면의 QR 코드를 다시 찍어 주세요. (\(code))"
            }
            if code == 404 {
                return "PC에서 재생목록을 쓸 수 없어요. PC 덕캐스트의 PIN을 확인해 주세요. (404)"
            }
            if code == 409 {
                return "그 사이 목록이 바뀌었어요. 다시 보고 눌러 주세요. (409)"
            }
            if code == 503 {
                return "송출이 멈췄어요. PC 덕캐스트에서 [송출 시작]을 눌러 주세요. (503)"
            }
            return "PC가 응답하지 않아요. (\(code))"
        case .network(let message):
            return message.isEmpty ? "PC에 연결하지 못했어요." : "PC에 연결하지 못했어요: \(message)"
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

/// PC v0.10.2 `GET /api/clipboard` 응답(복사한 링크 최근 5개 → v0.3.12 · PC v0.10.10 규격 다: 글·이미지도).
struct ClipboardSnapshot: Equatable {
    var on: Bool = false
    var items: [PCClipItem] = []
    /// v0.3.12 — 규격 다: 최근 5개 글(`preview`·`secret`·`length`). 없으면 빈 배열.
    var texts: [PCClipTextItem] = []
    /// v0.3.12 — 규격 다: 최근 2장 이미지(PNG). 없으면 빈 배열.
    var images: [PCClipImage] = []
}

/// DuckCast HTTP API: PIN 로그인(쿠키 토큰), `/state`, POST 명령.
enum DuckCastAPI {
    /// v0.3.14 빌드 30 — 버전 표시를 `Info.plist`(`CFBundleShortVersionString` = `MARKETING_VERSION`)에서 동적으로 읽는다.
    /// (빌드 29까지 `"0.3.13"` 하드코딩이라 화면 상단 `DuckCast v0.3.13`·User-Agent 가 한 판 뒤처져 보였다.)
    static let appVersion: String = {
        if let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return v
        }
        return "0.3.15"
    }()
    /// v0.3.13 — `현재 주소`·`프라이버시`가 들어간 PC 덕캐스트 판.
    static let currentURLMinVersion = "0.10.12"

    // MARK: - v0.3.8 — 공용 URLSession (요청마다 새 세션을 만들지 않는다)
    /// v0.3.7 까지는 요청마다 `URLSession(configuration: .ephemeral)` 을 새로 만들고 `finishTasksAndInvalidate()` 했다.
    /// 동시에 여러 요청이 겹치면 세션·연결이 제각각 생겼다 정리되며, 네트워크가 흔들린 뒤에는 반쯤 죽은
    /// 연결이 남아 새 요청까지 타임아웃되는 일이 있었다. 이제 앱 전체가 공용 세션 하나를 쓰고,
    /// [새로고침]·[다시 시도] 때 `resetNetworkStack()` 으로 통째로 버리고 새 세션을 만든다(앱 재실행과 같은 상태).
    private static let sessionLock = NSLock()
    private static var sharedURLSession: URLSession?

    private static func makeSharedSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.waitsForConnectivity = false
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 30
        return URLSession(configuration: config)
    }

    static var sharedSession: URLSession {
        sessionLock.lock()
        defer { sessionLock.unlock() }
        if let session = sharedURLSession { return session }
        let session = makeSharedSession()
        sharedURLSession = session
        return session
    }

    /// v0.3.8 — 남아 있는 공용 세션·연결·캐시를 모두 버리고 다음 요청 때 새 세션을 만든다.
    static func resetNetworkStack() {
        sessionLock.lock()
        let old = sharedURLSession
        sharedURLSession = nil
        sessionLock.unlock()
        old?.invalidateAndCancel()
    }

    /// v0.3.8 — URLError 는 그대로 던져 `DuckCastSession.describe` 가 까닭별 안내 문구로 바꾸게 한다.
    /// (예전에는 `DuckCastAPIError.network(error.localizedDescription)` 로 싸서 "요청 시간이 초과되었습니다." 같은
    ///  시스템 문구가 그대로 화면에 떴다.)
    static func networkError(_ error: Error) -> Error {
        if error is URLError || error is CancellationError { return error }
        return DuckCastAPIError.network(error.localizedDescription)
    }

    /// v0.3.8 — 재생목록·클립보드 요청이 실패했을 때 보여 줄 짧은 까닭(시스템 문구 "요청 시간이 초과되었습니다." 대신).
    static func shortNetworkMessage(_ error: Error) -> String {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut:
                return "시간 초과"
            case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                return "PC에 연결하지 못했어요"
            case .notConnectedToInternet, .networkConnectionLost:
                return "와이파이가 끊겼어요"
            case .cancelled:
                return ""
            default:
                return urlError.localizedDescription
            }
        }
        if error is CancellationError { return "" }
        return error.localizedDescription
    }

    /// v0.3.7 · PC v0.10.5 (규격 나) — 앱을 설치할 때 한 번 만든 임의의 영문·숫자 24자리.
    /// 기기 고유번호·IDFV 는 쓰지 않는다. 모든 요청(`/ws`·`/outside/enter`·`/state`·POST 전부)에
    /// `X-DuckCast-Device` 머리말로 붙여 PC 가 같은 기기의 자리를 하나로 합치게 한다.
    static let deviceHeaderName = "X-DuckCast-Device"
    private static let deviceTokenKey = "duckcast.deviceToken"
    static let deviceToken: String = {
        if let saved = UserDefaults.standard.string(forKey: deviceTokenKey), isValidDeviceToken(saved) {
            return saved
        }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let token = String((0..<24).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] })
        UserDefaults.standard.set(token, forKey: deviceTokenKey)
        return token
    }()

    /// 영문·숫자만으로 16~64자 — PC 가 받는 `X-DuckCast-Device` 규격.
    static func isValidDeviceToken(_ text: String) -> Bool {
        guard (16...64).contains(text.count) else { return false }
        return text.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 90)
                || (scalar.value >= 97 && scalar.value <= 122)
        }
    }

    /// 요청 하나에 공통으로 붙이는 머리말(User-Agent·X-DuckCast-Device).
    static func applyCommonHeaders(to request: inout URLRequest) {
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(deviceToken, forHTTPHeaderField: deviceHeaderName)
    }


    /// PC v0.10.0 시청자 목록에 `'아이패드 앱'`/`'아이폰 앱'`으로 뜨게 기기 이름을 붙인다.
    /// 예: `DuckCast-iOS/0.3.7 (iPad)`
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

    /// 403·401·409 본문(JSON)의 `error`·`message` 를 읽는다.
    /// PC 덕캐스트는 `{"error":"full","message":"지금 2대(아이폰 앱, TV)가 보고 있어서 자리가 없어요. …"}` 꼴로 답한다.
    /// v0.3.7 · PC v0.10.5 — `error` 없이 `message` 만 오는 경우도 받는다.
    static func parseDenied(_ data: Data) -> (reason: String, message: String)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let reason = object["error"] as? String ?? ""
        let message = object["message"] as? String ?? ""
        if reason.isEmpty && message.isEmpty { return nil }
        return (reason, message)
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
        DuckCastAPI.applyCommonHeaders(to: &request)

        // v0.3.8 — 요청마다 새 URLSession 을 만들지 않고 공용 세션을 쓴다(리다이렉트 무시 대리자는 이 작업에만 붙인다).
        let session = DuckCastAPI.sharedSession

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
                    // v0.3.7 빌드 13 · 클로드 #827 — 글자를 비워 두면 errorDescription 의 긴 안내
                    // ("PC에서 이 기기를 내보냈어요. PC에서 PIN을 새로 만든 뒤 QR 코드를 다시 찍어 주세요.")가 뜬다.
                    throw DuckCastAPIError.denied("kicked", "")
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
            throw DuckCastAPI.networkError(error)
        }
    }

    // MARK: - 밖 주소(PC v0.10.3 · #781 · #787)

    /// `POST /outside/enter` — 8자 일회용 코드 + 화면 PIN 을 token 으로 바꾼다.
    /// 요청 JSON `{"code","pin","key","name"}` (key 는 `/control-mode` 에 쓰는 그 열쇠).
    /// 200 `{"ok","token","left","most"}` · 403 `tries` · 409 자리 없음 · 410 닫힘 · 503 송출/PIN 꺼짐.
    struct OutsideEnterResult {
        let token: String
        let left: Int
        let most: Int
    }

    static func outsideEnter(connection: DuckConnection) async throws -> OutsideEnterResult {
        guard let url = connection.httpURL(path: "/outside/enter", includePin: false) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 12
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        DuckCastAPI.applyCommonHeaders(to: &request)
        let body: [String: Any] = [
            "code": connection.code,
            "pin": connection.pin,
            "key": ControlAuth.shared.keyHex,
            "name": ControlAuth.shared.deviceName,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            // v0.3.7 · PC v0.10.5 (규격 라) — 자리가 꽉 찼을 때(409) PC 가 `message` 에 까닭·할 일을 적어 준다.
            // `message` 가 있으면 그걸 그대로, 없으면 `error`(코드·PIN 안내)를 쓴다.
            let errorText = json?["error"] as? String ?? ""
            let messageText = json?["message"] as? String ?? ""
            let message = messageText.isEmpty ? errorText : messageText
            let tries: Int?
            if let number = json?["tries"] as? NSNumber {
                tries = number.intValue
            } else if let text = json?["tries"] as? String {
                tries = Int(text)
            } else {
                tries = nil
            }
            if http.statusCode == 200, let token = json?["token"] as? String, !token.isEmpty {
                let left = (json?["left"] as? NSNumber)?.intValue ?? 0
                let most = (json?["most"] as? NSNumber)?.intValue ?? 0
                return OutsideEnterResult(token: token, left: left, most: most)
            }
            switch http.statusCode {
            case 403:
                throw DuckCastAPIError.outsideDenied(message.isEmpty ? "코드나 PIN이 맞지 않아요." : message, tries: tries)
            case 409:
                throw DuckCastAPIError.outsideDenied(message.isEmpty ? "지금 보고 있는 기기가 있어 자리가 없어요." : message, tries: nil)
            case 410:
                throw DuckCastAPIError.outsideClosed(message.isEmpty ? "닫힌 주소예요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요." : message)
            case 503:
                throw DuckCastAPIError.outsideDenied(message.isEmpty ? "PC에서 송출이나 PIN이 꺼져 있어요." : message, tries: nil)
            default:
                throw DuckCastAPIError.http(http.statusCode, message)
            }
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            if DuckCastAPI.isHostNotFound(error) {
                throw DuckCastAPIError.hostNotFound(error.localizedDescription)
            }
            throw DuckCastAPI.networkError(error)
        }
    }

    /// v0.3.6 · #803 — 밖 주소의 호스트를 찾지 못했다(DNS). 터널이 닫혀 주소가 사라졌을 때 530 과 함께 온다.
    static func isHostNotFound(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .cannotFindHost, .dnsLookupFailed:
            return true
        default:
            return false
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
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 410 {
                throw DuckCastAPIError.http(410, "주소가 닫혔어요.")
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.pinIncorrect
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.pinIncorrect
            }
            // v0.3.7 · PC v0.10.5 (규격 라) — 밖 주소에서 자리가 꽉 찼을 때는 409 `{"error":"full","message":"…"}`.
            if http.statusCode == 409 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "full" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("full", "")
            }
            // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지 중에는 `/state` 가 200 에 `paused: true` 로 오는 게 규격이다.
            // 423 이 오더라도 실패·로그아웃으로 보지 않고 "일시정지 상태"로 읽는다(소켓·폴링을 그대로 두고 재개를 기다린다).
            if http.statusCode == 423 {
                var paused = PCState()
                paused.paused = true
                return paused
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
            if DuckCastAPI.isHostNotFound(error) {
                throw DuckCastAPIError.hostNotFound(error.localizedDescription)
            }
            throw DuckCastAPI.networkError(error)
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
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = formBody(form).data(using: .utf8)

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 410 {
                throw DuckCastAPIError.http(410, "주소가 닫혔어요.")
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.http(401, "PIN이 필요합니다.")
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 409 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "full" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("full", "")
            }
            if http.statusCode == 404 {
                return ["ok": false, "error": "PC 덕캐스트 버전이 낮아 이 기능을 쓸 수 없어요."]
            }
            // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지(423 paused) · 보기만(403 view_only)을 짧은 안내 글로 바꾼다.
            if http.statusCode == 423 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "paused" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("paused", "")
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
            throw DuckCastAPI.networkError(error)
        }
    }

    /// v0.3.7 · PC v0.10.5 (규격 다) — `POST /leave`: [연결 끊기]나 다른 주소로 옮길 때 이 기기의 자리를 바로 비운다.
    /// 답은 `{"ok":true}` 이고, 실패해도 조용히 무시한다(fire-and-forget).
    static func leave(connection: DuckConnection, token: String?) async {
        _ = try? await post(connection: connection, path: "/leave", form: [:], token: token)
    }

    // MARK: - 재생목록 (PC v0.10.1 · 8765 화면 서버, 화면 PIN 쿠키만)

    /// PC v0.10.1 `GET /api/playlists?name=이름` — 8766 파일 서버(8자리 파일 PIN) 없이
    /// 화면 PIN 쿠키(`duckcast_pin`)만으로 재생목록을 본다. 응답 모양은 8766 `/files/api/playlists` 와 같다.
    /// 오류: 403 앱 아님 · 404 PIN 꺼짐/못 쓰는 PC · 409 목록 바뀜 → JSON `error` 를 그대로 보여 준다.
    static func screenPlaylists(connection: DuckConnection, token: String?, name: String) async throws -> PlaylistShow {
        var query: [URLQueryItem] = []
        if !name.isEmpty { query.append(URLQueryItem(name: "name", value: name)) }
        guard let url = connection.httpURL(path: "/api/playlists", query: query, includePin: token == nil) else {
            throw ScreenPlaylistError.notConnected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ScreenPlaylistError.network("응답이 없어요.")
            }
            return try decodeScreenPlaylist(data, http)
        } catch let error as ScreenPlaylistError {
            throw error
        } catch {
            throw ScreenPlaylistError.network(DuckCastAPI.shortNetworkMessage(error))
        }
    }

    /// PC v0.10.1 `POST /api/playlist` (본문 JSON, 8KB 이내) — `do`·`mark`·응답은 8766 `/files/api/playlist` 와 같다.
    /// `do`: create·add·remove·move·play·next·prev.
    static func screenPlaylistAct(connection: DuckConnection, token: String?, body: [String: Any]) async throws -> PlaylistShow {
        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            throw ScreenPlaylistError.http(400, "보낸 내용을 읽지 못했어요.")
        }
        // PC `do_POST` 의 `/api/playlist` 본문 한도는 8192바이트다(넘으면 413).
        guard payload.count <= 8192 else {
            throw ScreenPlaylistError.tooLarge
        }
        guard let url = connection.httpURL(path: "/api/playlist", includePin: false) else {
            throw ScreenPlaylistError.notConnected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = payload

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ScreenPlaylistError.network("응답이 없어요.")
            }
            return try decodeScreenPlaylist(data, http)
        } catch let error as ScreenPlaylistError {
            throw error
        } catch {
            throw ScreenPlaylistError.network(DuckCastAPI.shortNetworkMessage(error))
        }
    }

    // MARK: - 클립보드 (PC v0.10.2 · 8765 화면 서버, 화면 PIN 쿠키만)

    /// PC v0.10.2 `GET /api/clipboard` — PC 에서 복사한 링크 최근 5개(30분 뒤 사라짐).
    /// 응답 `{"ok":true,"on":true,"items":[{"id","url","host","title","age"}]}`.
    /// 오류(404 이 PC 에서는 볼 수 없음 등)는 JSON `error` 를 그대로 담아 던진다.
    static func clipboard(connection: DuckConnection, token: String?) async throws -> ClipboardSnapshot {
        guard let url = connection.httpURL(path: "/api/clipboard", includePin: token == nil) else {
            throw ScreenPlaylistError.notConnected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ScreenPlaylistError.network("응답이 없어요.")
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (200..<300).contains(http.statusCode), let json = json, json["ok"] as? Bool != false {
                return ClipboardSnapshot(on: json["on"] as? Bool ?? false,
                                         items: PCClipItem.list(from: json),
                                         texts: PCClipTextItem.list(from: json),
                                         images: PCClipImage.list(from: json))
            }
            var message = ""
            if let json = json, let error = json["error"] as? String {
                message = error
            } else if let text = String(data: data, encoding: .utf8) {
                message = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if message.count > 300 { message = String(message.prefix(300)) }
            }
            throw ScreenPlaylistError.http(http.statusCode, message)
        } catch let error as ScreenPlaylistError {
            throw error
        } catch {
            throw ScreenPlaylistError.network(DuckCastAPI.shortNetworkMessage(error))
        }
    }

    /// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 글 하나의 전체 글: `GET /api/clipboard/text?id=..`
    /// 응답 `{"ok":true,"text":".."}` (2만 자까지).
    static func clipText(connection: DuckConnection, token: String?, id: String) async throws -> String {
        guard let url = connection.httpURL(path: "/api/clipboard/text", query: [URLQueryItem(name: "id", value: id)],
                                            includePin: token == nil) else {
            throw ScreenPlaylistError.notConnected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        let session = DuckCastAPI.sharedSession
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ScreenPlaylistError.network("응답이 없어요.")
            }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            if (200..<300).contains(http.statusCode), let json = json, let text = json["text"] as? String {
                return text
            }
            let message = (json?["error"] as? String) ?? "글을 받아오지 못했어요."
            throw ScreenPlaylistError.http(http.statusCode, message)
        } catch let error as ScreenPlaylistError {
            throw error
        } catch {
            throw ScreenPlaylistError.network(DuckCastAPI.shortNetworkMessage(error))
        }
    }

    /// v0.3.12 · PC v0.10.10 (클로드 #867 규격 다) — 이미지: `GET /api/clipboard/image?id=..&w=320`
    /// (`w` 를 안 주면 원본). 응답은 PNG 데이터.
    static func clipImage(connection: DuckConnection, token: String?, id: String, width: Int?) async throws -> Data {
        var query = [URLQueryItem(name: "id", value: id)]
        if let width = width, width > 0 {
            query.append(URLQueryItem(name: "w", value: String(width)))
        }
        guard let url = connection.httpURL(path: "/api/clipboard/image", query: query,
                                            includePin: token == nil) else {
            throw ScreenPlaylistError.notConnected
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        let session = DuckCastAPI.sharedSession
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw ScreenPlaylistError.network("응답이 없어요.")
            }
            guard (200..<300).contains(http.statusCode), !data.isEmpty else {
                throw ScreenPlaylistError.http(http.statusCode, "이미지를 받지 못했어요.")
            }
            return data
        } catch let error as ScreenPlaylistError {
            throw error
        } catch {
            throw ScreenPlaylistError.network(DuckCastAPI.shortNetworkMessage(error))
        }
    }

    /// 8765 재생목록 응답(JSON) → PlaylistShow. 실패면 PC 가 준 `error` 문구를 그대로 담아 던진다.
    private static func decodeScreenPlaylist(_ data: Data, _ http: HTTPURLResponse) throws -> PlaylistShow {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if (200..<300).contains(http.statusCode), let json = json, json["ok"] as? Bool != false {
            return PlaylistShow.parse(json)
        }
        var message = ""
        if let json = json, let error = json["error"] as? String {
            message = error
        } else if let text = String(data: data, encoding: .utf8) {
            message = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if message.count > 300 { message = String(message.prefix(300)) }
        }
        throw ScreenPlaylistError.http(http.statusCode, message)
    }

    // MARK: - 현재 주소 · 프라이버시 (PC v0.10.12, v0.3.13)

    /// `GET /api/current_url` 응답 — PC 브라우저의 지금 주소(PC v0.10.12 · 셋톡 #883 확정 규격 가).
    /// 성공: `{"ok":true,"url":"https://..","title":"..","browser":"크롬","video":true,"secret":false}`
    /// 실패(HTTP 200): `{"ok":false,"reason":"no_browser","error":"사람에게 보일 글"}` → `error` 를 그대로 보여 준다.
    struct CurrentURLResult {
        let url: String
        let title: String
        let browser: String
        let video: Bool
        /// `secret == true` 면 로그인 열쇠가 든 주소일 수 있어 원문을 그대로 보여 주지 않는다.
        let secret: Bool
    }

    /// v0.3.13 · PC v0.10.12 — `GET /api/current_url`: PC 에서 보고 있는 브라우저의 현재 주소를 읽는다.
    /// 404 면 `.featureNeedsUpdate("0.10.12")` → “PC 덕캐스트를 v0.10.12로 업데이트하면 쓸 수 있어요”.
    static func currentURL(connection: DuckConnection, token: String?) async throws -> CurrentURLResult {
        guard let url = connection.httpURL(path: "/api/current_url", includePin: token == nil) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 404 {
                throw DuckCastAPIError.featureNeedsUpdate(currentURLMinVersion)
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.http(401, "PIN이 필요합니다.")
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 423 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "paused" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("paused", "")
            }
            if http.statusCode == 503 {
                throw DuckCastAPIError.http(503, "송출이 멈췄어요.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw DuckCastAPIError.http(http.statusCode, "")
            }
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                if let ok = json["ok"] as? Bool, !ok {
                    // 확정 규격 가 — HTTP 200 이어도 `ok == false` 면 `error` 를 그대로 사람에게 보여 준다.
                    let text = (json["error"] as? String) ?? (json["message"] as? String)
                        ?? (json["note"] as? String) ?? ""
                    throw DuckCastAPIError.message(text.isEmpty ? "PC 브라우저의 현재 주소를 읽지 못했어요." : text)
                }
                let urlText = (json["url"] as? String) ?? (json["current_url"] as? String)
                    ?? (json["address"] as? String) ?? (json["link"] as? String) ?? ""
                let cleaned = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
                let title = (json["title"] as? String) ?? ""
                let browser = (json["browser"] as? String) ?? ""
                let video = (json["video"] as? Bool) ?? false
                let secret = (json["secret"] as? Bool) ?? false
                let note = (json["note"] as? String) ?? ""
                if cleaned.isEmpty {
                    let text = (json["error"] as? String) ?? ""
                    throw DuckCastAPIError.message(text.isEmpty ? (note.isEmpty ? "PC 브라우저의 현재 주소를 읽지 못했어요." : note) : text)
                }
                return CurrentURLResult(url: cleaned, title: title, browser: browser, video: video, secret: secret)
            }
            let text = (String(data: data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = text.lowercased()
            if (lower.hasPrefix("http://") || lower.hasPrefix("https://")) && !text.contains("\n") {
                return CurrentURLResult(url: text, title: "", browser: "", video: false, secret: false)
            }
            throw DuckCastAPIError.message(text.isEmpty ? "PC 브라우저의 현재 주소를 읽지 못했어요." : String(text.prefix(200)))
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPI.networkError(error)
        }
    }

    /// v0.3.13 · PC v0.10.12 — `POST /privacy` (`on=1` / `on=0`): PC 모니터 프라이버시 검은 가림막을 켜고 끈다.
    /// (기존 모니터 밝기 `/bright` 와 별개 독립 기능.) PC 가 아직 v0.10.11 이라 404 면 `.featureNeedsUpdate("0.10.12")`.
    static func privacy(connection: DuckConnection, token: String?, on: Bool) async throws -> [String: Any] {
        guard let url = connection.httpURL(path: "/privacy", includePin: token == nil) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = "on=\(on ? "1" : "0")".data(using: .utf8)

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 404 {
                throw DuckCastAPIError.featureNeedsUpdate(currentURLMinVersion)
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.http(401, "PIN이 필요합니다.")
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 409 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "full" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("full", "")
            }
            if http.statusCode == 423 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "paused" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("paused", "")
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
            return ["ok": true, "privacy": on]
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPI.networkError(error)
        }
    }

    /// v0.3.13 빌드 25 · PC v0.10.12 — `POST /api/shutdown`: 송출을 중지하고 PC를 종료한다.
    /// - `cancel: false` → `confirm=1`: 10초 세기 시작(`{"ok": true, "left": 10}`).
    /// - `cancel: true` → `cancel=1`: 세는 중 취소(`{"ok": true, "left": 0}` · 이미 끄는 중이면 `{"ok": false, "reason": "late", …}`).
    /// 404 면 `.featureNeedsUpdate("0.10.12")`, 성공이면 PC 가 준 JSON 을 돌려준다.
    static func shutdown(connection: DuckConnection, token: String?, cancel: Bool = false) async throws -> [String: Any] {
        guard let url = connection.httpURL(path: "/api/shutdown", includePin: token == nil) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        // 응답은 바로 오고 PC 가 10초를 세는 동안 연결을 유지한다.
        request.timeoutInterval = 12
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        request.httpBody = (cancel ? "cancel=1" : "confirm=1").data(using: .utf8)

        let session = DuckCastAPI.sharedSession

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 404 {
                throw DuckCastAPIError.featureNeedsUpdate(currentURLMinVersion)
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.http(401, "PIN이 필요합니다.")
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 409 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "full" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("full", "")
            }
            if http.statusCode == 423 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "paused" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("paused", "")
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
            throw DuckCastAPI.networkError(error)
        }
    }

    // MARK: - 한 줄 대화 (PC v0.10.13 · 클로드 #894/#895 · v0.3.14 빌드 27)

    static let chatMinVersion = "0.10.13"

    /// 한 줄 대화 한 번의 답 — `{"ok":true,"room":"a1b2","n":12,"items":[{n,from,name,text,at}]}`.
    /// 실패면 `ok == false` 와 `reason`(`too_long`·`empty`·`too_fast`·`closed`)·`error`.
    struct ChatResult {
        let ok: Bool
        let room: String
        let n: Int
        let items: [PCChatItem]
        let reason: String
        let error: String
    }

    private static func chatResult(_ json: [String: Any]) -> ChatResult {
        let ok = json["ok"] as? Bool ?? true
        let room = json["room"] as? String ?? ""
        let n = (json["n"] as? NSNumber)?.intValue ?? 0
        var items = PCChatItem.list(from: json)
        // `POST /api/chat` 답이 방금 넣은 한 줄(`item`)만 줄 때도 받아 준다.
        if items.isEmpty, let row = json["item"] as? [String: Any] {
            items = PCChatItem.list(from: ["items": [row]])
        }
        let reason = json["reason"] as? String ?? ""
        let error = (json["error"] as? String) ?? (json["message"] as? String) ?? ""
        return ChatResult(ok: ok, room: room, n: n, items: items, reason: reason, error: error)
    }

    /// `GET /api/chat?since=N` — `since` 다음의 한 줄들. 1초마다 폴링한다(외부 연결이 열려 있는 동안만).
    static func chat(connection: DuckConnection, token: String?, since: Int) async throws -> ChatResult {
        let query = [URLQueryItem(name: "since", value: String(max(0, since)))]
        guard let url = connection.httpURL(path: "/api/chat", query: query, includePin: token == nil) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 6
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        return try await chatPerform(request, connection: connection)
    }

    /// `POST /api/chat {"text","id"}` — 같은 `id` 로 다시 보내면 PC 가 한 번만 받는다.
    static func sendChat(connection: DuckConnection, token: String?, text: String, id: String) async throws -> ChatResult {
        guard let url = connection.httpURL(path: "/api/chat", includePin: token == nil) else {
            throw DuckCastAPIError.badURL
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 8
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        DuckCastAPI.applyCommonHeaders(to: &request)
        if let token = token, !token.isEmpty {
            request.setValue("duckcast_pin=\(token)", forHTTPHeaderField: "Cookie")
        }
        let body: [String: Any] = ["text": text, "id": id]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return try await chatPerform(request, connection: connection)
    }

    private static func chatPerform(_ request: URLRequest, connection: DuckConnection) async throws -> ChatResult {
        let session = DuckCastAPI.sharedSession
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw DuckCastAPIError.network("응답이 없어요.")
            }
            if http.statusCode == 404 {
                throw DuckCastAPIError.featureNeedsUpdate(chatMinVersion)
            }
            if http.statusCode == 401 {
                if connection.isOutside {
                    throw DuckCastAPIError.outsideClosed("밖 주소가 만료됐어요. PC에서 새 주소를 열어 QR을 다시 찍어 주세요.")
                }
                throw DuckCastAPIError.http(401, "PIN이 필요합니다.")
            }
            if http.statusCode == 403 {
                if let denied = parseDenied(data), denied.reason != "pin" {
                    throw DuckCastAPIError.denied(denied.reason, denied.message)
                }
                throw DuckCastAPIError.http(http.statusCode, "PIN이 필요합니다.")
            }
            if http.statusCode == 409 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "full" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("full", "")
            }
            // v0.3.15 빌드 32 · PC v0.10.15 — 일시정지 중 한 줄 대화는 423 paused 로 막힌다.
            if http.statusCode == 423 {
                if let denied = parseDenied(data) {
                    throw DuckCastAPIError.denied(denied.reason.isEmpty ? "paused" : denied.reason, denied.message)
                }
                throw DuckCastAPIError.denied("paused", "")
            }
            if http.statusCode == 503 {
                throw DuckCastAPIError.http(503, "송출이 멈췄어요.")
            }
            guard (200..<300).contains(http.statusCode) else {
                throw DuckCastAPIError.http(http.statusCode, "")
            }
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return chatResult(json)
            }
            return ChatResult(ok: false, room: "", n: 0, items: [], reason: "", error: "한 줄 대화 응답을 읽지 못했어요.")
        } catch let error as DuckCastAPIError {
            throw error
        } catch {
            throw DuckCastAPI.networkError(error)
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

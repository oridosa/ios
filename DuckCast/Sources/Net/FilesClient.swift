import Foundation
import CryptoKit
import Security
import UIKit

/// PC 덕캐스트 파일 주고받기 QR: `https://<IP>:<port>/#pin=<8자리>&fp=<인증서 지문 43자>`
struct FileConnection: Equatable {
    var host: String
    var port: Int = 8766
    var pin: String
    /// SHA-256(DER) 의 base64url 43자. QR 에 없으면 빈 문자열(처음 본 인증서를 고정).
    var seal: String

    var hostPort: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    static func parseQR(_ rawInput: String) -> FileConnection? {
        let raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: raw),
              comps.scheme?.lowercased() == "https",
              let host = comps.host, !host.isEmpty else { return nil }
        let port = comps.port ?? 8766
        guard port > 0 && port <= 65535 else { return nil }
        var pin = ""
        var seal = ""
        let fragment = comps.fragment ?? ""
        for part in fragment.split(separator: "&") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            let key = kv[0].lowercased()
            if key == "pin" { pin = kv[1] }
            if key == "fp" { seal = kv[1] }
        }
        let digits = String(pin.filter { $0.isNumber }.prefix(8))
        guard digits.count == 8 else { return nil }
        let cleaned = seal.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return FileConnection(host: host, port: port, pin: digits,
                              seal: cleaned.count == 43 ? cleaned : "")
    }
}

enum FileSeal {
    /// 인증서 DER 의 SHA-256 → base64url(패딩 없음) 43자. PC `filecert.seal()` 과 같은 값.
    static func of(_ certificate: SecCertificate) -> String {
        let der = SecCertificateCopyData(certificate) as Data
        let digest = SHA256.hash(data: der)
        return base64URL(Data(digest))
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// https 파일 서버의 자체 서명 인증서를 지문 고정으로 받아들인다.
/// - 지문이 있으면(QR 의 fp) 그 값과 똑같을 때만 통과.
/// - 지문이 없으면 처음 한 번 본 인증서를 이 기기에 고정(TOFU)하고 다음부터 견준다.
final class PinnedTrustDelegate: NSObject, URLSessionDelegate {
    private let storeKey: String
    private let lock = NSLock()
    private var expectedSeal: String

    init(expectedSeal: String, storeKey: String) {
        self.storeKey = storeKey
        let stored = UserDefaults.standard.string(forKey: storeKey) ?? ""
        self.expectedSeal = expectedSeal.isEmpty ? stored : expectedSeal
        super.init()
        if !expectedSeal.isEmpty && expectedSeal != stored {
            UserDefaults.standard.set(expectedSeal, forKey: storeKey)
        }
    }

    /// 지금 고정된 지문(받아들인 인증서). 아직 연결 전이면 빈 문자열/저장값.
    var currentSeal: String {
        lock.lock()
        defer { lock.unlock() }
        return expectedSeal
    }

    func remember(_ seal: String) {
        guard !seal.isEmpty else { return }
        lock.lock()
        expectedSeal = seal
        lock.unlock()
        UserDefaults.standard.set(seal, forKey: storeKey)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let chain = (SecTrustCopyCertificateChain(trust) as? [SecCertificate]) ?? []
        guard let certificate = chain.first else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        let presented = FileSeal.of(certificate)
        lock.lock()
        let wanted = expectedSeal
        if wanted.isEmpty {
            expectedSeal = presented
            lock.unlock()
            UserDefaults.standard.set(presented, forKey: storeKey)
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else if wanted == presented {
            lock.unlock()
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            lock.unlock()
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

enum FilesClientError: LocalizedError {
    case noServer
    case unauthorized(String)
    case seat(String)
    case kicked(String)
    case conflict(String)
    case server(Int, String)
    case trustMismatch
    case network(String)

    var errorDescription: String? {
        switch self {
        case .noServer:
            return "PC 파일 서버 주소를 몰라요. 화면에 연결한 뒤 다시 해 주세요."
        case .unauthorized(let message):
            return message.isEmpty ? "파일 PIN을 다시 넣어 주세요." : message
        case .seat(let message):
            return message
        case .kicked(let message):
            return message
        case .conflict(let message):
            return message
        case .server(let code, let message):
            if !message.isEmpty { return message }
            return "PC 파일 서버가 응답하지 않아요. (\(code))"
        case .trustMismatch:
            return "PC 인증서가 전에 고정한 것과 달라요. PC 덕캐스트의 파일 QR을 다시 찍어 주세요."
        case .network(let message):
            return message
        }
    }
}

final class FilesClient {
    private(set) var host = ""
    private(set) var port = 8766
    private(set) var pin = ""
    private(set) var token: String?
    private var trust: PinnedTrustDelegate?

    private let meAccount = "files-me"

    var isConfigured: Bool { !host.isEmpty }

    var currentSeal: String { trust?.currentSeal ?? "" }

    private var tokenAccount: String { "files-token-\(host):\(port)" }
    private var sealStoreKey: String { "duckcast.files.seal.\(host):\(port)" }

    /// 서버 주소를 정하고, 저장해 둔 로그인 토큰이 있으면 불러온다.
    func configure(host: String, port: Int, seal: String) {
        let changed = host != self.host || port != self.port
        self.host = host
        self.port = port
        if changed || trust == nil {
            trust = PinnedTrustDelegate(expectedSeal: seal, storeKey: sealStoreKey)
            token = KeychainStore.string(account: tokenAccount)
        } else if !seal.isEmpty {
            trust?.remember(seal)
        }
    }

    func hasToken(_ candidate: String? = nil) -> Bool {
        let value = candidate ?? token
        return !(value ?? "").isEmpty
    }

    /// 키체인에 저장된 로그인 토큰을 다시 읽는다(다른 화면에서 로그인했을 때).
    func reloadStoredToken() {
        guard !host.isEmpty else { return }
        token = KeychainStore.string(account: tokenAccount)
    }

    func adoptToken(_ value: String?) {
        token = value
        if let value = value, !value.isEmpty {
            KeychainStore.set(value, account: tokenAccount)
        } else {
            KeychainStore.delete(account: tokenAccount)
        }
    }

    private var hostPort: String {
        host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
    }

    private func url(path: String, query: [URLQueryItem] = []) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.port = port
        comps.path = path
        comps.queryItems = query.isEmpty ? nil : query
        return comps.url
    }

    private var meValue: String? {
        get { UserDefaults.standard.string(forKey: meAccount) }
        set { UserDefaults.standard.set(newValue, forKey: meAccount) }
    }

    private func cookieHeader(includeMe: Bool = true) -> String? {
        var parts: [String] = []
        if let token = token, !token.isEmpty {
            parts.append("__Host-duckcast_files=\(token)")
        }
        if includeMe, let me = meValue, !me.isEmpty {
            parts.append("__Host-duckcast_me=\(me)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: "; ")
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 0
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    private func send(_ request: URLRequest, timeout: TimeInterval = 20) async throws -> (Data, HTTPURLResponse) {
        guard trust != nil, !host.isEmpty else { throw FilesClientError.noServer }
        var outgoing = request
        outgoing.timeoutInterval = timeout
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: outgoing)
            guard let http = response as? HTTPURLResponse else {
                throw FilesClientError.network("PC 파일 서버의 응답이 없어요.")
            }
            return (data, http)
        } catch let error as FilesClientError {
            throw error
        } catch let error as URLError {
            if error.code == .serverCertificateUntrusted || error.code == .cancelled
                || error.code == .serverCertificateHasBadDate || error.code == .serverCertificateHasUnknownRoot {
                throw FilesClientError.trustMismatch
            }
            switch error.code {
            case .cannotConnectToHost, .cannotFindHost:
                throw FilesClientError.network("PC 파일 서버에 연결하지 못했어요. PC에서 [파일 주고받기]를 켰는지 확인해 주세요.")
            case .timedOut:
                throw FilesClientError.network("PC 파일 서버의 응답이 없어요.")
            case .notConnectedToInternet, .networkConnectionLost:
                throw FilesClientError.network("와이파이가 끊겼어요.")
            default:
                throw FilesClientError.network("파일 연결 오류: \(error.localizedDescription)")
            }
        }
    }

    private func decode(_ data: Data, response: HTTPURLResponse) throws -> [String: Any] {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if (200..<300).contains(response.statusCode) {
            return json
        }
        let message = json["error"] as? String ?? ""
        if json["kicked"] as? Bool == true { throw FilesClientError.kicked(message.isEmpty ? "PC에서 내보낸 기기예요." : message) }
        if response.statusCode == 401 || json["pin"] as? Bool == true {
            throw FilesClientError.unauthorized(message)
        }
        if json["seat"] as? Bool == true {
            throw FilesClientError.seat(message.isEmpty ? "다른 기기가 파일을 주고받는 중이에요." : message)
        }
        if response.statusCode == 409 { throw FilesClientError.conflict(message.isEmpty ? "그 사이 목록이 바뀌었어요." : message) }
        throw FilesClientError.server(response.statusCode, message)
    }

    private func defaults(_ method: String, path: String, query: [URLQueryItem] = []) -> URLRequest? {
        guard let url = url(path: path, query: query) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(DuckCastAPI.userAgent, forHTTPHeaderField: "User-Agent")
        if let cookie = cookieHeader() {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if method == "POST" {
            request.setValue("files", forHTTPHeaderField: "X-DuckCast")
        }
        return request
    }

    private func postJSON(_ path: String, _ body: [String: Any], timeout: TimeInterval = 15) async throws -> (Data, HTTPURLResponse) {
        guard var request = defaults("POST", path: path) else { throw FilesClientError.noServer }
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return try await send(request, timeout: timeout)
    }

    static func parseSetCookies(_ response: HTTPURLResponse) -> [String: String] {
        var found: [String: String] = [:]
        for (key, value) in response.allHeaderFields {
            guard String(describing: key).lowercased() == "set-cookie" else { continue }
            let text = String(describing: value)
            for piece in text.components(separatedBy: ", ") {
                let first = piece.split(separator: ";").first.map(String.init) ?? ""
                let kv = first.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                let name = kv[0].trimmingCharacters(in: .whitespaces)
                let cookieValue = kv[1].trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { found[name] = cookieValue }
            }
        }
        return found
    }

    // MARK: - 로그인

    /// 8자리 파일 PIN 으로 로그인하고 세션 토큰을 저장한다.
    func login(pin: String) async throws {
        self.pin = pin
        guard var request = defaults("POST", path: "/files/login") else { throw FilesClientError.noServer }
        // 로그인은 토큰 대신 이 기기 이름표(me)만 보낸다.
        if let me = meValue, !me.isEmpty {
            request.setValue("__Host-duckcast_me=\(me)", forHTTPHeaderField: "Cookie")
        }
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "pin": pin,
            "model": UIDevice.current.name,
            "touch": true,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        let (data, http) = try await send(request)
        let json = try decode(data, response: http)
        guard json["ok"] as? Bool == true else {
            throw FilesClientError.server(http.statusCode, json["error"] as? String ?? "파일 PIN을 확인하지 못했어요.")
        }
        let cookies = FilesClient.parseSetCookies(http)
        if let token = cookies["__Host-duckcast_files"], !token.isEmpty {
            adoptToken(token)
        }
        if let me = cookies["__Host-duckcast_me"], !me.isEmpty {
            meValue = me
        }
        guard hasToken() else {
            throw FilesClientError.server(http.statusCode, "PC가 로그인 표시를 주지 않았어요.")
        }
    }

    /// 다른 기기가 자리를 차지하고 있을 때 이 기기로 바꾼다.
    func takeSeat() async throws {
        let (data, http) = try await postJSON("/files/api/take", [:])
        _ = try decode(data, response: http)
    }

    // MARK: - 파일 목록·받기·올리기

    func list(dir: String) async throws -> FileListing {
        guard let request = defaults("GET", path: "/files/api/list",
                                     query: [URLQueryItem(name: "dir", value: dir)]) else {
            throw FilesClientError.noServer
        }
        let (data, http) = try await send(request)
        let json = try decode(data, response: http)
        var items: [FileItem] = []
        if let rows = json["items"] as? [[String: Any]] {
            for row in rows {
                let name = row["name"] as? String ?? ""
                guard !name.isEmpty else { continue }
                let isDir = row["dir"] as? Bool ?? false
                let size = (row["size"] as? NSNumber)?.int64Value ?? 0
                let at = (row["at"] as? NSNumber)?.doubleValue ?? 0
                let path = dir.isEmpty ? name : dir + "/" + name
                items.append(FileItem(id: path, name: name, isDir: isDir, size: size,
                                      modified: Date(timeIntervalSince1970: at)))
            }
        }
        return FileListing(items: items,
                           more: json["more"] as? Bool ?? false,
                           mark: json["mark"] as? String ?? "",
                           folder: json["folder"] as? String ?? "",
                           free: (json["free"] as? NSNumber)?.int64Value ?? 0,
                           chunk: (json["chunk"] as? NSNumber)?.intValue ?? 8 * 1024 * 1024)
    }

    /// `/files/api/get?path=` 을 Range 요청으로 받는다(파일 재생 로더가 쓴다).
    func download(path: String, to destination: URL) async throws {
        guard let url = url(path: "/files/api/get", query: [URLQueryItem(name: "path", value: path)]) else {
            throw FilesClientError.noServer
        }
        guard trust != nil else { throw FilesClientError.noServer }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(DuckCastAPI.userAgent, forHTTPHeaderField: "User-Agent")
        if let cookie = cookieHeader() {
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        request.timeoutInterval = 30
        let session = makeSession()
        defer { session.finishTasksAndInvalidate() }
        do {
            let (tempURL, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse else {
                throw FilesClientError.network("PC 파일 서버의 응답이 없어요.")
            }
            if !(200..<300).contains(http.statusCode) {
                let data = (try? Data(contentsOf: tempURL)) ?? Data()
                _ = try decode(data, response: http)
                throw FilesClientError.server(http.statusCode, "")
            }
            let manager = FileManager.default
            try? manager.removeItem(at: destination)
            try manager.createDirectory(at: destination.deletingLastPathComponent(),
                                        withIntermediateDirectories: true)
            try manager.moveItem(at: tempURL, to: destination)
        } catch let error as FilesClientError {
            throw error
        } catch let error as URLError {
            throw FilesClientError.network("파일을 받지 못했어요: \(error.localizedDescription)")
        }
    }

    /// 파일을 조각(기본 8MB)으로 나눠 PC 로 올린다.
    func upload(fileURL: URL, dir: String, progress: @escaping (Double) -> Void) async throws {
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        let name = fileURL.lastPathComponent
        let attrs = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)) ?? [:]
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int(Date().timeIntervalSince1970)
        let (startData, startHTTP) = try await postJSON("/files/api/start", [
            "dir": dir, "name": name, "size": size, "mtime": mtime, "tab": "ios",
        ])
        let startJson = try decode(startData, response: startHTTP)
        let id = startJson["id"] as? String ?? ""
        guard !id.isEmpty else {
            throw FilesClientError.server(startHTTP.statusCode, "올리기를 시작하지 못했어요.")
        }
        if startJson["done"] != nil || size == 0 {
            progress(1.0)
            return
        }
        var at = (startJson["have"] as? NSNumber)?.int64Value ?? 0
        let chunk = 8 * 1024 * 1024
        guard let handle = try? FileHandle(forReadingFrom: fileURL) else {
            throw FilesClientError.network("파일을 열지 못했어요.")
        }
        defer { try? handle.close() }
        while at < size {
            try Task.checkCancellation()
            let want = Int(min(Int64(chunk), size - at))
            try handle.seek(toOffset: UInt64(at))
            let data = (try handle.read(upToCount: want)) ?? Data()
            if data.isEmpty { break }
            guard var request = defaults("POST", path: "/files/api/put",
                                         query: [URLQueryItem(name: "id", value: id),
                                                 URLQueryItem(name: "at", value: String(at))]) else {
                throw FilesClientError.noServer
            }
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            request.httpBody = data
            let (respData, http) = try await send(request, timeout: 120)
            let json = (try? JSONSerialization.jsonObject(with: respData)) as? [String: Any] ?? [:]
            if http.statusCode == 409, let have = json["have"] as? NSNumber {
                at = have.int64Value
                continue
            }
            if !(200..<300).contains(http.statusCode) {
                _ = try decode(respData, response: http)
                throw FilesClientError.server(http.statusCode, "")
            }
            if let done = json["done"] as? String, !done.isEmpty {
                at = size
                progress(1.0)
                return
            }
            at = (json["have"] as? NSNumber)?.int64Value ?? (at + Int64(data.count))
            progress(size > 0 ? Double(at) / Double(size) : 1.0)
        }
    }

    // MARK: - 재생목록

    func playlists(name: String) async throws -> PlaylistShow {
        var query: [URLQueryItem] = []
        if !name.isEmpty { query.append(URLQueryItem(name: "name", value: name)) }
        guard let request = defaults("GET", path: "/files/api/playlists", query: query) else {
            throw FilesClientError.noServer
        }
        let (data, http) = try await send(request)
        let json = try decode(data, response: http)
        return PlaylistShow.parse(json)
    }

    func playlistAct(_ body: [String: Any]) async throws -> PlaylistShow {
        let (data, http) = try await postJSON("/files/api/playlist", body, timeout: 20)
        let json = try decode(data, response: http)
        return PlaylistShow.parse(json)
    }
}

struct FileItem: Identifiable, Equatable {
    let id: String
    let name: String
    let isDir: Bool
    let size: Int64
    let modified: Date
}

struct PlaylistItem: Identifiable, Equatable {
    let index: Int
    let kind: String
    let title: String
    let path: String
    /// v0.3.3 · PC v0.10.2 — 링크의 제목을 뒤에서 찾는 중이면 true(3초마다 다시 물어 갱신).
    var wait: Bool = false
    var id: Int { index }
    var isFile: Bool { kind == "file" }
}

struct PlaylistNow: Equatable {
    var name: String
    var index: Int
    var number: Int
    var count: Int
    var title: String
    var hasNext: Bool
    var hasPrev: Bool
}

/// v0.3.14 빌드 27 · PC v0.10.13 (클로드 #894/#895) — `GET /api/playlists` 응답의 `recent` 한 줄.
/// 주소는 내려오지 않고 `id` 로만 부른다(`do=play_recent id=..` · `do=add name=.. recent=id`).
/// PC 가 아직 `recent` 를 안 주면 앱의 `UserDefaults` `최근 재생`(`DuckCastSession.recentPlayed`)을 쓴다.
struct PCRecentLink: Equatable, Identifiable {
    let id: String
    let kind: String
    let title: String
    let host: String
    let at: Double

    var isFile: Bool { kind == "file" }

    static func list(from json: [String: Any]) -> [PCRecentLink] {
        guard let rows = json["recent"] as? [[String: Any]] else { return [] }
        var result: [PCRecentLink] = []
        for row in rows {
            guard let id = (row["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !id.isEmpty else { continue }
            var at = 0.0
            if let number = row["at"] as? NSNumber { at = number.doubleValue }
            result.append(PCRecentLink(
                id: id,
                kind: row["kind"] as? String ?? "link",
                title: row["title"] as? String ?? "",
                host: row["host"] as? String ?? "",
                at: at
            ))
            if result.count >= 5 { break }
        }
        return result
    }
}

struct PlaylistShow: Equatable {
    var lists: [String] = []
    var name: String = ""
    var items: [PlaylistItem] = []
    var mark: String = ""
    var now: PlaylistNow?
    var busy: Bool = false
    /// v0.3.14 — PC 가 `recent` 필드를 주면 그 값(최대 5개). `hasRecentField == false` 면 앱의 `UserDefaults` 를 쓴다.
    var recent: [PCRecentLink] = []
    var hasRecentField: Bool = false

    /// 8766 `/files/api/playlists`·`/files/api/playlist` 와 8765 `/api/playlists`·`/api/playlist`(PC v0.10.1) 가
    /// 같은 모양의 JSON 을 돌려준다. 여기서 앱의 PlaylistShow 로 바꾼다.
    static func parse(_ json: [String: Any]) -> PlaylistShow {
        var show = PlaylistShow()
        show.lists = json["lists"] as? [String] ?? []
        show.name = json["name"] as? String ?? ""
        show.mark = json["mark"] as? String ?? ""
        show.busy = json["busy"] as? Bool ?? false
        // v0.3.14 — PC 가 `recent` 필드를 주면 받아 둔다(없으면 앱의 UserDefaults 최근 재생 사용).
        if let recentAny = json["recent"], recentAny is [Any] {
            show.hasRecentField = true
            show.recent = PCRecentLink.list(from: json)
        }
        var items: [PlaylistItem] = []
        if let rows = json["items"] as? [[String: Any]] {
            for (index, row) in rows.enumerated() {
                let title = row["title"] as? String ?? ""
                let kind = row["kind"] as? String ?? "link"
                let path = row["path"] as? String ?? ""
                let wait = row["wait"] as? Bool ?? false
                items.append(PlaylistItem(index: index, kind: kind, title: title, path: path, wait: wait))
            }
        }
        show.items = items
        if let now = json["now"] as? [String: Any] {
            let name = now["name"] as? String ?? ""
            var info = PlaylistNow(name: name,
                                   index: (now["index"] as? NSNumber)?.intValue ?? 0,
                                   number: (now["number"] as? NSNumber)?.intValue ?? 0,
                                   count: (now["count"] as? NSNumber)?.intValue ?? 0,
                                   title: now["title"] as? String ?? "",
                                   hasNext: now["has_next"] as? Bool ?? false,
                                   hasPrev: now["has_prev"] as? Bool ?? false)
            if info.name.isEmpty && info.count == 0 { info = PlaylistNow(name: "", index: 0, number: 0, count: 0, title: "", hasNext: false, hasPrev: false) }
            show.now = info
        } else {
            show.now = nil
        }
        return show
    }
}

struct FileListing {
    var items: [FileItem]
    var more: Bool
    var mark: String
    var folder: String
    var free: Int64
    var chunk: Int
}

/// AVPlayer 로 바로 틀 PC 영상 파일(https 8766 의 `/files/api/get` 을 Range 로 중계).
struct FilePlaybackSource: Equatable {
    let host: String
    let port: Int
    let token: String
    let seal: String
    let path: String
    let name: String

    var fileExtension: String {
        (name as NSString).pathExtension.lowercased()
    }
}

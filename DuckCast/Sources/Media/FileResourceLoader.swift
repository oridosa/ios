import Foundation
import AVFoundation
import UniformTypeIdentifiers

/// PC 파일 바로 재생에 쓰는 형식표 — 확장자 → UTI / MIME.
enum FileTypeMap {
    /// AVPlayer 가 `duckfile://` 자산의 종류를 알아볼 수 있게 확장자별 UTI 를 준다.
    static func uti(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "mp4", "m4v":
            return "public.mpeg-4"
        case "mov":
            return "com.apple.quicktime-movie"
        case "ts", "m2ts", "mts":
            return "public.mpeg-2-transport-stream"
        case "3gp":
            return "public.3gpp"
        case "mp3":
            return "public.mp3"
        case "m4a":
            return "public.mpeg-4-audio"
        case "aac":
            return "public.aac-audio"
        case "wav":
            return "com.microsoft.waveform-audio"
        default:
            return nil
        }
    }

    static func mime(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "mp4", "m4v":
            return "video/mp4"
        case "mov":
            return "video/quicktime"
        case "ts", "m2ts", "mts":
            return "video/mp2t"
        case "3gp":
            return "video/3gpp"
        case "mp3":
            return "audio/mpeg"
        case "m4a":
            return "audio/mp4"
        case "aac":
            return "audio/aac"
        case "wav":
            return "audio/wav"
        default:
            return nil
        }
    }

    /// 아이패드 AVPlayer 가 파일을 직접 열 수 있는 확장자인가.
    /// (mkv·avi·webm·wmv 등은 재생목록에 넣어 PC 가 HLS 로 바꿔 주게 한다.)
    static func canPlayDirectly(_ ext: String) -> Bool {
        uti(forExtension: ext) != nil
    }
}

/// `duckfile://` 자산 요청을 PC 파일 서버(https 8766)의 Range 요청으로 중계한다.
/// - 인증서 지문 고정은 `PinnedTrustDelegate` 와 같은 규칙.
/// - 헤더(`contentInformationRequest`)는 UTI·전체 길이를 채우고,
///   본문 조각(`dataRequest`)은 받는 대로 `respond(with:)` 로 넘긴다.
final class FileResourceLoader: NSObject, AVAssetResourceLoaderDelegate, URLSessionDataDelegate {
    let queue = DispatchQueue(label: "duckcast.file.loader")
    private let source: FilePlaybackSource
    private let trust: PinnedTrustDelegate
    private let uti: String
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 0
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    private struct Pending {
        let request: AVAssetResourceLoadingRequest
        let task: URLSessionDataTask
        let offset: Int64
        let requestedLength: Int
        let allToEnd: Bool
        var totalLength: Int64?
        var finished = false
    }

    private var pending: [Int: Pending] = [:]

    init(source: FilePlaybackSource) {
        self.source = source
        self.uti = FileTypeMap.uti(forExtension: source.fileExtension) ?? "public.movie"
        self.trust = PinnedTrustDelegate(expectedSeal: source.seal,
                                         storeKey: "duckcast.files.seal.\(source.host):\(source.port)")
        super.init()
    }

    func cancelAll() {
        queue.async { [weak self] in
            guard let self = self else { return }
            for (_, item) in self.pending {
                item.task.cancel()
                if !item.finished { item.request.finishLoading(with: NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)) }
            }
            self.pending.removeAll()
            self.session.invalidateAndCancel()
        }
    }

    private func finish(_ taskIdentifier: Int, error: Error?) {
        guard var item = pending.removeValue(forKey: taskIdentifier) else { return }
        if item.finished { return }
        item.finished = true
        if let error = error, (error as NSError).code != NSURLErrorCancelled {
            item.request.finishLoading(with: error)
        } else {
            item.request.finishLoading()
        }
    }

    // MARK: - AVAssetResourceLoaderDelegate

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        queue.async { [weak self] in
            self?.start(loadingRequest)
        }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        queue.async { [weak self] in
            guard let self = self else { return }
            for (taskID, item) in self.pending where item.request === loadingRequest {
                item.task.cancel()
                self.finish(taskID, error: nil)
                break
            }
        }
    }

    private func start(_ loadingRequest: AVAssetResourceLoadingRequest) {
        guard let base = URLComponents(string: "https://\(source.host):\(source.port)/files/api/get") else {
            loadingRequest.finishLoading(with: NSError(domain: "DuckCastFiles", code: -1))
            return
        }
        var comps = base
        comps.queryItems = [URLQueryItem(name: "path", value: source.path)]
        guard let url = comps.url else {
            loadingRequest.finishLoading(with: NSError(domain: "DuckCastFiles", code: -2))
            return
        }
        let dataRequest = loadingRequest.dataRequest
        let offset = dataRequest?.currentOffset ?? dataRequest?.requestedOffset ?? 0
        let length = dataRequest?.requestedLength ?? 0
        let allToEnd = dataRequest?.requestsAllDataToEndOfResource ?? false
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("__Host-duckcast_files=\(source.token)", forHTTPHeaderField: "Cookie")
        request.setValue(DuckCastAPI.userAgent, forHTTPHeaderField: "User-Agent")
        let range: String
        if dataRequest == nil || length <= 0 {
            range = "bytes=0-0"
        } else if allToEnd {
            range = "bytes=\(offset)-"
        } else {
            range = "bytes=\(offset)-\(offset + Int64(length) - 1)"
        }
        request.setValue(range, forHTTPHeaderField: "Range")
        let task = session.dataTask(with: request)
        pending[task.taskIdentifier] = Pending(request: loadingRequest, task: task, offset: offset,
                                               requestedLength: length, allToEnd: allToEnd)
        task.resume()
    }

    // MARK: - URLSessionDataDelegate / URLSessionDelegate

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        queue.async { [weak self] in
            guard let self = self, var item = self.pending[dataTask.taskIdentifier] else {
                completionHandler(.cancel)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                completionHandler(.cancel)
                self.finish(dataTask.taskIdentifier, error: NSError(domain: "DuckCastFiles", code: -3))
                return
            }
            if !(200..<300).contains(http.statusCode) {
                completionHandler(.cancel)
                let message = http.statusCode == 401 || http.statusCode == 403
                    ? "파일 PIN을 다시 넣어 주세요." : "파일을 열지 못했어요. (\(http.statusCode))"
                let error = NSError(domain: "DuckCastFiles", code: http.statusCode,
                                    userInfo: [NSLocalizedDescriptionKey: message])
                self.finish(dataTask.taskIdentifier, error: error)
                return
            }
            var total: Int64?
            if let contentRange = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = contentRange.lastIndex(of: "/") {
                total = Int64(contentRange[contentRange.index(after: slash)...].trimmingCharacters(in: .whitespaces))
            }
            if total == nil, let contentLength = http.value(forHTTPHeaderField: "Content-Length") {
                total = Int64(contentLength)
            }
            item.totalLength = total
            if let info = item.request.contentInformationRequest {
                info.contentType = self.uti
                info.isByteRangeAccessSupported = true
                if let total = total { info.contentLength = total }
            }
            self.pending[dataTask.taskIdentifier] = item
            if item.request.dataRequest == nil {
                completionHandler(.cancel)
                self.finish(dataTask.taskIdentifier, error: nil)
            } else {
                completionHandler(.allow)
            }
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        queue.async { [weak self] in
            guard let self = self, let item = self.pending[dataTask.taskIdentifier] else { return }
            guard let dataRequest = item.request.dataRequest else { return }
            let delivered = dataRequest.currentOffset - item.offset
            if !item.allToEnd && item.requestedLength > 0 {
                let remaining = Int64(item.requestedLength) - delivered
                if remaining <= 0 { return }
                if Int64(data.count) > remaining {
                    dataRequest.respond(with: data.prefix(Int(remaining)))
                } else {
                    dataRequest.respond(with: data)
                }
            } else {
                dataRequest.respond(with: data)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        queue.async { [weak self] in
            guard let self = self, let item = self.pending[task.taskIdentifier] else { return }
            guard !item.finished else { return }
            self.finish(task.taskIdentifier, error: error)
        }
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        trust.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }
}

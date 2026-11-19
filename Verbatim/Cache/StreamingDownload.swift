import AudioCore
import Foundation

/// 邊下載邊播：把 HTTP 回應一邊寫進 `.part` 檔、一邊通知 ProgressiveSource 有新資料。
/// 先等回應標頭到了才建立 ProgressiveSource，確保 AudioToolbox 開檔時拿到的是正確的總長度。
final class StreamingDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    enum Failure: LocalizedError {
        case noLength
        var errorDescription: String? { "伺服器沒有提供檔案大小，無法邊下載邊播" }
    }

    let partURL: URL
    private let url: URL
    private let fallbackLength: Int64?
    private let onProgress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var session: URLSession?
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var errorBody: Data?
    private(set) var source: ProgressiveSource?
    private var responseContinuation: CheckedContinuation<ProgressiveSource, Error>?
    private var completionContinuation: CheckedContinuation<Int64, Error>?
    private var result: Result<Int64, Error>?

    init(url: URL, partURL: URL, fallbackLength: Int64?, onProgress: @escaping @Sendable (Double) -> Void) {
        self.url = url
        self.partURL = partURL
        self.fallbackLength = fallbackLength
        self.onProgress = onProgress
    }

    /// 開始下載，等到回應標頭到達、建立好資料來源後回傳。
    func start() async throws -> ProgressiveSource {
        try await withCheckedThrowingContinuation { continuation in
            lock.withLock { responseContinuation = continuation }
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            let session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
            lock.withLock { self.session = session }
            session.dataTask(with: url).resume()
        }
    }

    /// 等下載完成，回傳總大小。
    func completion() async throws -> Int64 {
        try await withCheckedThrowingContinuation { continuation in
            let done: Result<Int64, Error>? = lock.withLock {
                if result == nil { completionContinuation = continuation }
                return result
            }
            if let done { continuation.resume(with: done) }
        }
    }

    func cancel() {
        lock.withLock { session }?.invalidateAndCancel()
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            completionHandler(.cancel)
            finish(.failure(SubsonicError.http(http.statusCode)))
            return
        }
        if let type = response.mimeType, type.contains("json") || type.contains("xml") {
            errorBody = Data()  // Subsonic 錯誤：收完 body 再解析
            completionHandler(.allow)
            return
        }
        // 實際長度以 Content-Length 為準（若被轉碼會和伺服器記錄的 size 不同）
        let length = response.expectedContentLength > 0 ? response.expectedContentLength : (fallbackLength ?? 0)
        guard length > 0 else {
            completionHandler(.cancel)
            finish(.failure(Failure.noLength))
            return
        }
        do {
            let source = try ProgressiveSource(fileURL: partURL, expectedLength: length)
            handle = try FileHandle(forWritingTo: partURL)
            lock.withLock { self.source = source }
            completionHandler(.allow)
            lock.withLock {
                responseContinuation?.resume(returning: source)
                responseContinuation = nil
            }
        } catch {
            completionHandler(.cancel)
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if errorBody != nil {
            errorBody?.append(data)
            return
        }
        guard let handle, let source = lock.withLock({ source }) else { return }
        do {
            try handle.write(contentsOf: data)
        } catch {
            source.fail(error.localizedDescription)
            return
        }
        written += Int64(data.count)
        source.didAppend(totalBytes: written)
        if let total = source.totalBytes, total > 0 { onProgress(min(1, Double(written) / Double(total))) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? handle?.close()
        if let body = errorBody {
            let decoded = try? SubsonicResponse<EmptyBody>.decode(body, bodyKey: nil)
            finish(.failure(decoded?.error.map(SubsonicError.api) ?? SubsonicError.invalidResponse("預期音訊")))
        } else if let error {
            finish(.failure(error))
        } else {
            finish(.success(written))
        }
        session.finishTasksAndInvalidate()
    }

    private func finish(_ outcome: Result<Int64, Error>) {
        let (source, response, completion) = lock.withLock {
            () -> (ProgressiveSource?, CheckedContinuation<ProgressiveSource, Error>?, CheckedContinuation<Int64, Error>?) in
            guard result == nil else { return (nil, nil, nil) }
            result = outcome
            defer {
                responseContinuation = nil
                completionContinuation = nil
            }
            return (self.source, responseContinuation, completionContinuation)
        }
        switch outcome {
        case .success: source?.finish()
        case .failure(let error): source?.fail(error.localizedDescription)
        }
        if case .failure(let error) = outcome { response?.resume(throwing: error) }
        completion?.resume(with: outcome)
    }
}

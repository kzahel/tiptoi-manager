import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum HttpTransportError: Error, Equatable, Sendable, LocalizedError {
    case disallowedUrl(String)
    case disallowedRedirect(String)
    case authRedirectRefused
    case tooManyRedirects
    case invalidHttpResponse
    case unexpectedStatusCode(Int)
    case responseTooLarge(limit: Int64)
    case incompleteDownload(expected: Int64, actual: Int64)
    case cancelled
    case networkFailure(String)
    case fileWriteFailed(String)

    public var errorDescription: String? {
        switch self {
        case .disallowedUrl(let url):
            return "Blocked non-allowlisted URL: \(url)"
        case .disallowedRedirect(let url):
            return "Blocked redirect to non-allowlisted URL: \(url)"
        case .authRedirectRefused:
            return "Refused redirect for an authorized request."
        case .tooManyRedirects:
            return "Too many HTTP redirects."
        case .invalidHttpResponse:
            return "Invalid HTTP response."
        case .unexpectedStatusCode(let code):
            return "Server returned HTTP \(code)."
        case .responseTooLarge:
            return "Response exceeded maximum allowed size."
        case .incompleteDownload(let expected, let actual):
            return "Download ended early (\(actual) of \(expected) bytes)."
        case .cancelled:
            return "Transfer canceled."
        case .networkFailure(let message):
            return message
        case .fileWriteFailed(let message):
            return message
        }
    }
}

/// Abstract HTTPS transport enforcing Ravensburger allowlists, conditional GET, and streaming downloads.
public protocol HttpTransport: Sendable {
    func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        authorization: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse

    func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        ifNoneMatch: String?,
        authorization: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse

    func downloadToFile(
        url: String,
        destination: URL,
        expectedSize: Int64?,
        maxBytes: Int64,
        allowUrl: @escaping @Sendable (String) -> Bool,
        cancel: any CancellationCheck,
        progress: @escaping @Sendable (Int64) -> Void
    ) throws
}

public extension HttpTransport {
    func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        ifNoneMatch _: String?,
        authorization: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse {
        try conditionalGet(
            url: url, maxBytes: maxBytes, allowUrl: allowUrl,
            ifModifiedSince: ifModifiedSince, authorization: authorization, cancel: cancel
        )
    }

    func get(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool = Content.isAllowedUrl,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> Data {
        try conditionalGet(
            url: url,
            maxBytes: maxBytes,
            allowUrl: allowUrl,
            ifModifiedSince: nil,
            authorization: nil,
            cancel: cancel
        ).body
    }

    func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool = Content.isAllowedUrl,
        ifModifiedSince: String? = nil,
        ifNoneMatch: String? = nil,
        cancel: any CancellationCheck = NoopCancellationCheck.none
    ) throws -> PublisherResponse {
        try conditionalGet(
            url: url,
            maxBytes: maxBytes,
            allowUrl: allowUrl,
            ifModifiedSince: ifModifiedSince,
            ifNoneMatch: ifNoneMatch,
            authorization: nil,
            cancel: cancel
        )
    }

    func downloadToFile(
        url: String,
        destination: URL,
        expectedSize: Int64? = nil,
        allowUrl: (@Sendable (String) -> Bool)? = nil,
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        progress: @escaping @Sendable (Int64) -> Void = { _ in }
    ) throws {
        let limit = expectedSize ?? 5_000_000
        let validator = allowUrl ?? (expectedSize == nil ? Catalog.allowedCsvUrl : Catalog.allowedGmeUrl)
        try downloadToFile(
            url: url,
            destination: destination,
            expectedSize: expectedSize,
            maxBytes: limit,
            allowUrl: validator,
            cancel: cancel,
            progress: progress
        )
    }

    /// Streams a catalog `.gme` download into a staged `.part` file, validates size, GME header,
    /// product ID, and trailing 32-bit checksum, and atomically finalizes to `destination` via
    /// `rename(2)` + parent directory `fsync` without ever unlinking an existing copy first.
    func downloadAndVerifyGme(
        entry: CatalogEntry,
        destination: URL,
        cancel: any CancellationCheck = NoopCancellationCheck.none,
        downloadProgress: @escaping @Sendable (Int64) -> Void = { _ in },
        verifyProgress: @escaping @Sendable (Int64) -> Void = { _ in },
        publishGate: ((() throws -> Void) throws -> Void) = { try $0() }
    ) throws -> GmeResult {
        try cancel.checkCancelled()
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let staged = parent.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).part")
        var moved = false
        defer {
            if !moved {
                _ = try? FileManager.default.removeItem(at: staged)
            }
        }

        try downloadToFile(
            url: entry.url,
            destination: staged,
            expectedSize: entry.size,
            maxBytes: entry.size,
            allowUrl: Catalog.allowedGmeUrl,
            cancel: cancel,
            progress: downloadProgress
        )

        let inspected: GmeResult
        do {
            let handle = try FileHandle(forReadingFrom: staged)
            defer { try? handle.close() }
            inspected = try GmeFormat.inspectStream(
                readChunk: {
                    try cancel.checkCancelled()
                    let chunk = try handle.read(upToCount: 64 * 1024)
                    try cancel.checkCancelled()
                    return chunk
                },
                expectedSize: entry.size,
                expectedId: entry.id,
                isCancelled: { cancel.isCancelled },
                progress: verifyProgress
            )
        } catch GmeError.cancelled {
            try cancel.checkCancelled()
            throw TransferCancelledError()
        }

        try publishGate {
            try cancel.checkCancelled()
            guard isRegularOrAbsent(destination.path) else {
                throw HttpTransportError.fileWriteFailed("Download destination is not a regular file.")
            }
            // Atomic replacement via POSIX rename(2): never unlink an existing copy first.
            guard rename(staged.path, destination.path) == 0 else {
                throw HttpTransportError.fileWriteFailed("Could not finalize verified download (errno \(errno)).")
            }
            moved = true

            let dirFd = open(parent.path, O_RDONLY | O_DIRECTORY)
            guard dirFd >= 0 else {
                throw HttpTransportError.fileWriteFailed("Could not open download directory for sync (errno \(errno)).")
            }
            defer { _ = close(dirFd) }
            while fsync(dirFd) != 0 {
                let err = errno
                if err == EINTR { continue }
                #if canImport(Darwin)
                if err == EINVAL || err == ENOTSUP || err == EOPNOTSUPP { break }
                #endif
                throw HttpTransportError.fileWriteFailed("Could not sync download directory (errno \(err)).")
            }
        }
        return inspected
    }
}

/// `URLSession`-based HTTPS transport enforcing the Ravensburger allowlist on the initial request
/// AND every redirect hop via `URLSessionTaskDelegate` (`willPerformHTTPRedirection`).
/// Never forwards `Authorization` headers across redirects and uses a static neutral `User-Agent`.
public final class SecureHttpTransport: HttpTransport, @unchecked Sendable {
    public static let userAgent = "PenLibrary/0.1 (+https://github.com/kzahel/tiptoi-manager)"
    public static let defaultMaxRedirects = 5

    private let baseConfiguration: URLSessionConfiguration
    private let maxRedirects: Int

    public init(
        configuration: URLSessionConfiguration? = nil,
        maxRedirects: Int = defaultMaxRedirects
    ) {
        let config = (configuration?.copy() as? URLSessionConfiguration) ?? URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        if config.timeoutIntervalForRequest <= 0 {
            config.timeoutIntervalForRequest = 20
        }
        if config.timeoutIntervalForResource <= 0 {
            config.timeoutIntervalForResource = 300
        }
        self.baseConfiguration = config
        self.maxRedirects = max(0, maxRedirects)
    }

    public func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        authorization: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse {
        try conditionalGet(
            url: url, maxBytes: maxBytes, allowUrl: allowUrl, ifModifiedSince: ifModifiedSince,
            ifNoneMatch: nil, authorization: authorization, cancel: cancel
        )
    }

    public func conditionalGet(
        url: String,
        maxBytes: Int,
        allowUrl: @escaping @Sendable (String) -> Bool,
        ifModifiedSince: String?,
        ifNoneMatch: String?,
        authorization: String?,
        cancel: any CancellationCheck
    ) throws -> PublisherResponse {
        try cancel.checkCancelled()
        guard Content.isAllowedUrl(url), allowUrl(url), let parsedURL = URL(string: url) else {
            throw HttpTransportError.disallowedUrl(url)
        }
        let validSince = ifModifiedSince.flatMap { PublisherUrls.validHttpDate($0) ? $0 : nil }
        let validEtag = ifNoneMatch.flatMap { PublisherUrls.validEtag($0) ? $0 : nil }
        var request = URLRequest(url: parsedURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if let validSince {
            request.setValue(validSince, forHTTPHeaderField: "If-Modified-Since")
        }
        if let validEtag {
            request.setValue(validEtag, forHTTPHeaderField: "If-None-Match")
        }
        if let authorization {
            request.setValue(authorization, forHTTPHeaderField: "Authorization")
        }

        let collector = MemoryCollector(maxBytes: Int64(maxBytes))
        let outcome = try execute(
            request: request,
            allowUrl: allowUrl,
            hadAuthorization: authorization != nil,
            allowNotModified: validSince != nil || validEtag != nil,
            expectedSize: nil,
            maxBytes: Int64(maxBytes),
            sink: collector,
            cancel: cancel,
            progress: { _ in }
        )

        let notModified = outcome.statusCode == 304
        return PublisherResponse(
            notModified: notModified,
            body: notModified ? Data() : collector.data,
            lastModified: outcome.lastModified,
            etag: outcome.etag
        )
    }

    public func downloadToFile(
        url: String,
        destination: URL,
        expectedSize: Int64?,
        maxBytes: Int64,
        allowUrl: @escaping @Sendable (String) -> Bool,
        cancel: any CancellationCheck,
        progress: @escaping @Sendable (Int64) -> Void
    ) throws {
        try cancel.checkCancelled()
        guard Content.isAllowedUrl(url), allowUrl(url), let parsedURL = URL(string: url) else {
            throw HttpTransportError.disallowedUrl(url)
        }
        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        var request = URLRequest(url: parsedURL)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        let sink = try FileCollector(destination: destination, maxBytes: maxBytes)
        var succeeded = false
        defer {
            sink.closeBestEffort()
            if !succeeded {
                _ = unlink(destination.path)
            }
        }

        _ = try execute(
            request: request,
            allowUrl: allowUrl,
            hadAuthorization: false,
            allowNotModified: false,
            expectedSize: expectedSize,
            maxBytes: maxBytes,
            sink: sink,
            cancel: cancel,
            progress: progress
        )
        try sink.syncAndClose()
        succeeded = true
    }

    // MARK: - URLSession execution with strict redirect delegate

    private struct ResponseOutcome: Sendable {
        let statusCode: Int
        let lastModified: String?
        let etag: String?
        let bytesReceived: Int64
    }

    private func execute(
        request: URLRequest,
        allowUrl: @escaping @Sendable (String) -> Bool,
        hadAuthorization: Bool,
        allowNotModified: Bool,
        expectedSize: Int64?,
        maxBytes: Int64,
        sink: any DataSink,
        cancel: any CancellationCheck,
        progress: @escaping @Sendable (Int64) -> Void
    ) throws -> ResponseOutcome {
        try cancel.checkCancelled()

        let delegate = RequestDelegate(
            allowUrl: allowUrl,
            hadAuthorization: hadAuthorization,
            allowNotModified: allowNotModified,
            maxRedirects: maxRedirects,
            maxBytes: maxBytes,
            sink: sink,
            cancel: cancel,
            progress: progress
        )

        let queue = OperationQueue()
        queue.name = "io.github.kzahel.tiptoimanager.http"
        queue.maxConcurrentOperationCount = 1

        let session = URLSession(configuration: baseConfiguration, delegate: delegate, delegateQueue: queue)
        let task = session.dataTask(with: request)
        let registration = cancel.onCancel {
            task.cancel()
        }
        defer {
            registration.close()
            session.invalidateAndCancel()
        }

        do {
            try cancel.checkCancelled()
        } catch {
            task.cancel()
            throw error
        }

        task.resume()
        let result = delegate.wait()

        if cancel.isCancelled {
            try cancel.checkCancelled()
            throw TransferCancelledError()
        }

        let outcome = try result.get()
        if let expectedSize, outcome.statusCode == 200, outcome.bytesReceived != expectedSize {
            throw HttpTransportError.incompleteDownload(expected: expectedSize, actual: outcome.bytesReceived)
        }
        return outcome
    }

    private protocol DataSink: AnyObject, Sendable {
        func append(_ data: Data) throws
    }

    private final class MemoryCollector: DataSink, @unchecked Sendable {
        private let maxBytes: Int64
        private var buffer = Data()

        init(maxBytes: Int64) {
            self.maxBytes = maxBytes
        }

        var data: Data { buffer }

        func append(_ data: Data) throws {
            guard Int64(buffer.count) + Int64(data.count) <= maxBytes else {
                throw HttpTransportError.responseTooLarge(limit: maxBytes)
            }
            buffer.append(data)
        }
    }

    private final class FileCollector: DataSink, @unchecked Sendable {
        private let maxBytes: Int64
        private var fd: Int32
        private var writtenBytes: Int64 = 0

        init(destination: URL, maxBytes: Int64) throws {
            self.maxBytes = maxBytes
            let opened = open(destination.path, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0o600)
            guard opened >= 0 else {
                throw HttpTransportError.fileWriteFailed("Could not open download destination (errno \(errno)).")
            }
            self.fd = opened
        }

        func append(_ data: Data) throws {
            guard writtenBytes + Int64(data.count) <= maxBytes else {
                throw HttpTransportError.responseTooLarge(limit: maxBytes)
            }
            try data.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                var offset = 0
                var remaining = rawBuffer.count
                while remaining > 0 {
                    let n = write(fd, base.advanced(by: offset), remaining)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw HttpTransportError.fileWriteFailed("Write failed (errno \(errno)).")
                    }
                    if n == 0 {
                        throw HttpTransportError.fileWriteFailed("Write returned zero bytes.")
                    }
                    offset += n
                    remaining -= n
                }
            }
            writtenBytes += Int64(data.count)
        }

        func syncAndClose() throws {
            guard fd >= 0 else { return }
            let currentFd = fd
            fd = -1
            var syncErr: Int32? = nil
            while fsync(currentFd) != 0 {
                let err = errno
                if err == EINTR { continue }
                syncErr = err
                break
            }
            let closeRc = Darwin.close(currentFd)
            let closeErr: Int32? = closeRc == 0 ? nil : errno
            if let syncErr {
                throw HttpTransportError.fileWriteFailed("fsync failed (errno \(syncErr)).")
            }
            if let closeErr {
                throw HttpTransportError.fileWriteFailed("close failed (errno \(closeErr)).")
            }
        }

        func closeBestEffort() {
            guard fd >= 0 else { return }
            let currentFd = fd
            fd = -1
            _ = Darwin.close(currentFd)
        }
    }

    private final class RequestDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private struct DelegateState {
            var redirectCount = 0
            var statusCode: Int? = nil
            var lastModified: String? = nil
            var etag: String? = nil
            var bytesReceived: Int64 = 0
            var recordedError: (any Error)? = nil
            var result: Result<ResponseOutcome, any Error>? = nil
        }

        private let allowUrl: @Sendable (String) -> Bool
        private let hadAuthorization: Bool
        private let allowNotModified: Bool
        private let maxRedirects: Int
        private let maxBytes: Int64
        private let sink: any DataSink
        private let cancel: any CancellationCheck
        private let progress: @Sendable (Int64) -> Void
        private let state = LockedBox(DelegateState())
        private let done = DispatchSemaphore(value: 0)

        init(
            allowUrl: @escaping @Sendable (String) -> Bool,
            hadAuthorization: Bool,
            allowNotModified: Bool,
            maxRedirects: Int,
            maxBytes: Int64,
            sink: any DataSink,
            cancel: any CancellationCheck,
            progress: @escaping @Sendable (Int64) -> Void
        ) {
            self.allowUrl = allowUrl
            self.hadAuthorization = hadAuthorization
            self.allowNotModified = allowNotModified
            self.maxRedirects = maxRedirects
            self.maxBytes = maxBytes
            self.sink = sink
            self.cancel = cancel
            self.progress = progress
        }

        func wait() -> Result<ResponseOutcome, any Error> {
            done.wait()
            return state.withLock { $0.result ?? .failure(HttpTransportError.invalidHttpResponse) }
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            if cancel.isCancelled {
                recordErrorIfNil(TransferCancelledError())
                completionHandler(nil)
                task.cancel()
                return
            }

            if hadAuthorization || request.value(forHTTPHeaderField: "Authorization") != nil {
                recordErrorIfNil(HttpTransportError.authRedirectRefused)
                completionHandler(nil)
                task.cancel()
                return
            }

            let exceeded = state.withLock { s -> Bool in
                s.redirectCount += 1
                return s.redirectCount > maxRedirects
            }
            if exceeded {
                recordErrorIfNil(HttpTransportError.tooManyRedirects)
                completionHandler(nil)
                task.cancel()
                return
            }

            guard let nextUrl = request.url?.absoluteString,
                  Content.isAllowedUrl(nextUrl),
                  allowUrl(nextUrl)
            else {
                let blocked = request.url?.absoluteString ?? ""
                recordErrorIfNil(HttpTransportError.disallowedRedirect(blocked))
                completionHandler(nil)
                task.cancel()
                return
            }

            var sanitized = request
            sanitized.setValue(nil, forHTTPHeaderField: "Authorization")
            sanitized.setValue(SecureHttpTransport.userAgent, forHTTPHeaderField: "User-Agent")
            completionHandler(sanitized)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            if cancel.isCancelled {
                recordErrorIfNil(TransferCancelledError())
                completionHandler(.cancel)
                return
            }

            guard let http = response as? HTTPURLResponse else {
                recordErrorIfNil(HttpTransportError.invalidHttpResponse)
                completionHandler(.cancel)
                return
            }

            let code = http.statusCode
            let rawLastMod = http.value(forHTTPHeaderField: "Last-Modified")?.trimmingCharacters(in: .whitespacesAndNewlines)
            let validLastMod = rawLastMod.flatMap { PublisherUrls.validHttpDate($0) ? $0 : nil }

            state.withLock { s in
                s.statusCode = code
                s.lastModified = validLastMod
                s.etag = http.value(forHTTPHeaderField: "ETag").flatMap { PublisherUrls.validEtag($0) ? $0 : nil }
            }

            if code == 304 && allowNotModified {
                completionHandler(.allow)
                return
            }
            guard code == 200 else {
                recordErrorIfNil(HttpTransportError.unexpectedStatusCode(code))
                completionHandler(.cancel)
                return
            }
            if http.expectedContentLength > 0 && http.expectedContentLength > maxBytes {
                recordErrorIfNil(HttpTransportError.responseTooLarge(limit: maxBytes))
                completionHandler(.cancel)
                return
            }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if cancel.isCancelled {
                recordErrorIfNil(TransferCancelledError())
                dataTask.cancel()
                return
            }
            do {
                try cancel.checkCancelled()
                try sink.append(data)
                let total = state.withLock { s -> Int64 in
                    s.bytesReceived += Int64(data.count)
                    return s.bytesReceived
                }
                progress(total)
            } catch {
                recordErrorIfNil(error)
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            state.withLock { s in
                if let recorded = s.recordedError {
                    s.result = .failure(recorded)
                } else if cancel.isCancelled {
                    s.result = .failure(TransferCancelledError())
                } else if let error {
                    let nsError = error as NSError
                    if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
                        s.result = .failure(TransferCancelledError())
                    } else {
                        s.result = .failure(HttpTransportError.networkFailure(error.localizedDescription))
                    }
                } else if let code = s.statusCode {
                    s.result = .success(ResponseOutcome(
                        statusCode: code,
                        lastModified: s.lastModified,
                        etag: s.etag,
                        bytesReceived: s.bytesReceived
                    ))
                } else {
                    s.result = .failure(HttpTransportError.invalidHttpResponse)
                }
            }
            done.signal()
        }

        private func recordErrorIfNil(_ error: any Error) {
            state.withLock { s in
                if s.recordedError == nil {
                    s.recordedError = error
                }
            }
        }
    }
}

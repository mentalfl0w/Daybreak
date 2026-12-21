import Foundation

public typealias BingSleep = @Sendable (Duration) async throws -> Void

// MARK: - HTTP transport

public struct BingHTTPRequest: Hashable, Sendable {
    public let url: URL
    public let headers: [String: String]
    public let timeout: TimeInterval
    public let maximumBytes: Int

    public init(
        url: URL,
        headers: [String: String] = [:],
        timeout: TimeInterval = 25,
        maximumBytes: Int = 1_048_576
    ) {
        self.url = url
        self.headers = headers
        self.timeout = timeout
        self.maximumBytes = maximumBytes
    }
}

public struct BingHTTPResponse: Hashable, Sendable {
    public let data: Data
    public let statusCode: Int
    public let headers: [String: String]
    public let finalURL: URL

    public init(data: Data, statusCode: Int, headers: [String: String], finalURL: URL) {
        self.data = data
        self.statusCode = statusCode
        self.headers = headers.reduce(into: [String: String]()) { result, pair in
            result[pair.key.lowercased()] = pair.value
        }
        self.finalURL = finalURL
    }

    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

public protocol BingHTTPTransport: Sendable {
    func perform(_ request: BingHTTPRequest) async throws -> BingHTTPResponse
}

public enum BingTransportError: Error, Hashable, Sendable {
    case responseTooLarge(limit: Int)
    case blockedURL(host: String?)
    case nonHTTPResponse
    case transport(code: Int?)
}

/// Exact-host HTTPS policy. Every request URL and every redirect hop is
/// checked; no wildcard or suffix matching is used.
public struct BingRedirectPolicy: Hashable, Sendable {
    public let allowedHosts: Set<String>

    public init(allowedHosts: Set<String>) {
        self.allowedHosts = Set(allowedHosts.compactMap { host -> String? in
            let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return trimmed.isEmpty ? nil : trimmed
        })
    }

    public func allows(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedHosts.contains(host)
        else { return false }
        if let user = url.user, !user.isEmpty { return false }
        if let password = url.password, !password.isEmpty { return false }
        if let port = url.port, port != 443 { return false }
        return true
    }
}

/// Production transport. The redirect delegate is also the final defence for
/// 30x responses; the provider validates `finalURL` again before decoding.
public struct URLSessionBingTransport: BingHTTPTransport, Sendable {
    private let client: BingSessionClient

    public init(redirectPolicy: BingRedirectPolicy) {
        self.client = BingSessionClient(policy: redirectPolicy)
    }

    public func perform(_ request: BingHTTPRequest) async throws -> BingHTTPResponse {
        try await client.perform(request)
    }
}

private final class BingSessionClient: Sendable {
    private let delegate: BingSessionDelegate
    private let session: URLSession

    init(policy: BingRedirectPolicy) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        let delegate = BingSessionDelegate(policy: policy)
        self.delegate = delegate
        self.session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    func perform(_ request: BingHTTPRequest) async throws -> BingHTTPResponse {
        var urlRequest = URLRequest(url: request.url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = "GET"
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        let preparedRequest = urlRequest
        return try await withThrowingTaskGroup(of: BingHTTPResponse.self) { group in
            group.addTask {
                try await self.perform(preparedRequest, maximumBytes: request.maximumBytes)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(request.timeout * 2, 30)))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func perform(_ request: URLRequest, maximumBytes: Int) async throws -> BingHTTPResponse {
        let cancellation = BingTaskCancellation()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                let task = session.dataTask(with: request)
                delegate.register(task: task, maximumBytes: maximumBytes, continuation: continuation)
                cancellation.setTask(task)
                task.resume()
            }
        } onCancel: {
            cancellation.cancel()
        }
    }
}

private final class BingTaskCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionTask?
    private var cancelled = false

    func setTask(_ task: URLSessionTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let task = task
        lock.unlock()
        task?.cancel()
    }
}

private final class BingSessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private final class State {
        let maximumBytes: Int
        let continuation: CheckedContinuation<BingHTTPResponse, Error>
        var response: BingHTTPResponse?
        var data = Data()
        var result: Result<BingHTTPResponse, Error>?

        init(maximumBytes: Int, continuation: CheckedContinuation<BingHTTPResponse, Error>) {
            self.maximumBytes = maximumBytes
            self.continuation = continuation
        }
    }

    private let policy: BingRedirectPolicy
    private let lock = NSLock()
    private var states: [Int: State] = [:]

    init(policy: BingRedirectPolicy) {
        self.policy = policy
    }

    func register(
        task: URLSessionTask,
        maximumBytes: Int,
        continuation: CheckedContinuation<BingHTTPResponse, Error>
    ) {
        lock.lock()
        states[task.taskIdentifier] = State(maximumBytes: maximumBytes, continuation: continuation)
        lock.unlock()
    }

    private func state(for task: URLSessionTask) -> State? {
        lock.lock()
        defer { lock.unlock() }
        return states[task.taskIdentifier]
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(policy.allows(request.url) ? request : nil)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let state = state(for: dataTask) else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            state.result = .failure(BingTransportError.nonHTTPResponse)
            completionHandler(.cancel)
            return
        }
        let finalURL = http.url ?? dataTask.originalRequest!.url!
        guard policy.allows(finalURL) else {
            state.result = .failure(BingTransportError.blockedURL(host: finalURL.host))
            completionHandler(.cancel)
            return
        }
        if let lengthText = http.value(forHTTPHeaderField: "Content-Length"),
           let length = Int64(lengthText),
           length > Int64(state.maximumBytes) {
            state.result = .failure(BingTransportError.responseTooLarge(limit: state.maximumBytes))
            completionHandler(.cancel)
            return
        }
        let headers = http.allHeaderFields.reduce(into: [String: String]()) { result, entry in
            guard let name = entry.key as? String else { return }
            result[name.lowercased()] = String(describing: entry.value)
        }
        let value = BingHTTPResponse(data: Data(), statusCode: http.statusCode, headers: headers, finalURL: finalURL)
        state.response = value
        if !(200..<300).contains(http.statusCode) {
            state.result = .success(value)
            completionHandler(.cancel)
        } else {
            completionHandler(.allow)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard let state = state(for: dataTask), state.result == nil else { return }
        guard data.count <= state.maximumBytes - state.data.count else {
            state.result = .failure(BingTransportError.responseTooLarge(limit: state.maximumBytes))
            dataTask.cancel()
            return
        }
        state.data.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let state = states.removeValue(forKey: task.taskIdentifier)
        lock.unlock()
        guard let state else { return }
        if let result = state.result {
            state.continuation.resume(with: result)
        } else if let error {
            state.continuation.resume(throwing: error)
        } else if let response = state.response {
            state.continuation.resume(returning: BingHTTPResponse(
                data: state.data,
                statusCode: response.statusCode,
                headers: response.headers,
                finalURL: response.finalURL
            ))
        } else {
            state.continuation.resume(throwing: BingTransportError.nonHTTPResponse)
        }
    }
}

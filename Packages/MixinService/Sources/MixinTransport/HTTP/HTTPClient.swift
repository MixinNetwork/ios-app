import Foundation
import MixinAuth
import MixinFoundation

public actor HTTPClient {
    
    public enum HTTPClientError: Error, Sendable, Equatable {
        case invalidPath
        case missingSigner
        case signingFailed(AuthError)
        case encodingFailed(String)
        case transportFailed(code: Int, description: String)
        case requestIDMismatch(expected: String, actual: String)
        case response(APIResponseError)
        case decodingFailed(String)
        case requestDispatchDelayed // Due to app suspension
        case clockSkewDetected(offset: TimeInterval)
        case unauthorized
        case cancelled
        
        public var worthRetrying: Bool {
            switch self {
            case let .response(error):
                error.status >= 400
            case let .transportFailed(code, _):
                // Mixin returns API errors in 2xx responses. Non-2xx responses map to badServerResponse.
                [
                    NSURLErrorNotConnectedToInternet,
                    NSURLErrorTimedOut,
                    NSURLErrorNetworkConnectionLost,
                    NSURLErrorBadServerResponse,
                ].contains(code)
            default:
                false
            }
        }
    }
    
    public struct EmptyResponse: Sendable, Equatable, Decodable {
        
        public init() {}
        
    }
    
    public enum Method: String, Sendable, Equatable {
        case get = "GET"
        case post = "POST"
        case put = "PUT"
    }
    
    public struct RequestOptions: Sendable, Equatable {
        
        public enum RequestID: Sendable, Equatable {
            case automatic
            case custom(UUID)
        }
        
        public static let `default` = RequestOptions(
            requiresAuthorization: true,
            requestID: .automatic,
            timeoutInterval: nil,
        )
        
        public let requiresAuthorization: Bool
        public let requestID: RequestID
        public let timeoutInterval: TimeInterval?
        
        public init(
            requiresAuthorization: Bool,
            requestID: RequestID,
            timeoutInterval: TimeInterval?,
        ) {
            self.requiresAuthorization = requiresAuthorization
            self.requestID = requestID
            self.timeoutInterval = timeoutInterval
        }
        
    }
    
    public enum FatalEvent: Sendable, Equatable {
        case clockSkewDetected(serverTime: Date, offset: TimeInterval)
        case unauthorized(path: String, requestID: String)
        case requiresUpdate
    }
    
    private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void,
        ) {
            completionHandler(nil)
        }
        
    }
    
    private struct ResponseEnvelope<Payload: Decodable>: Decodable {
        
        let data: Payload?
        let error: APIResponseError?
        
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let error = try container.decodeIfPresent(APIResponseError.self, forKey: .error) {
                self.data = nil
                self.error = error
            } else {
                self.data = try container.decodeIfPresent(Payload.self, forKey: .data)
                self.error = nil
            }
        }
        
        private enum CodingKeys: String, CodingKey {
            case data
            case error
        }
        
    }
    
    nonisolated let lease: ExclusiveLease
    
    public nonisolated var isActive: Bool {
        lease.isActive
    }
    
    /// The HTTP host currently selected by the router, even when offline.
    public var currentHost: String {
        get async {
            await hostRouter.currentHTTP
        }
    }
    
    private let clientHeaders: ClientHeaders
    private let hostRouter: HostRouter
    private let signer: RequestSigner?
    private let logger: MixinLogger
    private let session: URLSession
    private let redirectDelegate = NoRedirectDelegate()
    
    private var fatalEventSubscribers: [UUID: AsyncStream<FatalEvent>.Continuation] = [:]
    
    static func sessionConfiguration(timeout: TimeInterval) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return configuration
    }
    
    public init(
        lease: ExclusiveLease,
        deviceID: String,
        hostRouter: HostRouter,
        signer: RequestSigner?,
        logger: MixinLogger,
    ) {
        self.lease = lease
        self.clientHeaders = ClientHeaders(deviceID: deviceID)
        self.hostRouter = hostRouter
        self.signer = signer
        self.logger = logger
        self.session = URLSession(configuration: Self.sessionConfiguration(timeout: 10))
    }
    
    deinit {
        session.finishTasksAndInvalidate()
        for continuation in fatalEventSubscribers.values {
            continuation.finish()
        }
    }
    
    public func request<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        method: Method,
        path: String,
        body: Body,
        options: RequestOptions = .default,
    ) async throws(HTTPClientError) -> Response {
        return try await execute(
            method: method,
            path: path,
            bodyData: encode(body),
            options: options,
            rawResponse: false,
            validatesServerTime: false,
        )
    }
    
    public func requestTIPNode<Body: Encodable & Sendable, Response: Decodable & Sendable>(
        path: String,
        body: Body,
        requestID: RequestOptions.RequestID,
        timeoutInterval: TimeInterval,
    ) async throws(HTTPClientError) -> Response {
        return try await execute(
            method: .post,
            path: path,
            bodyData: encode(body),
            options: RequestOptions(
                requiresAuthorization: true,
                requestID: requestID,
                timeoutInterval: timeoutInterval,
            ),
            rawResponse: true,
            validatesServerTime: false,
        )
    }
    
    /// Loads the account, and throws `.clockSkewDetected` if the clock differs from the server's.
    /// The skew is only reported to the caller, not as a fatal event.
    package func accountVerifyingClock() async throws(HTTPClientError) -> Account {
        try await execute(
            method: .get,
            path: "/safe/me",
            bodyData: nil,
            options: .default,
            rawResponse: false,
            validatesServerTime: true,
        )
    }
    
    private func encode(_ body: some Encodable) throws(HTTPClientError) -> Data {
        do {
            return try JSONEncoder.default.encode(body)
        } catch {
            throw .encodingFailed(error.localizedDescription)
        }
    }
    
    // Serialize the nonsending `body` to a sendable data to avoid racing
    public nonisolated(nonsending) func request<Response: Decodable & Sendable>(
        method: Method,
        path: String,
        body: [String: Any]? = nil,
        options: RequestOptions = .default,
    ) async throws(HTTPClientError) -> Response {
        let bodyData: Data?
        if let body {
            guard JSONSerialization.isValidJSONObject(body) else {
                throw .encodingFailed("Invalid JSON object.")
            }
            do {
                bodyData = try JSONSerialization.data(withJSONObject: body)
            } catch {
                throw .encodingFailed(error.localizedDescription)
            }
        } else {
            bodyData = nil
        }
        return try await execute(
            method: method,
            path: path,
            bodyData: bodyData,
            options: options,
            rawResponse: false,
            validatesServerTime: false,
        )
    }
    
    private func execute<Response: Decodable & Sendable>(
        method: Method,
        path: String,
        bodyData: Data?,
        options: RequestOptions,
        rawResponse: Bool,
        validatesServerTime: Bool,
    ) async throws(HTTPClientError) -> Response {
        guard lease.isActive, !Task.isCancelled else {
            throw .cancelled
        }
        let hasInvalidPathCharacters = path.unicodeScalars.contains { scalar in
            CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.controlCharacters.contains(scalar)
        }
        guard path.hasPrefix("/"), !path.hasPrefix("//"), !hasInvalidPathCharacters else {
            throw .invalidPath
        }
        
        let activeSigner: RequestSigner?
        if options.requiresAuthorization {
            guard let signer else {
                throw .missingSigner
            }
            activeSigner = signer
        } else {
            activeSigner = nil
        }
        
        let route = await hostRouter.currentRoute
        guard lease.isActive else {
            throw .cancelled
        }
        let host = route.pair.http
        guard
            let url = URL(string: "https://" + host + path),
            url.scheme == "https",
            url.host == host
        else {
            throw .invalidPath
        }
        assert(url.fragment() == nil, "Fragment not supported by signer")
        
        let requestID: String
        switch options.requestID {
        case .automatic:
            requestID = UUID().uuidString.lowercased()
        case let .custom(id):
            requestID = id.uuidString.lowercased()
        }
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method.rawValue
        if let timeoutInterval = options.timeoutInterval {
            urlRequest.timeoutInterval = timeoutInterval
        }
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.httpBody = bodyData
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue(requestID, forHTTPHeaderField: "X-Request-Id")
        clientHeaders.apply(to: &urlRequest)
        
        let requestTime = Date()
        if let activeSigner {
            let signedHeaders: RequestSigner.SignedHeaders
            do {
                signedHeaders = try activeSigner.signHeaders(
                    for: urlRequest,
                    requestID: requestID,
                    now: requestTime,
                )
            } catch {
                throw .signingFailed(error)
            }
            for (field, value) in signedHeaders.headerFields {
                urlRequest.setValue(value, forHTTPHeaderField: field)
            }
        }
        
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest, delegate: redirectDelegate)
        } catch is CancellationError {
            throw .cancelled
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw .cancelled
            }
            switch urlError.code {
            case .timedOut,
                 .cannotFindHost,
                 .cannotConnectToHost,
                 .dnsLookupFailed,
                 .resourceUnavailable,
                 .secureConnectionFailed,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot:
                await hostRouter.toggle(failingIndex: route.index)
            default:
                break
            }
            logger.error(
                category: "HTTPClient",
                message: "Request failed with transport error",
                metadata: [
                    "path": path,
                    "requestID": requestID,
                    "code": "\(urlError.code.rawValue)",
                    "description": urlError.localizedDescription,
                ],
            )
            throw .transportFailed(
                code: urlError.code.rawValue,
                description: urlError.localizedDescription,
            )
        } catch {
            let nsError = error as NSError
            logger.error(
                category: "HTTPClient",
                message: "Request failed with error",
                metadata: [
                    "path": path,
                    "requestID": requestID,
                    "code": "\(nsError.code)",
                    "description": error.localizedDescription,
                ],
            )
            throw .transportFailed(
                code: nsError.code,
                description: error.localizedDescription,
            )
        }
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw .transportFailed(
                code: URLError.badServerResponse.rawValue,
                description: "Expected HTTPURLResponse.",
            )
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            logger.error(
                category: "HTTPClient",
                message: "Request failed with unacceptable status code",
                metadata: [
                    "path": path,
                    "requestID": requestID,
                    "statusCode": "\(httpResponse.statusCode)",
                ],
            )
            await hostRouter.toggle(failingIndex: route.index)
            throw .transportFailed(
                code: URLError.badServerResponse.rawValue,
                description: "Mixin API unreachable (HTTP \(httpResponse.statusCode)).",
            )
        }
        
        let responseRequestID = httpResponse.value(forHTTPHeaderField: "X-Request-Id") ?? ""
        guard responseRequestID == requestID else {
            logger.error(
                category: "HTTPClient",
                message: "Mismatched request ID",
                metadata: [
                    "path": path,
                    "expected": requestID,
                    "actual": responseRequestID,
                ],
            )
            throw .requestIDMismatch(expected: requestID, actual: responseRequestID)
        }
        
        let envelope: ResponseEnvelope<Response>
        do {
            let decoder = JSONDecoder.default
            if rawResponse,
               (try? decoder.decode(ResponseEnvelope<EmptyResponse>.self, from: data).error) == nil
            {
                return try decoder.decode(Response.self, from: data)
            }
            envelope = try decoder.decode(ResponseEnvelope<Response>.self, from: data)
        } catch {
            logger.error(
                category: "HTTPClient",
                message: "Failed to decode response",
                metadata: [
                    "path": path,
                    "requestID": requestID,
                    "error": error.localizedDescription,
                ],
            )
            throw .decodingFailed(error.localizedDescription)
        }
        
        if let apiError = envelope.error {
            throw responseError(
                apiError,
                authorized: activeSigner != nil,
                validatesServerTime: validatesServerTime,
                path: path,
                requestID: requestID,
                requestTime: requestTime,
                xServerTime: httpResponse.value(forHTTPHeaderField: "x-server-time"),
            )
        }
        if validatesServerTime {
            let failure = TransportAuthValidator.evaluate(
                requestTime: requestTime,
                responseTime: Date(),
                xServerTime: httpResponse.value(forHTTPHeaderField: "x-server-time"),
            )
            switch failure {
            case let .clockSkewDetected(_, offset):
                throw .clockSkewDetected(offset: offset)
            case .requestDispatchDelayed:
                throw .requestDispatchDelayed
            case .internalServerError, .invalidAuthorization:
                throw .response(.internalServerError)
            case nil:
                break
            }
        }
        if let payload = envelope.data {
            return payload
        } else if let empty = EmptyResponse() as? Response {
            return empty
        } else {
            throw .decodingFailed("Response envelope contains neither data nor error.")
        }
    }
    
    func responseError(
        _ apiError: APIResponseError,
        authorized: Bool,
        validatesServerTime: Bool,
        path: String,
        requestID: String,
        requestTime: Date,
        xServerTime: String?,
    ) -> HTTPClientError {
        if apiError == .requiresUpdate, authorized {
            emitFatalEvent(.requiresUpdate)
            return .cancelled
        }
        if apiError.isUnauthorized, authorized {
            let responseTime = Date()
            let validationFailure = TransportAuthValidator.evaluate(
                requestTime: requestTime,
                responseTime: responseTime,
                xServerTime: xServerTime,
            )
            switch validationFailure {
            case .requestDispatchDelayed:
                return .requestDispatchDelayed
            case .internalServerError:
                return .response(.internalServerError)
            case let .clockSkewDetected(serverTime, offset):
                if validatesServerTime {
                    return .clockSkewDetected(offset: offset)
                }
                emitFatalEvent(.clockSkewDetected(serverTime: serverTime, offset: offset))
                return .cancelled
            case .invalidAuthorization, nil:
                emitFatalEvent(.unauthorized(path: path, requestID: requestID))
                return .unauthorized
            }
        } else {
            logger.error(
                category: "HTTPClient",
                message: "Request failed with API response error",
                metadata: [
                    "path": path,
                    "requestID": requestID,
                    "status": "\(apiError.status)",
                    "code": "\(apiError.code)",
                ],
            )
            return .response(apiError)
        }
    }
    
}

// MARK: - Fatal event observation

extension HTTPClient {
    
    /// Yields fatal events observed after subscription.
    public func fatalEvents() -> AsyncStream<FatalEvent> {
        let subscriberID = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: FatalEvent.self)
        fatalEventSubscribers[subscriberID] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeFatalEventSubscriber(id: subscriberID) }
        }
        return stream
    }
    
    private func emitFatalEvent(_ event: FatalEvent) {
        for continuation in fatalEventSubscribers.values {
            continuation.yield(event)
        }
    }
    
    private func removeFatalEventSubscriber(id: UUID) {
        fatalEventSubscribers.removeValue(forKey: id)
    }
    
}

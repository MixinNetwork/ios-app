import Foundation
import os
import MixinClient

final class BotHTTPClient: Sendable {
    
    private final class TaskDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        
        private let storedMetrics = OSAllocatedUnfairLock<URLSessionTaskMetrics?>(initialState: nil)
        
        var metrics: URLSessionTaskMetrics? {
            storedMetrics.withLock { $0 }
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void,
        ) {
            completionHandler(nil)
        }
        
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didFinishCollecting metrics: URLSessionTaskMetrics,
        ) {
            storedMetrics.withLock { $0 = metrics }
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
    
    private let signer: BotRequestSigner
    private let logger: MixinLogger
    private let userAgent: String
    private let session: URLSession
    
    init(
        signer: BotRequestSigner,
        logger: MixinLogger,
    ) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        
        self.signer = signer
        self.logger = logger
        self.userAgent = ClientHeaders.defaultUserAgent()
        self.session = URLSession(configuration: configuration)
    }
    
    deinit {
        session.finishTasksAndInvalidate()
    }
    
    func invalidate() {
        session.invalidateAndCancel()
    }
    
    func request<Response: Decodable>(
        config: BotServiceConfig,
        method: HTTPClient.Method,
        path: String,
        timeoutInterval: TimeInterval?,
    ) async throws(BotAPIError) -> Response {
        try await execute(
            config: config,
            method: method,
            path: path,
            bodyData: nil,
            timeoutInterval: timeoutInterval,
        )
    }
    
    func request<Body: Encodable, Response: Decodable>(
        config: BotServiceConfig,
        method: HTTPClient.Method,
        path: String,
        body: Body,
        timeoutInterval: TimeInterval?,
    ) async throws(BotAPIError) -> Response {
        let bodyData: Data
        do {
            bodyData = try JSONEncoder.default.encode(body)
        } catch {
            throw .encodingFailed(error.localizedDescription)
        }
        return try await execute(
            config: config,
            method: method,
            path: path,
            bodyData: bodyData,
            timeoutInterval: timeoutInterval,
        )
    }
    
    func request<Response: Decodable>(
        config: BotServiceConfig,
        method: HTTPClient.Method,
        path: String,
        parameters: [String: Any],
        timeoutInterval: TimeInterval?,
    ) async throws(BotAPIError) -> Response {
        guard JSONSerialization.isValidJSONObject(parameters) else {
            throw .encodingFailed("Invalid JSON object.")
        }
        let bodyData: Data
        do {
            bodyData = try JSONSerialization.data(withJSONObject: parameters)
        } catch {
            throw .encodingFailed(error.localizedDescription)
        }
        return try await execute(
            config: config,
            method: method,
            path: path,
            bodyData: bodyData,
            timeoutInterval: timeoutInterval,
        )
    }
    
    private func execute<Response: Decodable>(
        config: BotServiceConfig,
        method: HTTPClient.Method,
        path: String,
        bodyData: Data?,
        timeoutInterval: TimeInterval?,
    ) async throws(BotAPIError) -> Response {
        guard !Task.isCancelled else {
            throw .cancelled
        }
        let urlString = config.host + path
        guard let url = URL(string: urlString) else {
            throw .invalidPath
        }
        
        let signature = try await signer.sign(
            appID: config.botUserID,
            reloadPublicKey: false,
            method: method.rawValue,
            path: path,
            body: bodyData,
        )
        
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = method.rawValue
        if let timeoutInterval {
            urlRequest.timeoutInterval = timeoutInterval
        }
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.httpBody = bodyData
        if bodyData != nil {
            urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        urlRequest.setValue(signature.signature, forHTTPHeaderField: "MR-ACCESS-SIGN")
        urlRequest.setValue(signature.timestamp, forHTTPHeaderField: "MR-ACCESS-TIMESTAMP")
        urlRequest.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        
        let taskDelegate = TaskDelegate()
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest, delegate: taskDelegate)
        } catch is CancellationError {
            throw .cancelled
        } catch let urlError as URLError {
            if urlError.code == .cancelled {
                throw .cancelled
            }
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(urlError)",
            )
            throw .transportFailed(
                code: urlError.code.rawValue,
                description: urlError.localizedDescription,
            )
        } catch {
            let nsError = error as NSError
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(error)",
            )
            throw .transportFailed(
                code: nsError.code,
                description: error.localizedDescription,
            )
        }
        
        guard let httpResponse = response as? HTTPURLResponse else {
            let error = BotAPIError.transportFailed(
                code: URLError.badServerResponse.rawValue,
                description: "Expected HTTPURLResponse.",
            )
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(error)",
            )
            throw error
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let error = BotAPIError.unacceptableStatusCode(httpResponse.statusCode)
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(error)",
            )
            throw error
        }
        
        let envelope: ResponseEnvelope<Response>
        do {
            envelope = try JSONDecoder.default.decode(ResponseEnvelope<Response>.self, from: data)
        } catch {
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(error)",
            )
            throw .decodingFailed(error.localizedDescription)
        }
        
        if let apiError = envelope.error {
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(apiError)",
            )
            throw .response(apiError)
        }
        
        let payload: Response
        if let data = envelope.data {
            payload = data
        } else if let empty = HTTPClient.EmptyResponse() as? Response {
            payload = empty
        } else {
            let error = BotAPIError.emptyResponse
            logger.error(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) failed: \(error)",
            )
            throw error
        }
        
        if let metrics = taskDelegate.metrics, metrics.taskInterval.duration > 1 {
            let total = String(format: "%.2f", metrics.taskInterval.duration)
            let server: String
            if let transaction = metrics.transactionMetrics.last,
               let requestEnd = transaction.requestEndDate,
               let responseStart = transaction.responseStartDate
            {
                server = String(format: "%.2f", responseStart.timeIntervalSince(requestEnd)) + "s"
            } else {
                server = "unknown"
            }
            logger.warning(
                category: config.logCategory,
                message: "\(method.rawValue) \(urlString) took \(total)s, server: \(server)",
            )
        }
        return payload
    }
    
}

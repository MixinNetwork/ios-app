import Foundation
import Alamofire
import UIKit

open class MixinAPI {
    
    public typealias Result<Response: Decodable> = Swift.Result<Response, MixinAPIError>
    
    public enum Option: Sendable, Hashable {
        case authIndependent
        case disableRetryOnRequestSigningTimeout
        case requestID(String)
        case timeoutInterval(TimeInterval)
        case rawResponseObject
        case validateServerTime
    }
    
    public typealias Options = [Option]
    
    public enum PINEncryptor {
        
        static func encrypt<Response>(
            pin: String,
            tipBody: @escaping () throws -> Data,
            onFailure: @escaping (MixinAPI.Result<Response>) -> Void,
            onSuccess: @escaping (String) -> Void
        ) {
            Task {
                do {
                    let priv = try await TIP.getOrRecoverTIPPriv(pin: pin)
                    let body = try tipBody()
                    let encrypted = try await TIP.encryptTIPPIN(tipPriv: priv, target: body)
                    await MainActor.run {
                        onSuccess(encrypted)
                    }
                } catch {
                    await MainActor.run {
                        Logger.tip.error(category: "PINEncryptor", message: "Failed to encrypt: \(error)")
                        if let error = error as? MixinAPIError {
                            onFailure(.failure(error))
                        } else {
                            onFailure(.failure(.pinEncryptionFailed(error)))
                        }
                    }
                }
            }
        }
        
    }
    
    public static let userAgent = "Mixin/\(Bundle.main.shortVersionString) (iOS \(UIDevice.current.systemVersion); \(Device.current.machineName); \(Locale.current.languageCode ?? "")-\(Locale.current.regionCode ?? ""))"
    
    public static func handleRequiresUpdate() {
        AppGroupUserDefaults.requiresUpdateVersion = Bundle.main.fullVersion
        session.cancelAllRequests()
        WebSocketService.shared.disconnect()
        UploaderQueue.shared.cancelAllOperations()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: MixinService.requiresUpdateNotification, object: self)
        }
    }
    
}

extension MixinAPI {
    
    // Async version, model as parameter
    public static func request<Parameters: Encodable, Response: Decodable>(
        method: HTTPMethod,
        path: String,
        parameters: Parameters,
        options: Options = [],
        queue: DispatchQueue = .main
    ) async throws -> Response {
        guard let url = url(with: path) else {
            throw MixinAPIError.invalidPath
        }
        return try await withCheckedThrowingContinuation { continuation in
            request(makeRequest: { (session, interceptor) -> DataRequest in
                session.request(
                    url,
                    method: method,
                    parameters: parameters,
                    encoder: JSONParameterEncoder.default,
                    interceptor: interceptor,
                    requestModifier: { options.apply(to: &$0) },
                )
            }, options: options, isAsync: true, queue: queue, completion: { result in
                continuation.resume(with: result)
            })
        }
    }
    
    // Callback version, model as parameter
    @discardableResult
    public static func request<Parameters: Encodable, Response>(
        method: HTTPMethod,
        path: String,
        parameters: Parameters,
        options: Options = [],
        queue: DispatchQueue = .main,
        completion: @escaping (Result<Response>) -> Void
    ) -> Request? {
        guard let url = url(with: path) else {
            queue.async {
                completion(.failure(.invalidPath))
            }
            return nil
        }
        return request(makeRequest: { (session, interceptor) -> DataRequest in
            session.request(
                url,
                method: method,
                parameters: parameters,
                encoder: JSONParameterEncoder.default,
                interceptor: interceptor,
                requestModifier: { options.apply(to: &$0) },
            )
        }, options: options, isAsync: true, queue: queue, completion: completion)
    }
    
    // Async version, dictionary as parameter
    @discardableResult
    public static func request<Response: Decodable>(
        method: HTTPMethod,
        path: String,
        parameters: [String: Any]? = nil,
        options: Options = [],
        queue: DispatchQueue = .main
    ) async throws -> Response {
        guard let url = url(with: path) else {
            throw MixinAPIError.invalidPath
        }
        return try await withCheckedThrowingContinuation { continuation in
            request(makeRequest: { (session, interceptor) -> DataRequest in
                session.request(
                    url,
                    method: method,
                    parameters: parameters,
                    encoding: JSONEncoding.default,
                    interceptor: interceptor,
                    requestModifier: { options.apply(to: &$0) },
                )
            }, options: options, isAsync: true, queue: queue, completion: { result in
                continuation.resume(with: result)
            })
        }
    }
    
    // Callback version, dictionary as parameter
    @discardableResult
    public static func request<Response>(
        method: HTTPMethod,
        path: String,
        parameters: [String: Any]? = nil,
        options: Options = [],
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<Response>) -> Void
    ) -> Request? {
        guard let url = url(with: path) else {
            queue.async {
                completion(.failure(.invalidPath))
            }
            return nil
        }
        return request(makeRequest: { (session, interceptor) -> DataRequest in
            session.request(
                url,
                method: method,
                parameters: parameters,
                encoding: JSONEncoding.default,
                interceptor: interceptor,
                requestModifier: { options.apply(to: &$0) },
            )
        }, options: options, isAsync: true, queue: queue, completion: completion)
    }
    
    // Blocking version, model as parameter
    @discardableResult
    public static func request<Parameters: Encodable, Response>(
        method: HTTPMethod,
        path: String,
        parameters: Parameters
    ) -> MixinAPI.Result<Response> {
        guard let url = url(with: path) else {
            return .failure(.invalidPath)
        }
        return request(makeRequest: { (session, interceptor) -> DataRequest in
            session.request(
                url,
                method: method,
                parameters: parameters,
                encoder: JSONParameterEncoder.default,
                interceptor: interceptor,
            ) { (request) in
                request.timeoutInterval = requestTimeout
            }
        }, debugDescription: path)
    }
    
    // Blocking version, dictionary as parameter
    @discardableResult
    public static func request<Response>(
        method: HTTPMethod,
        path: String,
        parameters: [String: Any]? = nil
    ) -> MixinAPI.Result<Response> {
        guard let url = url(with: path) else {
            return .failure(.invalidPath)
        }
        return request(makeRequest: { (session, interceptor) -> DataRequest in
            session.request(
                url,
                method: method,
                parameters: parameters,
                encoding: JSONEncoding.default,
                interceptor: interceptor,
            ) { (request) in
                request.timeoutInterval = requestTimeout
            }
        }, debugDescription: path)
    }
    
}

extension MixinAPI {
    
    private struct ResponseObject<Response: Decodable>: Decodable {
        let data: Response?
        let error: MixinAPIResponseError?
    }
    
    private struct RawResponseObjectError: Decodable {
        let error: MixinAPIResponseError?
    }
    
    private static let session: Alamofire.Session = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 10
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let redirector = Redirector(behavior: .doNotFollow)
        let session = Alamofire.Session(configuration: config, redirectHandler: redirector)
        return session
    }()
    
    private static func url(with path: String) -> URL? {
        let string = "https://" + MixinHost.http + path
        return URL(string: string)
    }
    
    private static func request<Response>(
        makeRequest: @escaping (Alamofire.Session, AccessTokenInterceptor) -> DataRequest,
        debugDescription: String
    ) -> MixinAPI.Result<Response> {
        guard !AppGroupUserDefaults.isUpdateRequired else {
            return .failure(.response(.requiresUpdate))
        }
        let semaphore = DispatchSemaphore(value: 0)
        var result: MixinAPI.Result<Response> = .failure(.foundNilResult)
        
        let request = Self.request(makeRequest: makeRequest, options: [], isAsync: false) { (theResult: MixinAPI.Result<Response>) in
            result = theResult
            semaphore.signal()
        }
        if request != nil {
            semaphore.wait()
        }
        
        if case let .failure(error) = result, error.isTransportTimedOut {
            Logger.general.error(category: "MixinAPI", message: "Sync request timed out with: \(error), timeout: \(requestTimeout)")
        }
        
        return result
    }
    
    @discardableResult
    private static func request<Response>(
        makeRequest: @escaping (Alamofire.Session, AccessTokenInterceptor) -> DataRequest,
        options: Options,
        isAsync: Bool,
        queue: DispatchQueue = .main,
        completion: @escaping (MixinAPI.Result<Response>) -> Void
    ) -> Request? {
        guard !AppGroupUserDefaults.isUpdateRequired else {
            queue.async {
                completion(.failure(.response(.requiresUpdate)))
            }
            return nil
        }
        guard options.contains(.authIndependent) || LoginManager.shared.isLoggedIn else {
            return nil
        }
        let requestTime = Date()
        let host = MixinHost.http
        
        func serverTimeError(
            in response: HTTPURLResponse?,
            requireServerTime: Bool,
            signingTime: Date?,
        ) -> MixinAPIError? {
            let error = responseTimeError(
                xServerTime: response?.value(forHTTPHeaderField: "x-server-time"),
                requireServerTime: requireServerTime,
                signingTime: signingTime,
                responseTime: Date(),
            )
            if case .clockSkewDetected? = error {
                AppGroupUserDefaults.isClockSkewed = true
                DispatchQueue.main.async {
                    WebSocketService.shared.disconnect()
                    NotificationCenter.default.post(name: MixinService.clockSkewDetectedNotification, object: self)
                }
            }
            return error
        }
        
        func handleDeauthorization(requestID: String, response: HTTPURLResponse?) {
            switch serverTimeError(in: response, requireServerTime: true, signingTime: requestTime) {
            case .requestSigningTimeout?:
                let info: Logger.UserInfo = [
                    "options": options,
                    "interval": requestTime.timeIntervalSinceNow,
                    "isAsync": isAsync,
                    "url": response?.url?.path ?? ""
                ]
                Logger.general.info(category: "MixinAPI", message: "Request signing timeout", userInfo: info)
                if options.contains(.disableRetryOnRequestSigningTimeout) {
                    completion(.failure(.requestSigningTimeout))
                    return
                }
                let retry = request(
                    makeRequest: makeRequest,
                    options: options + [.disableRetryOnRequestSigningTimeout],
                    isAsync: isAsync,
                    queue: queue,
                    completion: completion,
                )
                if retry == nil {
                    completion(.failure(.requestSigningTimeout))
                }
            case let error?:
                completion(.failure(error))
            case nil:
                completion(.failure(.response(.unauthorized)))
                reporter.report(error: MixinServicesError.logout(isAsyncRequest: true))
                LoginManager.shared.logout(
                    reason: "API access unauthorized, request: \(response?.url?.absoluteString ?? "(null)"), id: \(requestID)"
                )
            }
        }
        
        return makeRequest(session, AccessTokenInterceptor(requestTime: requestTime))
            .validate(statusCode: 200...299)
            .responseData(queue: queue, completionHandler: { (response) in
                if options.contains(.validateServerTime),
                   let error = serverTimeError(
                       in: response.response,
                       requireServerTime: response.error == nil,
                       signingTime: nil,
                   )
                {
                    completion(.failure(error))
                    return
                }
                let requestId = response.request?.value(forHTTPHeaderField: "x-request-id") ?? ""
                let path = response.request?.url?.path ?? "(null)"
                
                switch response.result {
                case .success(let data):
                    if !requestId.isEmpty {
                        let responseRequestId = response.response?.value(forHTTPHeaderField: "x-request-id") ?? ""
                        if requestId != responseRequestId {
                            Logger.general.error(category: "MixinAPI", message: "Mismatched request id. Request path: \(response.request?.url?.path), id: \(requestId), responded header: \(response.response?.allHeaderFields)")
                            completion(.failure(.response(.internalServerError)))
                            return
                        }
                    }
                    if options.contains(.rawResponseObject) {
                        if let object = try? JSONDecoder.default.decode(RawResponseObjectError.self, from: data),
                           let error = object.error
                        {
                            switch error {
                            case .unauthorized:
                                handleDeauthorization(requestID: requestId, response: response.response)
                            case _ where error.code == MixinAPIResponseError.requiresUpdate.code:
                                handleRequiresUpdate()
                                completion(.failure(.response(error)))
                            default:
                                Logger.general.error(category: "MixinAPI", message: "Request with path: \(path), id: \(requestId), failed with error: \(error)")
                                completion(.failure(.response(error)))
                            }
                        } else {
                            do {
                                let responseObject = try JSONDecoder.default.decode(Response.self, from: data)
                                completion(.success(responseObject))
                            } catch {
                                Logger.general.error(category: "MixinAPI", message: "Request with path: \(path), id: \(requestId), failed to decode response: \(error)")
                                reporter.report(error: error)
                                completion(.failure(.unknownRawResponse))
                            }
                        }
                    } else {
                        do {
                            let responseObject = try JSONDecoder.default.decode(ResponseObject<Response>.self, from: data)
                            if let data = responseObject.data {
                                completion(.success(data))
                            } else if case .some(.unauthorized) = responseObject.error {
                                handleDeauthorization(requestID: requestId, response: response.response)
                            } else if let error = responseObject.error, error.code == MixinAPIResponseError.requiresUpdate.code {
                                handleRequiresUpdate()
                                completion(.failure(.response(error)))
                            } else if let error = responseObject.error {
                                Logger.general.error(category: "MixinAPI", message: "Request with path: \(path), id: \(requestId), failed with error: \(error)")
                                completion(.failure(.response(error)))
                            } else {
                                completion(.success(try JSONDecoder.default.decode(Response.self, from: data)))
                            }
                        } catch {
                            Logger.general.error(category: "MixinAPI", message: "Request with path: \(path), id: \(requestId), failed to decode response: \(error)")
                            reporter.report(error: error)
                            completion(.failure(.invalidJSON(error)))
                        }
                    }
                case let .failure(error):
                    Logger.general.error(category: "MixinAPI", message: "Request with path: \(path), id: \(requestId), failed with error: \(error)" )
                    if shouldToggleServer(for: error) {
                        MixinHost.toggle(currentHttpHost: host)
                    }
                    completion(.failure(.httpTransport(error)))
                }
            })
    }
    
    static func responseTimeError(
        xServerTime: String?,
        requireServerTime: Bool,
        signingTime: Date?,
        responseTime: Date,
    ) -> MixinAPIError? {
        if let signingTime, abs(responseTime.timeIntervalSince(signingTime)) > .clockSkewTolerance {
            return .requestSigningTimeout
        }
        guard let xServerTime, let nanoseconds = TimeInterval(xServerTime), nanoseconds.isFinite, nanoseconds > 0 else {
            return requireServerTime ? .response(.internalServerError) : nil
        }
        let serverTime = Date(timeIntervalSince1970: nanoseconds / TimeInterval(NSEC_PER_SEC))
        if abs(serverTime.timeIntervalSince(responseTime)) > .clockSkewTolerance {
            return .clockSkewDetected
        }
        if let signingTime, abs(serverTime.timeIntervalSince(signingTime)) > .clockSkewTolerance {
            return .requestSigningTimeout
        }
        return nil
    }
    
    private static func shouldToggleServer(for error: AFError) -> Bool {
        guard ReachabilityManger.shared.isReachable else {
            return false
        }
        if case .responseValidationFailed(.unacceptableStatusCode) = error {
            return true
        } else if let underlying = error.underlyingError {
            let nsError = underlying as NSError
            let codes = [
                NSURLErrorTimedOut,
                NSURLErrorCannotConnectToHost,
                NSURLErrorCannotFindHost,
                NSURLErrorDNSLookupFailed,
                NSURLErrorResourceUnavailable,
                NSURLErrorSecureConnectionFailed,
            ]
            return nsError.domain == NSURLErrorDomain
                && codes.contains(nsError.code)
        } else {
            return false
        }
    }
    
}

fileprivate extension Collection where Element == MixinAPI.Option {
    
    fileprivate func apply(to request: inout URLRequest) {
        for option in self {
            switch option {
            case .authIndependent, .disableRetryOnRequestSigningTimeout, .rawResponseObject, .validateServerTime:
                break
            case let .requestID(requestID):
                request.setValue(requestID, forHTTPHeaderField: "X-Request-Id")
            case let .timeoutInterval(timeoutInterval):
                request.timeoutInterval = timeoutInterval
            }
        }
    }
    
}

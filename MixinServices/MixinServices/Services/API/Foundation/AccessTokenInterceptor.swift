import UIKit
import Alamofire

struct AccessTokenInterceptor: RequestInterceptor {
    
    let requestTime: Date
    
    func adapt(_ urlRequest: URLRequest, for session: Alamofire.Session, completion: @escaping (Result<URLRequest, Error>) -> Void) {
        var request = urlRequest
        request.allHTTPHeaderFields = RequestSigning.signedHeaders(for: request, requestTime: requestTime)
        completion(.success(request))
    }
    
}

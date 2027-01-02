import Foundation

public enum TransportAuthValidator: Sendable {
    
    public enum Failure: Error, Sendable, Equatable {
        case requestDispatchDelayed // App suspension after signing
        case internalServerError // Missing x-server-time in header
        case clockSkewDetected(serverTime: Date, offset: TimeInterval)
        case invalidAuthorization
    }
    
    private static let clockSkewTolerance: TimeInterval = 60
    
    package static func evaluate(
        requestTime: Date,
        responseTime: Date,
        xServerTime: String?,
    ) -> Failure? {
        guard let xServerTime else {
            return .internalServerError
        }
        if abs(responseTime.timeIntervalSince(requestTime)) > clockSkewTolerance {
            return .requestDispatchDelayed
        }
        let serverTime: Date
        if let nanoseconds = Double(xServerTime), nanoseconds.isFinite, nanoseconds > 0 {
            serverTime = Date(timeIntervalSince1970: nanoseconds / TimeInterval(NSEC_PER_SEC))
        } else {
            return .internalServerError
        }
        let offset = serverTime.timeIntervalSince(responseTime)
        if abs(offset) > clockSkewTolerance {
            return .clockSkewDetected(serverTime: serverTime, offset: offset)
        }
        if abs(serverTime.timeIntervalSince(requestTime)) > clockSkewTolerance {
            return .requestDispatchDelayed
        }
        return nil
    }
    
}

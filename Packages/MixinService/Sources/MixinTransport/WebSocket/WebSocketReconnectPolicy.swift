import Foundation
import MixinFoundation

struct WebSocketReconnectPolicy {
    
    enum Decision {
        case stop
        case retryNow
        case retryAfter(Duration)
    }
    
    private static let mainAppRetryDelays: [Duration] = [
        .seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30),
    ]
    
    let handshakeTimeout: TimeInterval
    let connectionTimeLimit: Duration?
    
    private let process: ProcessProfile
    
    private var retryCount = 0
    
    init(process: ProcessProfile) {
        self.process = process
        switch process {
        case .notificationServiceExtension:
            handshakeTimeout = 3
            connectionTimeLimit = .seconds(5)
        case .app, .shareExtension:
            handshakeTimeout = 10
            connectionTimeLimit = nil
        }
    }
    
    mutating func didConnect() {
        if process == .app {
            retryCount = 0
        }
    }
    
    /// Resets the retry backoff so a wake event helps the app recover quickly even if an attempt is
    /// already in progress, and returns `.retryNow` only when currently waiting to reconnect.
    mutating func didReceiveWake(isWaitingToReconnect: Bool) -> Decision? {
        guard process == .app else {
            return nil
        }
        retryCount = 0
        return isWaitingToReconnect ? .retryNow : nil
    }
    
    mutating func didFail(_ error: any Error, hostChanged: Bool) -> Decision {
        switch error {
        case let WebSocketClient.ConnectionError.handshakeRejected(status):
            guard status == 408 || status == 429 || (500...599).contains(status) else {
                return .stop
            }
        case WebSocketClient.ConnectionError.authentication(.requestDispatchDelayed):
            break
        case is WebSocketClient.ConnectionError, is CancellationError:
            return .stop
        default:
            break
        }
        
        switch process {
        case .app:
            if hostChanged {
                retryCount = 0
                return .retryNow
            }
            let delay = Self.mainAppRetryDelays[retryCount]
            retryCount = min(retryCount + 1, Self.mainAppRetryDelays.count - 1)
            return .retryAfter(delay)
        case .notificationServiceExtension:
            guard retryCount == 0, (error as? URLError)?.code != .timedOut else {
                return .stop
            }
            retryCount += 1
            return .retryAfter(.milliseconds(250))
        case .shareExtension:
            return .stop
        }
    }
    
}

import Foundation
import MixinClient

@MainActor
class Call: NSObject {
    
    nonisolated static let timeoutInterval: TimeInterval = 60
    
    static let stateDidChangeNotification = Notification.Name("one.mixin.messenger.Call.StateDidChange")
    static let mutenessDidChangeNotification = Notification.Name("one.mixin.messenger.Call.MutenessDidChange")
    
    let uuid: UUID
    let uuidString: String
    let conversationId: String
    let client: MixinClient
    let rtcClient: WebRTCClient
    let isOutgoing: Bool
    
    var onEvent: ((Event) -> Void)?
    
    var state: State {
        didSet {
            guard state != oldValue else {
                return
            }
            log(.info, "state did change to: \(state)")
            onEvent?(.stateChanged(old: oldValue, new: state))
            NotificationCenter.default.post(name: Self.stateDidChangeNotification, object: self)
        }
    }
    
    var isMuted = false {
        didSet {
            rtcClient.isMuted = isMuted
            NotificationCenter.default.post(name: Self.mutenessDidChangeNotification, object: self)
            log(.info, "isMuted: \(isMuted)")
        }
    }
    
    var localizedName: String {
        didSet {
            onEvent?(.localizedNameUpdated(localizedName))
        }
    }
    
    var connectedDate: Date?
    
    var localizedState: String {
        switch state {
        case .connected:
            formattedConnectionDuration ?? state.localizedDescription
        default:
            state.localizedDescription
        }
    }
    
    var briefLocalizedState: String? {
        switch state {
        case .connected:
            formattedConnectionDuration
        case .disconnecting:
            R.string.localizable.done()
        default:
            R.string.localizable.waiting()
        }
    }
    
    private let logger: MixinLogger
    
    private weak var unansweredTimer: Timer?
    
    private var endTask: Task<Void, Never>?
    
    private var formattedConnectionDuration: String? {
        guard let date = connectedDate else {
            return nil
        }
        let duration = abs(date.timeIntervalSinceNow)
        return CallDurationFormatter.string(from: duration)
    }
    
    init(
        uuid: UUID,
        conversationID: String,
        client: MixinClient,
        isOutgoing: Bool,
        state: State,
        localizedName: String,
    ) {
        let uuidString = uuid.uuidString.lowercased()
        let logger = client.logs.call
        self.uuid = uuid
        self.uuidString = uuidString
        self.conversationId = conversationID
        self.client = client
        self.logger = logger
        self.rtcClient = WebRTCClient(
            localUserID: client.userID,
            logger: logger,
            loadTurnServers: { [client] in
                try await client.turnServers()
            },
        )
        self.isOutgoing = isOutgoing
        self.state = state
        self.localizedName = localizedName
        super.init()
    }
    
    /// Starts an outgoing call, or answers an incoming one.
    func connect() async throws {
        fatalError("Must override")
    }
    
    @discardableResult
    func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
    ) -> Task<Void, Never> {
        if let endTask {
            return endTask
        }
        state = .disconnecting
        log(.info, "End with reason: \(reason), side: \(side)")
        invalidateUnansweredTimer()
        willEnd()
        rtcClient.close(permanently: true)
        let task = Task { @MainActor in
            await self.performEnd(
                reason: reason,
                by: side,
                sendSignal: sendSignal,
                recordHistory: recordHistory,
            )
            self.onEvent?(.ended(reason: reason, side: side))
        }
        endTask = task
        return task
    }
    
    /// Ends the call because of a local failure.
    @discardableResult
    func fail() -> Task<Void, Never> {
        end(
            reason: .failed,
            by: .local,
            sendSignal: true,
            recordHistory: true,
        )
    }
    
    func log(_ level: MixinLogLevel, _ message: String) {
        logger.log(
            level: level,
            category: String(describing: type(of: self)),
            message: "[\(uuidString)] \(message)",
            metadata: [:],
        )
    }
    
    func willEnd() {
        
    }
    
    func performEnd(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
    ) async {
        fatalError("Must override")
    }
    
    // MARK: - Unanswered Timer
    
    func scheduleUnansweredTimer() {
        guard unansweredTimer == nil else {
            log(.warning, "Unanswered timer gets scheduled multiple times")
            return
        }
        unansweredTimer = Timer.scheduledTimer(
            timeInterval: Self.timeoutInterval,
            target: self,
            selector: #selector(answeringTimedOut),
            userInfo: nil,
            repeats: false,
        )
    }
    
    func invalidateUnansweredTimer() {
        unansweredTimer?.invalidate()
        unansweredTimer = nil
    }
    
    @objc private func answeringTimedOut() {
        log(.info, "Answering timed out")
        invalidateUnansweredTimer()
        end(
            reason: .cancelled,
            by: .local,
            sendSignal: true,
            recordHistory: true,
        )
    }
    
}

// MARK: - Definitions
extension Call {
    
    enum Event: Sendable {
        case stateChanged(old: State, new: State)
        case localizedNameUpdated(String)
        case ended(reason: EndedReason, side: EndedSide)
    }
    
    enum State: Sendable {
        
        case incoming
        case outgoing
        case connecting
        case connected
        case restarting
        case disconnecting
        
        var localizedDescription: String {
            switch self {
            case .incoming:
                R.string.localizable.incoming_voice_call()
            case .outgoing:
                R.string.localizable.calling()
            case .connecting:
                R.string.localizable.connecting()
            case .connected:
                R.string.localizable.connected()
            case .restarting:
                R.string.localizable.connection_unstable()
            case .disconnecting:
                R.string.localizable.disconnecting()
            }
        }
        
    }
    
    enum EndedSide: Sendable {
        case local
        case remote
    }
    
    enum EndedReason: Sendable {
        
        case busy
        case declined
        case cancelled
        case ended
        case failed
        
        init(error: CallError) {
            switch error {
            case .busy:
                self = .busy
            case .microphonePermissionDenied, .callKitBlocked:
                self = .declined
            default:
                self = .failed
            }
        }
        
    }
    
}

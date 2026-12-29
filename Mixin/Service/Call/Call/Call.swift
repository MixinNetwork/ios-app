import Foundation
import CallKit
import MixinClient

@MainActor
class Call: NSObject {
    
    static let timeoutInterval: TimeInterval = 60
    
    // userInfo dictionary contains old value for UserInfoKey.oldState
    static let stateDidChangeNotification = Notification.Name("one.mixin.messenger.Call.StateDidChange")
    
    // userInfo dictionary contains reason for UserInfoKey.endedReason, side for UserInfoKey.endedSide
    static let didEndNotification = Notification.Name("one.mixin.messenger.Call.DidEnd")
    
    static let mutenessDidChangeNotification = Notification.Name("one.mixin.messenger.Call.MutenessDidChange")
    static let localizedNameDidUpdateNotification = Notification.Name("one.mixin.messenger.Call.LocalizedNameDidUpdate")
    
    let uuid: UUID
    let uuidString: String
    let conversationId: String
    let client: MixinClient
    let logger: MixinLogger
    let rtcClient: WebRTCClient
    let isOutgoing: Bool
    
    var state: State {
        didSet {
            guard state != oldValue else {
                return
            }
            logger.info(category: "Call", message: "[\(uuidString)] state did change to: \(state)")
            emitEvent(.stateChanged(old: oldValue, new: state))
            NotificationCenter.default.post(
                name: Self.stateDidChangeNotification,
                object: self,
                userInfo: [Self.UserInfoKey.oldState: oldValue],
            )
        }
    }
    
    var isMuted = false {
        didSet {
            rtcClient.isMuted = isMuted
            NotificationCenter.default.post(name: Self.mutenessDidChangeNotification, object: self)
            logger.info(category: "Call", message: "[\(uuidString)] isMuted: \(isMuted)")
        }
    }
    
    var localizedName: String {
        didSet {
            emitEvent(.localizedNameUpdated(localizedName))
            NotificationCenter.default.post(name: Self.localizedNameDidUpdateNotification, object: self)
        }
    }
    
    var connectedDate: Date?
    
    var cxHandle: CXHandle {
        fatalError("Must override")
    }
    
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
    
    private weak var unansweredTimer: Timer?
    
    private var eventContinuations: [UUID: AsyncStream<Event>.Continuation] = [:]
    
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
    
    func events() -> AsyncStream<Event> {
        let id = UUID()
        return AsyncStream { continuation in
            eventContinuations[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.eventContinuations.removeValue(forKey: id)
                }
            }
        }
    }
    
    func emitEvent(_ event: Event) {
        for continuation in eventContinuations.values {
            continuation.yield(event)
        }
        if case .ended = event {
            let continuations = eventContinuations
            eventContinuations.removeAll()
            for continuation in continuations.values {
                continuation.finish()
            }
        }
    }
    
    func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
    ) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            end(
                reason: reason,
                by: side,
                sendSignal: sendSignal,
                recordHistory: recordHistory,
            ) {
                continuation.resume()
            }
        }
    }
    
    func end(
        reason: EndedReason,
        by side: EndedSide,
        sendSignal: Bool,
        recordHistory: Bool,
        completion: (() -> Void)?,
    ) {
        fatalError("Must override")
    }
    
    // MARK: - Unanswered Timer
    
    func scheduleUnansweredTimer() {
        guard unansweredTimer == nil else {
            logger.warning(category: "Call", message: "[\(uuidString)] Unanswered timer gets scheduled multiple times")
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
        logger.info(category: "Call", message: "[\(uuidString)] Answering timed out")
        invalidateUnansweredTimer()
        end(
            reason: .cancelled,
            by: .local,
            sendSignal: true,
            recordHistory: true,
            completion: nil,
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
        
        init(error: any Error) {
            if let error = error as? CXErrorCodeIncomingCallError,
               [.filteredByBlockList, .filteredByDoNotDisturb].contains(error.code)
            {
                self = .declined
            } else if let error = error as? CallError {
                switch error {
                case .busy:
                    self = .busy
                case .microphonePermissionDenied, .callKitBlocked:
                    self = .declined
                default:
                    self = .failed
                }
            } else {
                self = .failed
            }
        }
        
    }
    
    enum UserInfoKey {
        static let oldState = "olst"
        static let endedReason = "enre"
        static let endedSide = "ensi"
    }
    
    typealias Completion = @MainActor ((any Error)?) -> Void
    
}

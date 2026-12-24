import Foundation
import WebRTC
import MixinClient

protocol WebRTCClientDelegate: AnyObject {
    @MainActor func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate)
    @MainActor func webRTCClientDidConnected(_ client: WebRTCClient)
    @MainActor func webRTCClientDidDisconnected(_ client: WebRTCClient)
    @MainActor func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState)
    
    // Group call only (called on WebRTC signaling thread)
    func webRTCClient(_ client: WebRTCClient, cachedSenderPublicKeyForUserWith userID: String, sessionID: String) -> Data?
    @MainActor func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool)
}

final class WebRTCClient: NSObject, @unchecked Sendable {
    
    private static let audioID = "audio0"
    private static let streamID = "stream0"
    
    private typealias Session = UInt
    
    @MainActor weak var delegate: (any WebRTCClientDelegate)?
    
    @MainActor var isMuted = false {
        didSet {
            audioTrack?.isEnabled = !isMuted
        }
    }
    
    @MainActor private(set) var trackDisabledUserIds: Set<String> = []
    
    private let localUserID: String
    private let logger: MixinLogger
    private let loadTurnServers: @Sendable () async throws -> [TURNServerResponse]
    private let queue = DispatchQueue(label: "one.mixin.messenger.WebRTCClient", qos: .userInitiated)
    
    @MainActor private var session: Session? = 0
    @MainActor private var peerConnection: RTCPeerConnection?
    @MainActor private var pendingConnectionTask: Task<RTCPeerConnection?, Never>?
    @MainActor private var audioTrack: RTCAudioTrack?
    @MainActor private var pendingCandidates: [RTCIceCandidate] = []
    @MainActor private var rtpSender: RTCRtpSender?
    
    // Access on self.queue
    private var rtpReceivers: [String: RTCRtpReceiver] = [:]
    private var tracksUserID: [String: String] = [:]
    private nonisolated(unsafe) weak var receiverDelegate: (any WebRTCClientDelegate)?
    
    @MainActor
    init(
        localUserID: String,
        logger: MixinLogger,
        loadTurnServers: @escaping @Sendable () async throws -> [TURNServerResponse],
    ) {
        self.localUserID = localUserID
        self.logger = logger
        self.loadTurnServers = loadTurnServers
        super.init()
    }
    
    @MainActor
    func setDelegate(_ delegate: (any WebRTCClientDelegate)?) {
        self.delegate = delegate
        self.receiverDelegate = delegate
    }
    
    @MainActor
    func offer(key: Data?, restartIce: Bool) async throws(CallError) -> String {
        guard let connection = await loadPeerConnection(key: key) else {
            throw .invalidState(description: "PeerConnection unavailable")
        }
        if restartIce {
            connection.restartIce()
        }
        let mandatoryConstraints: [String: String]
        if restartIce {
            mandatoryConstraints = [kRTCMediaConstraintsIceRestart: kRTCMediaConstraintsValueTrue]
        } else {
            mandatoryConstraints = [:]
        }
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: mandatoryConstraints,
            optionalConstraints: nil,
        )
        let sdp: RTCSessionDescription
        do {
            sdp = try await withCheckedThrowingContinuation { continuation in
                connection.offer(for: constraints) { description, error in
                    if let description {
                        continuation.resume(returning: description)
                    } else {
                        continuation.resume(throwing: CallError.offerConstruction(error))
                    }
                }
            }
        } catch let error as CallError {
            throw error
        } catch {
            throw .offerConstruction(error)
        }
        guard let json = sdp.jsonString else {
            throw .offerConstruction(nil)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.setLocalDescription(sdp) { _ in
                continuation.resume()
            }
        }
        addPendingCandidates(to: connection)
        return json
    }
    
    @MainActor
    func answer() async throws(CallError) -> String {
        guard let connection = await loadPeerConnection(key: nil) else {
            throw .invalidState(description: "PeerConnection unavailable")
        }
        let constraints = RTCMediaConstraints(mandatoryConstraints: [:], optionalConstraints: nil)
        let sdp: RTCSessionDescription
        do {
            sdp = try await withCheckedThrowingContinuation { continuation in
                connection.answer(for: constraints) { description, error in
                    if let description {
                        continuation.resume(returning: description)
                    } else {
                        continuation.resume(throwing: CallError.answerConstruction(error))
                    }
                }
            }
        } catch let error as CallError {
            throw error
        } catch {
            throw .answerConstruction(error)
        }
        guard let json = sdp.jsonString else {
            throw .answerConstruction(nil)
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.setLocalDescription(sdp) { _ in
                continuation.resume()
            }
        }
        addPendingCandidates(to: connection)
        return json
    }
    
    @MainActor
    func setRemoteSDP(_ sdp: RTCSessionDescription) async throws {
        guard let connection = await loadPeerConnection(key: nil) else {
            throw CallError.invalidState(description: "PeerConnection unavailable")
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.setRemoteDescription(sdp) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
    
    @MainActor
    func addRemoteCandidate(_ candidate: RTCIceCandidate) {
        if let connection = peerConnection {
            addCandidate(candidate, to: connection)
        } else {
            pendingCandidates.append(candidate)
        }
    }
    
    @MainActor
    func setFrameEncryptorKey(_ key: Data) {
        guard let sender = rtpSender else {
            logger.error(category: "WebRTCClient", message: "Set encrypt key: \(key.count) bytes but finds no sender")
            return
        }
        sender.setFrameEncryptorKey(key)
        logger.info(category: "WebRTCClient", message: "Set encrypt key: \(key.count) bytes for myself")
    }
    
    func setFrameDecryptorKey(
        _ key: Data?,
        forReceiverWith userID: String,
        sessionID: String,
        completion: @escaping @MainActor (_ isTrackEnabled: Bool) -> Void,
    ) {
        let logger = self.logger
        queue.async { [weak self] in
            guard let self else {
                return
            }
            let streamID = StreamId(userId: userID, sessionId: sessionID).rawValue
            logger.info(category: "WebRTCClient", message: "Set decrypt key: \(key?.count ?? -1) bytes for uid: \(userID), sid: \(sessionID)")
            guard let receiver = self.rtpReceivers[streamID] else {
                logger.warning(category: "WebRTCClient", message: "No such receiver")
                return
            }
            let hasKey: Bool
            if let key {
                hasKey = true
                receiver.setFrameDecryptorKey(key)
            } else {
                hasKey = false
            }
            receiver.track?.isEnabled = hasKey
            Task { @MainActor [weak self] in
                if hasKey {
                    _ = self?.trackDisabledUserIds.remove(userID)
                } else {
                    _ = self?.trackDisabledUserIds.insert(userID)
                }
                completion(hasKey)
            }
        }
    }
    
    @MainActor
    func audioLevels(completion: @escaping @MainActor ([String: Double]) -> Void) {
        let isAudioTrackEnabled = audioTrack?.isEnabled ?? false
        let localUserID = self.localUserID
        peerConnection?.statistics { [weak self] report in
            guard let self else {
                return
            }
            self.queue.async {
                var audioLevels: [String: Double] = [:]
                for statistic in report.statistics.values {
                    switch statistic.type {
                    case "inbound-rtp":
                        if let trackID = statistic.values["trackIdentifier"] as? String,
                           let userID = self.tracksUserID[trackID],
                           let level = statistic.values["audioLevel"] as? Double
                        {
                            audioLevels[userID] = level
                        }
                    case "media-source":
                        if isAudioTrackEnabled, let level = statistic.values["audioLevel"] as? Double {
                            audioLevels[localUserID] = level
                        } else {
                            audioLevels[localUserID] = 0
                        }
                    default:
                        break
                    }
                }
                Task { @MainActor in
                    completion(audioLevels)
                }
            }
        }
    }
    
    @MainActor
    func close(permanently: Bool) {
        guard let oldSession = session else {
            return
        }
        if permanently {
            session = nil
        } else {
            let newSession = oldSession + 1
            session = newSession
            logger.info(category: "WebRTCClient", message: "Closed with new session: \(newSession)")
        }
        pendingConnectionTask?.cancel()
        pendingConnectionTask = nil
        peerConnection?.close()
        peerConnection = nil
        audioTrack = nil
        rtpSender = nil
        pendingCandidates = []
        queue.async { [weak self] in
            self?.rtpReceivers = [:]
            self?.tracksUserID = [:]
        }
    }
    
    @MainActor
    private func addCandidate(_ candidate: RTCIceCandidate, to connection: RTCPeerConnection) {
        let logger = self.logger
        connection.add(candidate) { error in
            if let error {
                logger.error(category: "WebRTCClient", message: "Failed to add candidate: \(error)")
            }
        }
    }
    
    @MainActor
    private func addPendingCandidates(to connection: RTCPeerConnection) {
        guard !pendingCandidates.isEmpty else {
            return
        }
        for candidate in pendingCandidates {
            addCandidate(candidate, to: connection)
        }
        pendingCandidates = []
    }
    
    @MainActor
    private func loadPeerConnection(key: Data?) async -> RTCPeerConnection? {
        if let peerConnection {
            return peerConnection
        }
        if let pendingConnectionTask {
            return await pendingConnectionTask.value
        }
        guard let currentSession = session else {
            return nil
        }
        let task = Task<RTCPeerConnection?, Never> { @MainActor [weak self] in
            guard let self else {
                return nil
            }
            guard let iceServers = await self.loadIceServers(session: currentSession) else {
                return nil
            }
            guard self.session == currentSession, !Task.isCancelled else {
                return nil
            }
            let config = RTCConfiguration()
            config.tcpCandidatePolicy = .enabled
            config.iceTransportPolicy = .relay
            config.bundlePolicy = .maxBundle
            config.rtcpMuxPolicy = .require
            config.sdpSemantics = .unifiedPlan
            config.iceServers = iceServers
            config.continualGatheringPolicy = .gatherOnce
            
            let factory = RTCPeerConnectionFactory(
                encoderFactory: RTCDefaultVideoEncoderFactory(),
                decoderFactory: RTCDefaultVideoDecoderFactory(),
            )
            let mediaConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: [:])
            let peerConnection = factory.peerConnection(with: config, constraints: mediaConstraints, delegate: nil)
            let audioConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
            let audioSource = factory.audioSource(with: audioConstraints)
            let audioTrack = factory.audioTrack(with: audioSource, trackId: Self.audioID)
            
            let rtpSender = peerConnection?.add(audioTrack, streamIds: [Self.streamID])
            if let key {
                rtpSender?.setFrameEncryptorKey(key)
                self.logger.info(category: "WebRTCClient", message: "Set encrypt key: \(key.count) bytes for myself")
            } else {
                self.logger.warning(category: "WebRTCClient", message: "No encrypt key for myself")
            }
            peerConnection?.delegate = self
            
            guard self.session == currentSession, !Task.isCancelled else {
                peerConnection?.close()
                return nil
            }
            guard let rtpSender, let peerConnection else {
                self.logger.error(category: "WebRTCClient", message: "Failed to generate peer connection")
                return nil
            }
            if self.isMuted {
                audioTrack.isEnabled = false
            }
            self.rtpSender = rtpSender
            self.peerConnection = peerConnection
            self.audioTrack = audioTrack
            return peerConnection
        }
        pendingConnectionTask = task
        let result = await task.value
        if pendingConnectionTask == task {
            pendingConnectionTask = nil
        }
        return result
    }
    
    @MainActor
    private func loadIceServers(session: Session) async -> [RTCIceServer]? {
        while !Task.isCancelled && self.session == session {
            logger.info(category: "WebRTCClient", message: "Fetch ICE Server, session: \(session)")
            do {
                let servers = try await loadTurnServers()
                return servers.map {
                    RTCIceServer(urlStrings: [$0.url], username: $0.username, credential: $0.credential)
                }
            } catch {
                if MixinClientError.isLifecycleInterruption(error) {
                    logger.warning(category: "WebRTCClient", message: "Abort ICE Server fetching due to lifecycle interruption, session: \(session)")
                    return nil
                }
                logger.error(category: "WebRTCClient", message: "ICE Server fetching fails: \(error), session: \(session)")
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return nil
                }
            }
        }
        logger.warning(category: "WebRTCClient", message: "Abort ICE Server fetching, session: \(session)")
        return nil
    }
    
}

extension WebRTCClient: RTCPeerConnectionDelegate {
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        let logger = self.logger
        queue.async { [weak self] in
            let receiver = self?.rtpReceivers[stream.streamId].debugDescription ?? "(nil)"
            logger.info(category: "WebRTCClient", message: "PeerConnection: \(peerConnection) didAdd: \(stream.streamId), receiver: \(receiver)")
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        let logger = self.logger
        queue.async { [weak self] in
            let receiver = self?.rtpReceivers[stream.streamId].debugDescription ?? "(nil)"
            logger.info(category: "WebRTCClient", message: "PeerConnection: \(peerConnection) didRemove: \(stream.streamId), receiver: \(receiver)")
        }
    }
    
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            self.delegate?.webRTCClient(self, didChangeIceConnectionStateTo: newState)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            self.delegate?.webRTCClient(self, didGenerateLocalCandidate: candidate)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCPeerConnectionState) {
        switch newState {
        case .connected:
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                self.delegate?.webRTCClientDidConnected(self)
            }
        case .disconnected:
            Task { @MainActor [weak self] in
                guard let self else {
                    return
                }
                self.delegate?.webRTCClientDidDisconnected(self)
            }
        default:
            break
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        let rawStreamIDs = mediaStreams.map(\.streamId)
        logger.info(category: "WebRTCClient", message: "RtpReceiver: \(rtpReceiver) comes with streams: \(rawStreamIDs)")
        let streamIDs = rawStreamIDs
            .compactMap(StreamId.init(rawValue:))
            .filter { $0.userId != localUserID }
        assert(streamIDs.count <= 1)
        guard let id = streamIDs.first else {
            return
        }
        let cachedKey = receiverDelegate?.webRTCClient(
            self,
            cachedSenderPublicKeyForUserWith: id.userId,
            sessionID: id.sessionId,
        )
        let needsDecryptorKey = cachedKey == nil
        if let cachedKey {
            rtpReceiver.setFrameDecryptorKey(cachedKey)
            logger.info(category: "WebRTCClient", message: "Set cached decrypt key: \(cachedKey.count) bytes for stream: \(id)")
        } else {
            logger.info(category: "WebRTCClient", message: "No cached decrypt key for stream: \(id); resolving asynchronously")
        }
        if let track = rtpReceiver.track {
            track.isEnabled = !needsDecryptorKey
        }
        queue.async { [weak self] in
            guard let self else {
                return
            }
            self.rtpReceivers[id.rawValue] = rtpReceiver
            if let trackID = rtpReceiver.track?.trackId {
                self.tracksUserID[trackID] = id.userId
            }
        }
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            if needsDecryptorKey {
                _ = self.trackDisabledUserIds.insert(id.userId)
            }
            self.delegate?.webRTCClient(self, didAddReceiverWith: id, needsDecryptorKey: needsDecryptorKey)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver) {
        let logger = self.logger
        queue.async { [weak self] in
            logger.info(category: "WebRTCClient", message: "RtpReceiver: \(rtpReceiver) did remove")
            guard let self else {
                return
            }
            self.rtpReceivers.filter { _, value in
                value == rtpReceiver
            }.forEach { key, _ in
                logger.info(category: "WebRTCClient", message: "Removed receiver for: \(key)")
                self.rtpReceivers.removeValue(forKey: key)
            }
        }
    }
    
}

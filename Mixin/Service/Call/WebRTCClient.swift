import Foundation
import os
import WebRTC
import MixinClient

@MainActor
final class WebRTCFileLogger {
    
    private(set) var isEnabled = false
    
    private var fileLogger: RTCFileLogger?
    
    func setEnabled(_ enabled: Bool, directory: URL) {
        guard isEnabled != enabled else {
            return
        }
        isEnabled = enabled
        if enabled {
            if fileLogger == nil {
                try? FileManager.default.createDirectory(
                    at: directory,
                    withIntermediateDirectories: true,
                    attributes: nil,
                )
                RTCSetMinDebugLogLevel(.warning)
                let logger = RTCFileLogger(
                    dirPath: directory.path,
                    maxFileSize: UInt(2 * bytesPerMegaByte),
                    rotationType: .typeApp,
                )
                logger.severity = .warning
                logger.start()
                fileLogger = logger
            }
        } else if let logger = fileLogger {
            RTCSetMinDebugLogLevel(.none)
            logger.stop()
            fileLogger = nil
        }
    }
    
}

protocol WebRTCClientDelegate: AnyObject {
    @MainActor func webRTCClient(_ client: WebRTCClient, didGenerateLocalCandidate candidate: RTCIceCandidate)
    @MainActor func webRTCClientDidConnected(_ client: WebRTCClient)
    @MainActor func webRTCClient(_ client: WebRTCClient, didChangeIceConnectionStateTo newState: RTCIceConnectionState)
    
    // Group call only (called on WebRTC signaling thread)
    func webRTCClient(_ client: WebRTCClient, cachedSenderPublicKeyForUserWith userID: String, sessionID: String) -> Data?
    @MainActor func webRTCClient(_ client: WebRTCClient, didAddReceiverWith streamID: StreamId, needsDecryptorKey: Bool)
}

final class WebRTCClient: NSObject, @unchecked Sendable {
    
    private struct ReceiverState: @unchecked Sendable {
        var rtpReceivers: [String: RTCRtpReceiver] = [:]
        var tracksUserID: [String: String] = [:]
        weak var activePeerConnection: RTCPeerConnection?
        weak var delegate: (any WebRTCClientDelegate)?
    }
    
    private struct BuiltPeerConnection: @unchecked Sendable {
        let peerConnection: RTCPeerConnection
        let audioTrack: RTCAudioTrack
        let rtpSender: RTCRtpSender
    }
    
    private static let audioID = "audio0"
    private static let streamID = "stream0"
    
    @MainActor weak var delegate: (any WebRTCClientDelegate)?
    
    @MainActor var isMuted = false {
        didSet {
            audioTrack?.isEnabled = !isMuted
        }
    }
    
    private let localUserID: String
    private let logger: MixinLogger
    private let loadTurnServers: @Sendable () async throws -> [TURNServerResponse]
    private let receiverState = OSAllocatedUnfairLock(initialState: ReceiverState())
    
    @MainActor private var isClosed = false
    @MainActor private var peerConnection: RTCPeerConnection?
    @MainActor private var pendingConnectionTask: Task<RTCPeerConnection?, Never>?
    @MainActor private var audioTrack: RTCAudioTrack?
    @MainActor private var pendingCandidates: [RTCIceCandidate] = []
    @MainActor private var rtpSender: RTCRtpSender?
    @MainActor private var frameEncryptorKey: Data?
    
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
        receiverState.withLock { $0.delegate = delegate }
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
        guard peerConnection === connection else {
            throw .invalidState(description: "PeerConnection closed during offer")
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
        guard peerConnection === connection else {
            throw .invalidState(description: "PeerConnection closed during answer")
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
        frameEncryptorKey = key
        guard let sender = rtpSender else {
            logger.error(category: "WebRTCClient", message: "Set encrypt key: \(key.count) bytes but finds no sender")
            return
        }
        sender.setFrameEncryptorKey(key)
        logger.info(category: "WebRTCClient", message: "Set encrypt key: \(key.count) bytes for myself")
    }
    
    @MainActor
    @discardableResult
    func setFrameDecryptorKey(
        _ key: Data?,
        forReceiverWith userID: String,
        sessionID: String,
    ) -> Bool? {
        let streamID = StreamId(userId: userID, sessionId: sessionID).rawValue
        logger.info(category: "WebRTCClient", message: "Set decrypt key: \(key?.count ?? -1) bytes for uid: \(userID), sid: \(sessionID)")
        guard let receiver = receiverState.withLock({ $0.rtpReceivers[streamID] }) else {
            logger.warning(category: "WebRTCClient", message: "No such receiver")
            return nil
        }
        let hasKey: Bool
        if let key {
            hasKey = true
            receiver.setFrameDecryptorKey(key)
        } else {
            hasKey = false
        }
        receiver.track?.isEnabled = hasKey
        return hasKey
    }
    
    @MainActor
    func audioLevels(completion: @escaping @MainActor ([String: Double]) -> Void) {
        let isAudioTrackEnabled = audioTrack?.isEnabled ?? false
        let localUserID = self.localUserID
        peerConnection?.statistics { [weak self] report in
            guard let self else {
                return
            }
            let tracksUserID = self.receiverState.withLock(\.tracksUserID)
            var audioLevels: [String: Double] = [:]
            for statistic in report.statistics.values {
                switch statistic.type {
                case "inbound-rtp":
                    if let trackID = statistic.values["trackIdentifier"] as? String,
                       let userID = tracksUserID[trackID],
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
    
    @MainActor
    func close(permanently: Bool) {
        guard !isClosed else {
            return
        }
        isClosed = permanently
        logger.info(category: "WebRTCClient", message: "Closed, permanently: \(permanently)")
        pendingConnectionTask?.cancel()
        pendingConnectionTask = nil
        peerConnection?.delegate = nil
        peerConnection?.close()
        peerConnection = nil
        audioTrack = nil
        rtpSender = nil
        pendingCandidates = []
        receiverState.withLock { state in
            state.activePeerConnection = nil
            state.rtpReceivers.removeAll()
            state.tracksUserID.removeAll()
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
        if let key {
            frameEncryptorKey = key
        }
        if let peerConnection {
            if let key {
                setFrameEncryptorKey(key)
            }
            return peerConnection
        }
        if let pendingConnectionTask {
            let connection = await pendingConnectionTask.value
            if let connection, connection === self.peerConnection, let key {
                setFrameEncryptorKey(key)
            }
            return connection
        }
        guard !isClosed else {
            return nil
        }
        let task = Task<RTCPeerConnection?, Never> { @MainActor [weak self] in
            guard let self else {
                return nil
            }
            guard let iceServers = await self.loadIceServers() else {
                return nil
            }
            guard !Task.isCancelled else {
                return nil
            }
            let initialKey = self.frameEncryptorKey
            let initialMuted = self.isMuted
            let logger = self.logger
            let built = await Task.detached(priority: .userInitiated) {
                Self.buildPeerConnection(
                    iceServers: iceServers,
                    encryptorKey: initialKey,
                    isMuted: initialMuted,
                    logger: logger,
                )
            }.value
            guard let built else {
                self.logger.error(category: "WebRTCClient", message: "Failed to generate peer connection")
                return nil
            }
            guard !Task.isCancelled else {
                built.peerConnection.close()
                return nil
            }
            if let latestKey = self.frameEncryptorKey, latestKey != initialKey {
                built.rtpSender.setFrameEncryptorKey(latestKey)
                self.logger.info(category: "WebRTCClient", message: "Set encrypt key: \(latestKey.count) bytes for myself")
            }
            built.audioTrack.isEnabled = !self.isMuted
            self.rtpSender = built.rtpSender
            self.peerConnection = built.peerConnection
            self.audioTrack = built.audioTrack
            self.receiverState.withLock { state in
                state.activePeerConnection = built.peerConnection
            }
            built.peerConnection.delegate = self
            return built.peerConnection
        }
        pendingConnectionTask = task
        let result = await task.value
        if pendingConnectionTask == task {
            pendingConnectionTask = nil
        }
        return result
    }
    
    private nonisolated static func buildPeerConnection(
        iceServers: [RTCIceServer],
        encryptorKey: Data?,
        isMuted: Bool,
        logger: MixinLogger,
    ) -> BuiltPeerConnection? {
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
        guard let peerConnection = factory.peerConnection(with: config, constraints: mediaConstraints, delegate: nil) else {
            return nil
        }
        let audioConstraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let audioSource = factory.audioSource(with: audioConstraints)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: Self.audioID)
        audioTrack.isEnabled = !isMuted
        guard let rtpSender = peerConnection.add(audioTrack, streamIds: [Self.streamID]) else {
            peerConnection.close()
            return nil
        }
        if let encryptorKey {
            rtpSender.setFrameEncryptorKey(encryptorKey)
            logger.info(category: "WebRTCClient", message: "Set encrypt key: \(encryptorKey.count) bytes for myself")
        } else {
            logger.warning(category: "WebRTCClient", message: "No encrypt key for myself")
        }
        return BuiltPeerConnection(
            peerConnection: peerConnection,
            audioTrack: audioTrack,
            rtpSender: rtpSender,
        )
    }
    
    @MainActor
    private func loadIceServers() async -> [RTCIceServer]? {
        while !Task.isCancelled {
            logger.info(category: "WebRTCClient", message: "Fetch ICE Server")
            do {
                let servers = try await loadTurnServers()
                return servers.map {
                    RTCIceServer(urlStrings: [$0.url], username: $0.username, credential: $0.credential)
                }
            } catch {
                if MixinClientError.isLifecycleInterruption(error) {
                    logger.warning(category: "WebRTCClient", message: "Abort ICE Server fetching due to lifecycle interruption")
                    return nil
                }
                logger.error(category: "WebRTCClient", message: "ICE Server fetching fails: \(error)")
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return nil
                }
            }
        }
        logger.warning(category: "WebRTCClient", message: "Abort ICE Server fetching")
        return nil
    }
    
}

extension WebRTCClient: RTCPeerConnectionDelegate {
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        let receiver = receiverState.withLock { $0.rtpReceivers[stream.streamId] }?.debugDescription ?? "(nil)"
        logger.info(category: "WebRTCClient", message: "PeerConnection: \(peerConnection) didAdd: \(stream.streamId), receiver: \(receiver)")
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        let receiver = receiverState.withLock { $0.rtpReceivers[stream.streamId] }?.debugDescription ?? "(nil)"
        logger.info(category: "WebRTCClient", message: "PeerConnection: \(peerConnection) didRemove: \(stream.streamId), receiver: \(receiver)")
    }
    
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        Task { @MainActor [weak self, weak peerConnection] in
            guard let self, let peerConnection, self.peerConnection === peerConnection else {
                return
            }
            self.delegate?.webRTCClient(self, didChangeIceConnectionStateTo: newState)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {
        
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        Task { @MainActor [weak self, weak peerConnection] in
            guard let self, let peerConnection, self.peerConnection === peerConnection else {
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
        guard newState == .connected else {
            return
        }
        Task { @MainActor [weak self, weak peerConnection] in
            guard let self, let peerConnection, self.peerConnection === peerConnection else {
                return
            }
            self.delegate?.webRTCClientDidConnected(self)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        let isCurrentConnection = receiverState.withLock { $0.activePeerConnection === peerConnection }
        guard isCurrentConnection else {
            return
        }
        let rawStreamIDs = mediaStreams.map(\.streamId)
        logger.info(category: "WebRTCClient", message: "RtpReceiver: \(rtpReceiver) comes with streams: \(rawStreamIDs)")
        let streamIDs = rawStreamIDs
            .compactMap(StreamId.init(rawValue:))
            .filter { $0.userId != localUserID }
        assert(streamIDs.count <= 1)
        guard let id = streamIDs.first else {
            return
        }
        let delegate = receiverState.withLock(\.delegate)
        let cachedKey = delegate?.webRTCClient(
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
        let stored = receiverState.withLock { state -> Bool in
            guard state.activePeerConnection === peerConnection else {
                return false
            }
            state.rtpReceivers[id.rawValue] = rtpReceiver
            if let trackID = rtpReceiver.track?.trackId {
                state.tracksUserID[trackID] = id.userId
            }
            return true
        }
        guard stored else {
            return
        }
        Task { @MainActor [weak self, weak peerConnection] in
            guard let self, let peerConnection, self.peerConnection === peerConnection else {
                return
            }
            self.delegate?.webRTCClient(self, didAddReceiverWith: id, needsDecryptorKey: needsDecryptorKey)
        }
    }
    
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove rtpReceiver: RTCRtpReceiver) {
        logger.info(category: "WebRTCClient", message: "RtpReceiver: \(rtpReceiver) did remove")
        let removedKeys = receiverState.withLock { state -> [String] in
            guard state.activePeerConnection === peerConnection else {
                return []
            }
            let keys = state.rtpReceivers.compactMap { key, value in
                value == rtpReceiver ? key : nil
            }
            for key in keys {
                state.rtpReceivers.removeValue(forKey: key)
            }
            if let trackID = rtpReceiver.track?.trackId {
                state.tracksUserID.removeValue(forKey: trackID)
            }
            return keys
        }
        for key in removedKeys {
            logger.info(category: "WebRTCClient", message: "Removed receiver for: \(key)")
        }
    }
    
}

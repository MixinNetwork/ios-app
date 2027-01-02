import Foundation
import MixinFoundation
import Network
import MixinClient

final class DeviceTransferServer {
    
    enum ConnectionRejectedReason {
        case mismatchedUser
        case mismatchedCode
    }
    
    enum State {
        case idle
        case listening(hostname: String, port: UInt16)
        case transfer(progress: Double, speed: String)
        case closed(DeviceTransferClosedReason)
    }
    
    let code: UInt16 = .random(in: 0...999)
    let key: DeviceTransferKey
    
    // Access on the private `queue`
    @Published private(set) var state: State = .idle
    
    // Access on main queue
    @Published private(set) var lastConnectionRejectedReason: ConnectionRejectedReason?
    
    private let client: MixinClient
    private let queue = DispatchQueue(label: "one.mixin.messenger.DeviceTransferServer")
    private let dataLoaderQueue = DispatchQueue(label: "one.mixin.messenger.DeviceTransferServer.Loader")
    private let speedInspector = NetworkSpeedInspector()
    private let maxMemoryConsumption = 10 * Int(bytesPerMegaByte)
    private let maxWaitingTimeIntervalUntilContentProcessed: TimeInterval = 10
    
    // Access on the private `queue`
    private var listener: NWListener?
    private var connection: NWConnection?
    
    private weak var speedInspectingTimer: Timer?
    
    private var opaquePointer: UnsafeMutableRawPointer {
        Unmanaged<DeviceTransferServer>.passUnretained(self).toOpaque()
    }
    
    init(client: MixinClient) throws(CryptoError) {
        self.client = client
        key = try DeviceTransferKey()
        DeviceTransferProtocol.setLogger(client.logs.general)
        client.logs.general.info(category: "DeviceTransferServer", message: "\(opaquePointer) init")
    }
    
    deinit {
        client.logs.general.info(category: "DeviceTransferServer", message: "\(opaquePointer) deinit")
    }
    
}

// MARK: - Listening Connection
extension DeviceTransferServer {
    
    func startListening(onFailure: @escaping (Error) -> Void) {
        let logger = client.logs.general
        queue.async { [weak self, logger] in
            guard self?.listener == nil else {
                logger.warning(category: "DeviceTransferServer", message: "Listener inited")
                return
            }
            
            let listener: NWListener
            do {
                listener = try NWListener(using: .deviceTransfer)
            } catch {
                onFailure(error)
                return
            }
            
            listener.stateUpdateHandler = { [unowned listener, logger] state in
                switch state {
                case .ready:
                    do {
                        let hostname = try NetworkInterface.firstEthernetHostname()
                        switch (self, listener.port) {
                        case (nil, _):
                            logger.warning(category: "DeviceTransferServer", message: "Listener ready after server deinited")
                        case (_, nil):
                            logger.warning(category: "DeviceTransferServer", message: "Listener ready without a port")
                        case let (.some(self), .some(port)):
                            logger.info(category: "DeviceTransferServer", message: "Listening on [\(hostname)]:\(port.rawValue)")
                            self.state = .listening(hostname: hostname, port: port.rawValue)
                        }
                    } catch {
                        logger.warning(category: "DeviceTransferServer", message: "Listener ready without a hostname")
                        self?.state = .closed(.exception(.failed(error)))
                    }
                case let .failed(error), let .waiting(error):
                    logger.warning(category: "DeviceTransferServer", message: "Not listening: \(error)")
                case .setup:
                    logger.info(category: "DeviceTransferServer", message: "Setting up listener")
                case .cancelled:
                    logger.info(category: "DeviceTransferServer", message: "Listener cancelled")
                @unknown default:
                    break
                }
            }
            listener.newConnectionHandler = { [unowned listener] connection in
                listener.cancel()
                if let self {
                    if listener === self.listener {
                        self.listener = nil
                    }
                    self.startNewConnection(connection)
                }
            }
            
            if let self {
                self.listener = listener
                listener.start(queue: self.queue)
            }
        }
    }
    
    func stopListening() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }
    
}

// MARK: - Speed Inspecting
extension DeviceTransferServer {
    
    private func startSpeedInspecting() {
        assert(Thread.isMainThread)
        speedInspectingTimer?.invalidate()
        speedInspector.clear()
        speedInspectingTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, logger = client.logs.general] timer in
            guard let self else {
                logger.warning(category: "DeviceTransferServer", message: "Timer fired after deinited")
                return
            }
            let speed = self.speedInspector.drain()
            self.queue.async {
                if case let .transfer(progress, _) = self.state {
                    self.state = .transfer(progress: progress, speed: speed)
                }
            }
        }
    }
    
    private func stopSpeedInspecting() {
        assert(Thread.isMainThread)
        speedInspectingTimer?.invalidate()
    }
    
}

// MARK: - Signaling
extension DeviceTransferServer {
    
    func consumeLastConnectionBlockedReason() {
        assert(Thread.isMainThread)
        lastConnectionRejectedReason = nil
    }
    
    private func stop(reason: DeviceTransferClosedReason) {
        dispatchPrecondition(condition: .onQueue(queue))
        client.logs.general.info(category: "DeviceTransferServer", message: "Stop with reason: \(reason)")
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        DispatchQueue.main.sync(execute: stopSpeedInspecting)
        switch reason {
        case .finished:
            state = .closed(.finished)
        case .exception(let error):
            state = .closed(.exception(error))
        }
    }
    
    private func rejectCurrentConnection(reason: ConnectionRejectedReason) {
        dispatchPrecondition(condition: .onQueue(queue))
        DispatchQueue.main.sync {
            self.lastConnectionRejectedReason = reason
        }
        if let connection {
            connection.cancel()
            self.connection = nil
        }
        startListening { error in
            self.client.logs.general.error(category: "DeviceTransferServer", message: "Failed to start listening after connection rejected")
            self.state = .closed(.exception(.failed(error)))
        }
    }
    
    private func startNewConnection(_ connection: NWConnection) {
        dispatchPrecondition(condition: .onQueue(queue))
        let logger = client.logs.general
        guard self.connection == nil else {
            logger.warning(category: "DeviceTransferServer", message: "New connection cancelled")
            connection.cancel()
            return
        }
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, logger] state in
            switch state {
            case .setup:
                logger.info(category: "DeviceTransferServer", message: "Setting up new connection")
            case .waiting(let error):
                logger.warning(category: "DeviceTransferServer", message: "Waiting: \(error)")
            case .preparing:
                logger.info(category: "DeviceTransferServer", message: "Preparing new connection")
            case .ready:
                logger.info(category: "DeviceTransferServer", message: "Connection ready")
                if let self {
                    self.continueReceiving(connection: connection)
                    DispatchQueue.main.async(execute: self.startSpeedInspecting)
                }
            case .failed(let error):
                logger.warning(category: "DeviceTransferServer", message: "Failed: \(error)")
                self?.stop(reason: .exception(.failed(error)))
            case .cancelled:
                logger.info(category: "DeviceTransferServer", message: "Connection cancelled")
            @unknown default:
                break
            }
        }
        connection.start(queue: queue)
    }
    
    private func continueReceiving(connection: NWConnection) {
        connection.receiveMessage { [weak self, logger = client.logs.general] completeContent, contentContext, isComplete, error in
            guard let self else {
                logger.warning(category: "DeviceTransferServer", message: "Receiving message after server deinited")
                return
            }
            dispatchPrecondition(condition: .onQueue(self.queue))
            
            guard
                let content = completeContent,
                let message = contentContext?.protocolMetadata(definition: DeviceTransferProtocol.definition) as? NWProtocolFramer.Message
            else {
                switch error {
                case .posix(.ECANCELED):
                    client.logs.general.info(category: "DeviceTransferServer", message: "Stop receiving on cancellation")
                case .some(let error):
                    client.logs.general.error(category: "DeviceTransferServer", message: "Stop receiving on: \(error)")
                case .none:
                    client.logs.general.warning(category: "DeviceTransferServer", message: "Stop receiving with content: \(completeContent?.count ?? -1), context: \(String(describing: contentContext)), complete: \(isComplete)")
                }
                return
            }
            
            if let header = message[DeviceTransferProtocol.MessageKey.header] as? DeviceTransferHeader {
                switch header.type {
                case .command:
                    let firstHMACIndex = content.endIndex.advanced(by: -DeviceTransferProtocol.hmacDataCount)
                    let encryptedData = content[..<firstHMACIndex]
                    let remoteHMAC = content[firstHMACIndex...]
                    let localHMAC = HMACSHA256.mac(for: encryptedData, using: self.key.hmac)
                    guard localHMAC == remoteHMAC else {
                        self.stop(reason: .exception(.mismatchedHMAC(local: localHMAC, remote: remoteHMAC)))
                        return
                    }
                    do {
                        let decryptedData = try AESCBCCryptor.decrypt(ivPrefixedCiphertext: encryptedData, key: self.key.aes)
                        let command = try JSONDecoder.default.decode(DeviceTransferCommand.self, from: decryptedData)
                        self.handle(command: command, on: connection)
                    } catch {
                        client.logs.general.error(category: "DeviceTransferServer", message: "Unable to decode the command: \(error)")
                    }
                case .message:
                    client.logs.general.warning(category: "DeviceTransferServer", message: "Received a message from remote")
                case .file:
                    client.logs.general.warning(category: "DeviceTransferServer", message: "Received a file from remote")
                }
            } else {
                client.logs.general.warning(category: "DeviceTransferServer", message: "Received data without a header")
            }
            
            if let error {
                client.logs.general.error(category: "DeviceTransferServer", message: "Error receiving message: \(error)")
            } else {
                self.continueReceiving(connection: connection)
            }
        }
    }
    
    private func handle(command: DeviceTransferCommand, on connection: NWConnection) {
        dispatchPrecondition(condition: .onQueue(queue))
        switch command.action {
        case let .connect(code, userID):
            if userID != client.userID {
                rejectCurrentConnection(reason: .mismatchedUser)
            } else if code != self.code {
                rejectCurrentConnection(reason: .mismatchedCode)
            } else {
                state = .transfer(progress: 0, speed: "")
                queue.async {
                    self.startTransfer(on: connection, remotePlatform: command.platform)
                }
            }
        case .finish:
            self.stop(reason: .finished)
        case let .progress(progress):
            if case let .transfer(_, speed) = state {
                state = .transfer(progress: progress, speed: speed)
            } else {
                client.logs.general.warning(category: "DeviceTransferServer", message: "Drop progress command")
            }
        case .pull, .push, .start, .cancel:
            client.logs.general.warning(category: "DeviceTransferServer", message: "Invalid command: \(command)")
        }
    }
    
}

// MARK: - Data Transfer
extension DeviceTransferServer {
    
    private func startTransfer(on connection: NWConnection, remotePlatform: DeviceTransferPlatform) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard case .transfer = state else {
            client.logs.general.warning(category: "DeviceTransferServer", message: "Not transfering due to invalid state")
            return
        }
        let dataSource = DeviceTransferServerDataSource(
            client: client,
            key: key,
            remotePlatform: remotePlatform,
        )
        let count = dataSource.totalCount()
        let start = DeviceTransferCommand(action: .start(count))
        do {
            let data = try DeviceTransferProtocol.output(command: start, key: key)
            guard connection === self.connection else {
                stop(reason: .exception(.mismatchedConnection))
                return
            }
            connection.send(content: data, completion: .contentProcessed({ error in
                if let error {
                    self.client.logs.general.error(category: "DeviceTransferServer", message: "Error sending start command: \(error)")
                } else {
                    self.transferData(dataSource: dataSource, connection: connection)
                }
            }))
        } catch {
            client.logs.general.error(category: "DeviceTransferServer", message: "Failed to output start command: \(error)")
            stop(reason: .exception(.encrypt(error)))
        }
    }
    
    private func transferData(dataSource: DeviceTransferServerDataSource, connection: NWConnection) {
        dispatchPrecondition(condition: .onQueue(self.queue))
        let speedConditioner = NetworkSpeedConditioner(maxCount: maxMemoryConsumption,
                                                       timeoutInterval: maxWaitingTimeIntervalUntilContentProcessed)
        dataLoaderQueue.async { [weak self, key, logger = client.logs.general] in
            do {
                try dataSource.enumerateItems { data, stop in
                    guard let self else {
                        logger.error(category: "DeviceTransferServer", message: "Stop transfering due to server deinited")
                        stop = true
                        return
                    }
                    let count = data.count
                    if speedConditioner.wait(count) == .timedOut {
                        logger.warning(category: "DeviceTransferServer", message: "SpeedConditioner timeout")
                    }
                    if connection.state == .ready {
                        connection.send(content: data, completion: .contentProcessed({ error in
                            dispatchPrecondition(condition: .onQueue(self.queue))
                            speedConditioner.signal(count)
                            DispatchQueue.main.async {
                                self.speedInspector.add(byteCount: count)
                            }
                            if let error {
                                logger.error(category: "DeviceTransferServer", message: "Failed to send: \(error)")
                            }
                        }))
                    } else {
                        logger.error(category: "DeviceTransferServer", message: "Stop transfering due to connection is not ready: \(connection.state)")
                        stop = true
                    }
                }
                let finish = DeviceTransferCommand(action: .finish)
                let data = try DeviceTransferProtocol.output(command: finish, key: key)
                connection.send(content: data, completion: .idempotent)
            } catch {
                logger.error(category: "DeviceTransferServer", message: "Failed to transfer: \(error)")
                self?.queue.async {
                    self?.stop(reason: .exception(error as? DeviceTransferError ?? .encrypt(error)))
                }
            }
        }
    }
    
}

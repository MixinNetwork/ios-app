import Foundation
import MessagingEngine
import MixinFoundation

extension MixinClient {
    
    /// Resolve the active runtime per operation. A client can survive a background lock release.
    public nonisolated var attachmentTransfers: AttachmentTransferService {
        AttachmentTransferService(client: self)
    }
    
}

public struct AttachmentTransferService: Sendable {
    
    private let client: MixinClient
    
    fileprivate init(client: MixinClient) {
        self.client = client
    }
    
    public func resume(_ request: AttachmentTransferRequest) async throws {
        guard request.canStart(userInitiated: true, automaticDownloadAllowed: false) else {
            return
        }
        if request.isUpload {
            try await retryUpload(request.id)
        } else {
            try await startDownload(request.id, priority: .userInitiated)
        }
    }
    
    public func observe(
        _ request: AttachmentTransferRequest,
        automatic: Bool,
        onChange: @escaping @MainActor @Sendable (AttachmentTransferState) -> Void,
    ) -> AttachmentTransferObservation {
        let task = Task {
            let lifecycle = await client.lifecycleEvents()
            var events = lifecycle.makeAsyncIterator()
            repeat {
                do {
                    try Task.checkCancellation()
                    let pipeline = try await pipeline()
                    let updates = try await pipeline.states(for: request.id)
                    let automaticTask = Task {
                        guard automatic, let directory = request.directory else {
                            return
                        }
                        let allowed = await pipeline.allowsAutomaticDownload(of: directory)
                        guard request.canStart(userInitiated: false, automaticDownloadAllowed: allowed),
                              !Task.isCancelled else {
                            return
                        }
                        do {
                            if request.isUpload {
                                try await pipeline.retryAttachmentUpload(messageID: request.id.messageID)
                            } else {
                                _ = try await pipeline.download(request.id, priority: .visible)
                            }
                        } catch {
                            if !MixinClientError.isLifecycleInterruption(error) {
                                client.logs.general.error(category: "Attachments", message: String(describing: error))
                            }
                        }
                    }
                    defer { automaticTask.cancel() }
                    for await state in updates {
                        guard !Task.isCancelled else {
                            return
                        }
                        await MainActor.run {
                            if !Task.isCancelled {
                                onChange(state)
                            }
                        }
                    }
                } catch {
                    if !MixinClientError.isLifecycleInterruption(error) {
                        client.logs.general.error(category: "Attachments", message: String(describing: error))
                        return
                    }
                }
                // A visible cell can outlive its runtime when the app releases the process lock.
                while true {
                    guard let event = await events.next() else {
                        return
                    }
                    if event == .didResumeAccess {
                        break
                    }
                }
            } while !Task.isCancelled
        }
        return AttachmentTransferObservation(task: task)
    }
    
    public func state(for id: AttachmentID) async throws -> AttachmentTransferState {
        try await pipeline().state(for: id)
    }
    
    /// Observation alone does not start or retain a download. Streams end on runtime teardown.
    public func states(for id: AttachmentID) async throws -> AsyncStream<AttachmentTransferState> {
        try await pipeline().states(for: id)
    }
    
    /// Cancelling the awaiting task releases only this consumer.
    public func download(_ id: AttachmentID, priority: AttachmentPriority) async throws -> URL {
        try await pipeline().download(id, priority: priority)
    }
    
    /// User requests and playback prefetch continue when their original view disappears.
    public func startDownload(_ id: AttachmentID, priority: AttachmentPriority) async throws {
        try await pipeline().startDownload(id, priority: priority)
    }
    
    public func retryUpload(_ id: AttachmentID) async throws {
        guard id.transcriptID == nil else {
            throw MessagingEngineError.invalidMessage("Retry the parent transcript upload")
        }
        try await pipeline().retryAttachmentUpload(messageID: id.messageID)
    }
    
    public func cancel(_ id: AttachmentID) async throws {
        try await pipeline().cancelAttachmentTransfer(transcriptID: id.transcriptID, messageID: id.messageID)
    }
    
    private func pipeline() async throws -> AttachmentTransferPipeline {
        try await client.withMessaging { engine in
            guard let pipeline = engine.attachmentPipeline else {
                throw MessagingEngineError.capabilityDisabled(.receive)
            }
            return pipeline
        }
    }
    
}

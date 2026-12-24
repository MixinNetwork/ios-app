import Foundation
import os

final class AttachmentProgressReporter: Sendable {
    
    private struct State {
        var lastReportedProgress: Double = -1
        var lastReportInstant: ContinuousClock.Instant?
    }
    
    private let transcriptID: String?
    private let messageID: String
    private let conversationID: String?
    private let direction: MessagingEvent.AttachmentTransferDirection
    private let transfers: AttachmentTransferMonitor
    private let eventBus: MessagingEventBus
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    init(
        transcriptID: String?,
        messageID: String,
        conversationID: String?,
        direction: MessagingEvent.AttachmentTransferDirection,
        transfers: AttachmentTransferMonitor,
        eventBus: MessagingEventBus,
    ) {
        self.transcriptID = transcriptID
        self.messageID = messageID
        self.conversationID = conversationID
        self.direction = direction
        self.transfers = transfers
        self.eventBus = eventBus
    }
    
    func report(_ progress: Double) {
        let clamped = min(1, max(0, progress))
        let now = ContinuousClock.now
        let shouldEmit: Bool = state.withLock { state in
            let isTerminal = clamped >= 1
            let delta = clamped - state.lastReportedProgress
            let elapsed = state.lastReportInstant.map { $0.duration(to: now) } ?? .seconds(1)
            guard isTerminal || state.lastReportedProgress < 0 || delta >= 0.01 || elapsed >= .milliseconds(100) else {
                return false
            }
            state.lastReportedProgress = clamped
            state.lastReportInstant = now
            return true
        }
        guard shouldEmit else {
            return
        }
        transfers.progress(
            AttachmentID(transcriptID: transcriptID, messageID: messageID),
            direction: direction,
            value: clamped,
        )
        let event = MessagingEvent.attachmentTransferProgress(
            transcriptID: transcriptID,
            messageID: messageID,
            conversationID: conversationID,
            direction: direction,
            progress: clamped,
        )
        Task {
            await eventBus.emit(event)
        }
    }
    
}

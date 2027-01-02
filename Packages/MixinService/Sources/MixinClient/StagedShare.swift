import Foundation

/// A share waiting for the main app, from the view of the Share Extension.
///
/// Files are the source of truth. Notifications only tell when to look at them, except for `.sent`.
public struct StagedShare: Sendable {
    
    private static let acceptanceTimeout: Duration = .seconds(3)
    private static let deliveryTimeout: Duration = .seconds(10)
    
    let id: String
    
    private let store: PendingShareStore
    
    public var status: PendingShareStatus {
        store.status(id: id)
    }
    
    init(id: String, store: PendingShareStore) {
        self.id = id
        self.store = store
    }
    
    /// Yields the current status immediately, then again on every notification from the main app.
    public func statusUpdates() -> AsyncStream<PendingShareStatus> {
        let (stream, continuation) = AsyncStream.makeStream(of: PendingShareStatus.self)
        let tokens = PendingShareStatus.allCases.map { status in
            DarwinNotificationCenter.shared.observe(.pendingShare(id: id, status: status)) {
                continuation.yield(status == .sent ? .sent : self.status)
            }
        }
        continuation.onTermination = { _ in
            for token in tokens {
                token.cancel()
            }
        }
        continuation.yield(status)
        return stream
    }
    
    /// Asks the main app to send the share, and waits until it's sent.
    ///
    /// Returns `.staged` soon if the main app is not responding. Returns the latest status if it's
    /// accepted but not sent in time, or if the task is cancelled.
    public func deliver() async -> PendingShareStatus {
        let updates = statusUpdates()
        DarwinNotificationCenter.shared.post(.didStagePendingShare)
        return await withTaskGroup(of: PendingShareStatus?.self) { group in
            group.addTask {
                for await status in updates where status == .sent || status == .rejected {
                    return status
                }
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: Self.acceptanceTimeout)
                if status != .staged {
                    try? await Task.sleep(for: Self.deliveryTimeout - Self.acceptanceTimeout)
                }
                return nil
            }
            let result = await group.next() ?? nil
            group.cancelAll()
            return result ?? status
        }
    }
    
    /// Discards the share. Returns `false` if it has been accepted, and will be sent.
    public func withdraw() -> Bool {
        store.withdraw(id: id)
    }
    
}

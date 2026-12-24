import Foundation

/// Per-conversation async serial mutex ensuring Signal key distribution, session updates,
/// and encryption run sequentially for the same conversation while different conversations
/// proceed concurrently.
actor ConversationCryptoGate {
    
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, any Error>
    }
    
    private var lockedConversations: Set<String> = []
    private var waitersByConversation: [String: [Waiter]] = [:]
    
    func withLock<T: Sendable>(
        conversationID: String,
        operation: @Sendable () async throws -> T,
    ) async throws -> T {
        try await acquire(conversationID: conversationID)
        defer {
            release(conversationID: conversationID)
        }
        return try await operation()
    }
    
    private func acquire(conversationID: String) async throws {
        try Task.checkCancellation()
        if !lockedConversations.contains(conversationID) {
            lockedConversations.insert(conversationID)
            return
        }
        let waiterID = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                if !lockedConversations.contains(conversationID) {
                    lockedConversations.insert(conversationID)
                    continuation.resume()
                    return
                }
                waitersByConversation[conversationID, default: []].append(
                    Waiter(id: waiterID, continuation: continuation),
                )
            }
        } onCancel: {
            Task {
                await self.cancelWaiter(conversationID: conversationID, waiterID: waiterID)
            }
        }
    }
    
    private func cancelWaiter(conversationID: String, waiterID: UUID) {
        guard var waiters = waitersByConversation[conversationID],
              let index = waiters.firstIndex(where: { $0.id == waiterID })
        else {
            return
        }
        let removed = waiters.remove(at: index)
        if waiters.isEmpty {
            waitersByConversation.removeValue(forKey: conversationID)
        } else {
            waitersByConversation[conversationID] = waiters
        }
        removed.continuation.resume(throwing: CancellationError())
    }
    
    private func release(conversationID: String) {
        if var waiters = waitersByConversation[conversationID], !waiters.isEmpty {
            let next = waiters.removeFirst()
            if waiters.isEmpty {
                waitersByConversation.removeValue(forKey: conversationID)
            } else {
                waitersByConversation[conversationID] = waiters
            }
            next.continuation.resume()
        } else {
            lockedConversations.remove(conversationID)
        }
    }
    
}

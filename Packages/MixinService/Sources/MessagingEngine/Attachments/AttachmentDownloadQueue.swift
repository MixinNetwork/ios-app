import Foundation

/// Mutated only by the owning runtime's AttachmentTransferPipeline.
struct AttachmentDownloadQueue {
    
    struct Request {
        let key: AttachmentID
        let recoverJobID: String?
    }
    
    struct Consumer {
        let id: UUID
        let continuation: CheckedContinuation<URL, any Error>
    }
    
    private struct Entry {
        let request: Request
        var priority: AttachmentPriority
        var retained = false
        var consumers: [UUID: CheckedContinuation<URL, any Error>] = [:]
    }
    
    private var entries: [AttachmentID: Entry] = [:]
    private var pending: [AttachmentID] = []
    
    func contains(_ key: AttachmentID) -> Bool {
        entries[key] != nil
    }
    
    /// Manual requests, audio prefetch and recovery jobs outlive individual views.
    mutating func enqueue(
        _ key: AttachmentID,
        priority: AttachmentPriority,
        recoverJobID: String?,
        consumer: Consumer?,
    ) {
        if entries[key] == nil {
            entries[key] = Entry(
                request: Request(key: key, recoverJobID: recoverJobID),
                priority: priority,
            )
            pending.append(key)
        }
        if let current = entries[key]?.priority, priority.rawValue > current.rawValue {
            entries[key]?.priority = priority
        }
        if let consumer {
            entries[key]?.consumers[consumer.id] = consumer.continuation
        } else {
            entries[key]?.retained = true
        }
    }
    
    mutating func next(excluding active: Set<AttachmentID>) -> Request? {
        // A cancelled task may still be closing its file. Never start its replacement early.
        var selected: Int?
        var highestPriority = -1
        for (index, key) in pending.enumerated() where !active.contains(key) {
            guard let priority = entries[key]?.priority.rawValue, priority > highestPriority else {
                continue
            }
            selected = index
            highestPriority = priority
        }
        guard let selected else {
            return nil
        }
        return entries[pending.remove(at: selected)]?.request
    }
    
    mutating func release(_ consumerID: UUID, for key: AttachmentID) -> Bool {
        guard let waiter = entries[key]?.consumers.removeValue(forKey: consumerID) else {
            return false
        }
        waiter.resume(throwing: CancellationError())
        guard let entry = entries[key], !entry.retained, entry.consumers.isEmpty else {
            return false
        }
        finish(key, result: .failure(CancellationError()))
        return true
    }
    
    mutating func finish(_ key: AttachmentID, result: Result<URL, any Error>) {
        pending.removeAll { $0 == key }
        guard let entry = entries.removeValue(forKey: key) else {
            return
        }
        for waiter in entry.consumers.values {
            waiter.resume(with: result)
        }
    }
    
    mutating func cancelTranscript(_ transcriptID: String) {
        for key in entries.keys where key.transcriptID == transcriptID {
            finish(key, result: .failure(CancellationError()))
        }
    }
    
    mutating func stop() {
        for entry in entries.values {
            for waiter in entry.consumers.values {
                waiter.resume(throwing: MessagingEngineError.lifecycleInterrupted)
            }
        }
        pending.removeAll()
        entries.removeAll()
    }
    
}

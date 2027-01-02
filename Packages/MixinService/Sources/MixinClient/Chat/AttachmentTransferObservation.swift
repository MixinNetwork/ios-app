/// Hold while the attachment is visible. Releasing the observation only releases this view's demand.
public final class AttachmentTransferObservation: Sendable {
    
    private let task: Task<Void, Never>
    
    init(task: Task<Void, Never>) {
        self.task = task
    }
    
    deinit {
        task.cancel()
    }
    
}

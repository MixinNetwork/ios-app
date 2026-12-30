import Foundation
import UIKit

open class JobQueue {
    
    public let queue = OperationQueue()
    
    private let lock = NSLock()
    
    public init(maxConcurrentOperationCount: Int) {
        queue.maxConcurrentOperationCount = maxConcurrentOperationCount
    }
    
    open func cancelAllOperations() {
        queue.cancelAllOperations()
    }
    
    open func suspend() {
        queue.isSuspended = true
    }
    
    open func resume() {
        queue.isSuspended = false
    }
    
    @discardableResult
    open func addJob(job: BaseJob) -> Bool {
        guard LoginManager.shared.isLoggedIn else {
            return false
        }
        let jobId = job.getJobId()
        let added = lock.withLock {
            guard !isExistJob(jodId: jobId) else {
                return false
            }
            queue.addOperation(job)
            return true
        }
        if added && WebSocketService.shared.isConnected && queue.isSuspended {
            resume()
        }
        return added
    }

    open func isExistRecoverAttachment() -> Bool {
        guard queue.operations.count > 0 else {
            return false
        }
        return queue.operations.contains(where: { (operation) -> Bool in
            (operation as? AttachmentLoadingJob)?.isRecoverAttachment ?? false
        })
    }
    
    @discardableResult
    open func cancelJob(jobId: String) -> Bool {
        guard let job = findJobById(jodId: jobId) else {
            return false
        }
        job.cancel()
        return true
    }
    
    open func findJobById(jodId: String) -> BaseJob? {
        return queue.operations.first { (operation) -> Bool in
            return (operation as? BaseJob)?.getJobId() == jodId
            } as? BaseJob
    }
    
    open func isExistJob(jodId: String) -> Bool {
        guard queue.operations.count > 0 else {
            return false
        }
        return queue.operations.contains(where: { (operation) -> Bool in
            (operation as? BaseJob)?.getJobId() == jodId && !operation.isCancelled
        })
    }
    
}

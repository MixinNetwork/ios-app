import Foundation
import SDWebImage

class LocalImageLoadToken: NSObject {
    
    private let lock = NSLock()
    private var cancellationRequested = false
    
    var isCancelled: Bool {
        lock.withLock { cancellationRequested }
    }
    
}

extension LocalImageLoadToken: SDWebImageOperation {
    
    func cancel() {
        lock.withLock { cancellationRequested = true }
    }
    
}

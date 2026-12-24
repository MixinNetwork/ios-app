import Foundation

extension DispatchQueue {
    
    static func syncOnMain<T>(_ work: () -> T) -> T {
        if Thread.isMainThread {
            return work()
        }
        return main.sync(execute: work)
    }
    
}

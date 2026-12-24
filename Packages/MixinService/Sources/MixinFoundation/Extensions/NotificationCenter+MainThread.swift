import Foundation

public extension NotificationCenter {
    
    private struct UncheckedSendableBox<Value>: @unchecked Sendable {
        let value: Value
    }
    
    func post(
        onMainThread name: NSNotification.Name,
        object: Any?,
    ) {
        post(onMainThread: name, object: object, userInfo: nil)
    }
    
    func post(
        onMainThread name: NSNotification.Name,
        object: Any?,
        userInfo: [AnyHashable: Any]?,
    ) {
        if Thread.isMainThread {
            post(name: name, object: object, userInfo: userInfo)
        } else {
            let objectBox = UncheckedSendableBox(value: object)
            let userInfoBox = UncheckedSendableBox(value: userInfo)
            DispatchQueue.main.sync {
                self.post(name: name, object: objectBox.value, userInfo: userInfoBox.value)
            }
        }
    }
    
    func postAsynchronously(
        onMainThread name: NSNotification.Name,
        object: Any?,
    ) {
        postAsynchronously(onMainThread: name, object: object, userInfo: nil)
    }
    
    func postAsynchronously(
        onMainThread name: NSNotification.Name,
        object: Any?,
        userInfo: [AnyHashable: Any]?,
    ) {
        let objectBox = UncheckedSendableBox(value: object)
        let userInfoBox = UncheckedSendableBox(value: userInfo)
        DispatchQueue.main.async {
            self.post(name: name, object: objectBox.value, userInfo: userInfoBox.value)
        }
    }
    
}

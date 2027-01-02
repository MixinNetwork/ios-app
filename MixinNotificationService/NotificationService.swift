import MixinClient
import MixinReporting
import UserNotifications
import os

final class NotificationService: UNNotificationServiceExtension {
    
    @MainActor private static let reporter = ErrorReporting.start(process: .notificationServiceExtension)
    @MainActor private static var sharedClient: NotificationExtensionClient?
    
    private let activeTasks = OSAllocatedUnfairLock<[UUID: Task<Void, Never>]>(initialState: [:])
    
    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void,
    ) {
        let raw = request.content
        let userInfo = NotificationContentUserInfo(dictionary: raw.userInfo)
        guard let messageID = userInfo.remoteMessageID, !messageID.isEmpty else {
            contentHandler(raw)
            return
        }
        let conversationID = userInfo.conversationID
        let operationID = UUID()
        
        activeTasks.withLock { tasks in
            tasks[operationID] = Task { @MainActor in
                defer {
                    self.activeTasks.withLock { tasks in
                        _ = tasks.removeValue(forKey: operationID)
                    }
                }
                guard !Task.isCancelled else {
                    contentHandler(raw)
                    return
                }
                let reporter = Self.reporter
                let client: NotificationExtensionClient
                if let cached = Self.sharedClient {
                    client = cached
                } else {
                    do {
                        let created = try NotificationExtensionClient(reporter: reporter)
                        Self.sharedClient = created
                        client = created
                    } catch MixinClientError.protectedDataUnavailable {
                        contentHandler(raw)
                        return
                    } catch {
                        if !MixinClientError.isLifecycleInterruption(error) {
                            reporter.report(error: error)
                        }
                        contentHandler(raw)
                        return
                    }
                }
                
                let outcome = await withTaskCancellationHandler {
                    await client.processNotification(
                        operationID: operationID,
                        messageID: messageID,
                        conversationID: conversationID,
                        timeout: .seconds(24),
                    )
                } onCancel: {
                    client.cancelForExpiration(operationID: operationID)
                }
                
                // Only this task delivers, after the client has released the process lock
                // when this was the last active push.
                guard !Task.isCancelled else {
                    contentHandler(raw)
                    return
                }
                let unreadCount: Int
                switch outcome {
                case let .contentReady(payload):
                    if let content = UNMutableNotificationContent(payload: payload, raw: raw) {
                        contentHandler(content)
                        return
                    }
                    unreadCount = payload.unreadCount
                case let .noNewMessage(count):
                    unreadCount = count
                case let .degraded(reason):
                    if case let .failed(error) = reason {
                        reporter.report(error: error)
                    }
                    contentHandler(raw)
                    return
                }
                let content = raw.mutableCopy() as? UNMutableNotificationContent
                content?.badge = NSNumber(value: unreadCount)
                contentHandler(content ?? raw)
            }
        }
    }
    
    override func serviceExtensionTimeWillExpire() {
        let tasks = activeTasks.withLock { tasks -> [Task<Void, Never>] in
            let current = Array(tasks.values)
            tasks.removeAll()
            return current
        }
        for task in tasks {
            task.cancel()
        }
    }
    
}

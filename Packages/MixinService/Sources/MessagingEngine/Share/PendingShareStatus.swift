import Foundation
import MixinFoundation

public enum PendingShareStatus: String, CaseIterable, Sendable {
    /// Waiting for a process that owns the runtime. The only status that can be withdrawn.
    case staged
    /// A process has claimed it, but messages are not saved yet.
    case accepted
    /// Messages are saved. They will be sent even if the app is suspended meanwhile.
    case enqueued
    /// No message is waiting to be sent any more. Reported by notification only.
    case sent
    case rejected
}

extension DarwinNotificationName {
    
    /// Darwin notifications carry no payload, so the name tells the share and its new status.
    package static func pendingShare(id: String, status: PendingShareStatus) -> DarwinNotificationName {
        DarwinNotificationName(rawValue: "one.mixin.service.pendingShare.\(id).\(status.rawValue)")
    }
    
}

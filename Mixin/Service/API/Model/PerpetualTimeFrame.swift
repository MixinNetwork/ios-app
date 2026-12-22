import Foundation
import MixinFoundation

enum PerpetualTimeFrame: String, CaseIterable {
    
    case oneMinute = "1m"
    case fiveMinutes = "5m"
    case fifteenMinutes = "15m"
    case oneHour = "1h"
    case fourHours = "4h"
    case oneDay = "1d"
    case oneWeek = "1w"
    
    var milliseconds: Int64 {
        let duration: TimeInterval = switch self {
        case .oneMinute:
                .minute
        case .fiveMinutes:
            5 * .minute
        case .fifteenMinutes:
            15 * .minute
        case .oneHour:
                .hour
        case .fourHours:
            4 * .hour
        case .oneDay:
            24 * .hour
        case .oneWeek:
            7 * .day
        }
        return Int64(duration) * Int64(MSEC_PER_SEC)
    }
    
    var usesDateOnlyFormat: Bool {
        switch self {
        case .oneMinute, .fiveMinutes, .fifteenMinutes, .oneHour, .fourHours:
            false
        case .oneDay, .oneWeek:
            true
        }
    }
    
}

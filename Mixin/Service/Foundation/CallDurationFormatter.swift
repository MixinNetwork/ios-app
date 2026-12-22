import Foundation

enum CallDurationFormatter {
    
    private static let lessThanHourFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.zeroFormattingBehavior = .pad
        formatter.unitsStyle = .positional
        return formatter
    }()
    
    private static let largerThanHourFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second, .hour]
        formatter.zeroFormattingBehavior = .pad
        formatter.unitsStyle = .positional
        return formatter
    }()
    
    static func string(from duration: TimeInterval) -> String? {
        if duration / 60 / 60 > 1 {
            largerThanHourFormatter.string(from: duration)
        } else {
            lessThanHourFormatter.string(from: duration)
        }
    }
    
}

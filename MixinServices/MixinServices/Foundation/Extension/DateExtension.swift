import UIKit

public extension Date {
    
    func toUTCString() -> String {
        return DateFormatter.iso8601Full.string(from: self)
    }

    func nanosecond() -> Int64 {
        let interval = timeIntervalSince1970
        let wholeSeconds = floor(interval)
        let fractionalNanoseconds = Int64(((interval - wholeSeconds) * Double(NSEC_PER_SEC)).rounded())
        return Int64(wholeSeconds) * Int64(NSEC_PER_SEC) + fractionalNanoseconds
    }
    
}

public let mediaDurationFormatter: DateComponentsFormatter = {
    let formatter = DateComponentsFormatter()
    formatter.allowedUnits = [.minute, .second]
    formatter.zeroFormattingBehavior = [.pad]
    formatter.unitsStyle = .positional
    return formatter
}()

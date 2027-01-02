import Foundation

public extension TimeInterval {
    static let minute: TimeInterval = 60
    static let hour: TimeInterval = 60 * .minute
    static let day: TimeInterval = 24 * .hour
    static let week: TimeInterval = 7 * .day
    static let month: TimeInterval = 30 * .day
}

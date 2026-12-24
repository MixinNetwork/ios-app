import Foundation

package extension Date {
    
    // Rounds to milliseconds, the precision of iso8601Full, because Double can't hold epoch nanoseconds exactly.
    func nanosecond() -> Int64 {
        Int64((timeIntervalSince1970 * 1000).rounded()) * Int64(NSEC_PER_MSEC)
    }
    
}

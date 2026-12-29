import Foundation

package extension Date {
    
    // Truncates to milliseconds, so that a cursor never passes the date it's made from.
    // The added microsecond absorbs the error of Double on whole milliseconds.
    func nanosecond() -> Int64 {
        Int64((timeIntervalSince1970 * 1000 + 0.001).rounded(.down)) * Int64(NSEC_PER_MSEC)
    }
    
}

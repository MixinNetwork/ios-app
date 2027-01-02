import Foundation

public extension Date {
    
    private static let rfc3339 = ISO8601FormatStyle(includingFractionalSeconds: false)
    private static let rfc3339WithFractionalSeconds = ISO8601FormatStyle(includingFractionalSeconds: true)
    
    // Accepts 0 to 9 fractional digits, because the server drops trailing zeros and omits the fraction for whole seconds.
    // Tries both styles, because a style may reject strings that don't match its `includingFractionalSeconds`.
    init?(rfc3339 string: String) {
        let date = (try? Date(string, strategy: Self.rfc3339WithFractionalSeconds))
            ?? (try? Date(string, strategy: Self.rfc3339))
        guard let date else {
            return nil
        }
        self = date
    }
    
    // Always writes UTC with 3 fractional digits, same as behavior before, so that strings sort by time.
    func rfc3339String() -> String {
        // The style truncates to milliseconds. Add half a millisecond to round instead,
        // otherwise a parsed date could be written back 1 ms earlier.
        addingTimeInterval(0.0005).formatted(Self.rfc3339WithFractionalSeconds)
    }
    
}

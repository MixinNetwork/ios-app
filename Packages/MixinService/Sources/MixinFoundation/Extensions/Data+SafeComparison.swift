import Foundation

extension Data {
    
    // Avoid potential timing attacks
    public func isEqualToDataInConstantTime(_ another: Data) -> Bool {
        guard count == another.count else {
            return false
        }
        var diff: UInt8 = 0
        for (a, b) in zip(self, another) {
            diff |= a ^ b
        }
        return diff == 0
    }
    
}

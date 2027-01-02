import Foundation

final class NetworkSpeedInspector {
    
    private let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .binary
        formatter.allowsNonnumericFormatting = false
        return formatter
    }()
    
    private var byteCount: Int64 = 0
    
    func clear() {
        assert(Thread.isMainThread)
        byteCount = 0
    }
    
    func add(byteCount: Int) {
        assert(Thread.isMainThread)
        self.byteCount += Int64(byteCount)
    }
    
    func drain(timeUnit: String = "s") -> String {
        assert(Thread.isMainThread)
        let count = self.byteCount
        self.byteCount = 0
        let string = formatter.string(fromByteCount: count)
        return string + "/" + timeUnit
    }
    
}

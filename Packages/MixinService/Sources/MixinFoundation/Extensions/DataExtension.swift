import Foundation

public extension Data {
    
    var bytes: [UInt8] {
        [UInt8](self)
    }
    
    @inlinable
    mutating func withUnsafeMutableUInt8Pointer<ResultType>(_ body: (UnsafeMutablePointer<UInt8>?) throws -> ResultType) rethrows -> ResultType {
        try withUnsafeMutableBytes { buffer in
            let ptr = buffer.bindMemory(to: UInt8.self).baseAddress
            return try body(ptr)
        }
    }
    
}

public extension Optional where Wrapped == Data {
    
    var isNilOrEmpty: Bool {
        switch self {
        case .some(let value):
            value.isEmpty
        case .none:
            true
        }
    }
    
}

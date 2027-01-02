import Foundation

public enum BlazeFramingError: Error, Sendable, Equatable {
    case encodingFailed
    case compressionFailed(Gzip.ZlibError)
    case payloadTooLarge(size: Int)
    case decompressionFailed(Gzip.ZlibError)
    case decodingFailed
}

import Foundation
import zlib

public enum Gzip {
    
    public struct ZlibError: Error, Sendable, Equatable {
        let status: Int32
    }
    
    private static let windowBits = MAX_WBITS + 16 // Gzip header and trailer
    private static let streamSize = Int32(MemoryLayout<z_stream>.size)
    
    public static func isGzipped(_ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            bytes.count >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
        }
    }
    
    public static func compress(_ data: Data) throws(ZlibError) -> Data {
        guard !data.isEmpty else {
            return data
        }
        var stream = z_stream()
        let status = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            windowBits,
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            streamSize,
        )
        guard status == Z_OK else {
            throw ZlibError(status: status)
        }
        defer { deflateEnd(&stream) }
        return try process(data, stream: &stream) { stream, isLastInput in
            deflate(&stream, isLastInput ? Z_FINISH : Z_NO_FLUSH)
        }
    }
    
    public static func decompress(_ data: Data) throws(ZlibError) -> Data {
        guard !data.isEmpty else {
            return data
        }
        var stream = z_stream()
        let status = inflateInit2_(
            &stream,
            windowBits,
            ZLIB_VERSION,
            streamSize
        )
        guard status == Z_OK else {
            throw ZlibError(status: status)
        }
        defer { inflateEnd(&stream) }
        return try process(data, stream: &stream) { stream, _ in
            inflate(&stream, Z_NO_FLUSH)
        }
    }
    
    private static func process(
        _ data: Data,
        stream: inout z_stream,
        step: (inout z_stream, Bool) -> Int32,
    ) throws(ZlibError) -> Data {
        try data.withUnsafeBytes { input throws(ZlibError) in
            stream.next_in = UnsafeMutablePointer(
                mutating: input.bindMemory(to: Bytef.self).baseAddress
            )
            defer { stream.next_in = nil }
            var remaining = input.count
            var output = Data()
            return try withUnsafeTemporaryAllocation(
                of: Bytef.self,
                capacity: 16 * 1024
            ) { buffer throws(ZlibError) in
                defer { stream.next_out = nil }
                while true {
                    if stream.avail_in == 0 {
                        stream.avail_in = uInt(clamping: remaining)
                        remaining -= Int(stream.avail_in)
                    }
                    stream.next_out = buffer.baseAddress
                    stream.avail_out = uInt(buffer.count)
                    let status = step(&stream, remaining == 0)
                    guard status == Z_OK || status == Z_STREAM_END else {
                        throw ZlibError(status: status)
                    }
                    output.append(
                        buffer.baseAddress!,
                        count: buffer.count - Int(stream.avail_out)
                    )
                    if status == Z_STREAM_END {
                        return output
                    }
                }
            }
        }
    }
    
}

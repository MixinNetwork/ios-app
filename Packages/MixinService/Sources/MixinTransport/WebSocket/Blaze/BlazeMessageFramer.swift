import Foundation
import MixinFoundation

public enum BlazeMessageFramer {
    
    public static let maxPayloadSize = 2 * 1024 * 1024
    
    public static func encodeAndCompress(
        _ message: BlazeMessage
    ) throws(BlazeFramingError) -> Data {
        let jsonData: Data
        do {
            jsonData = try JSONEncoder.default.encode(message)
        } catch {
            throw .encodingFailed
        }
        let gzippedData: Data
        do {
            gzippedData = try Gzip.compress(jsonData)
        } catch {
            throw .compressionFailed(error)
        }
        guard gzippedData.count < maxPayloadSize else {
            throw .payloadTooLarge(size: gzippedData.count)
        }
        return gzippedData
    }
    
    public static func decompressAndDecode(
        _ data: Data
    ) throws(BlazeFramingError) -> BlazeMessage {
        let unzipped: Data
        do {
            unzipped = try Gzip.decompress(data)
        } catch {
            throw .decompressionFailed(error)
        }
        do {
            return try JSONDecoder.default.decode(BlazeMessage.self, from: unzipped)
        } catch {
            throw .decodingFailed
        }
    }
    
}

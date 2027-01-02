import Foundation
import XKCP_FIPS202

public enum SHA3 {
    
    public static func sha3_256(_ data: Data) throws(CryptoError) -> Data {
        var output = Data(count: 32)
        let status: Int32 = output.withUnsafeMutableBytes { outputBuffer in
            data.withUnsafeBytes { inputBuffer in
                let outPtr = outputBuffer.bindMemory(to: UInt8.self).baseAddress
                let inPtr = inputBuffer.bindMemory(to: UInt8.self).baseAddress
                return XKCP_FIPS202.SHA3_256(outPtr, inPtr, data.count)
            }
        }
        guard status == 0 else {
            throw .hashingFailed
        }
        return output
    }
    
}

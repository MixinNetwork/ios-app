import Foundation

public enum SecureRandom {
    
    public static func bytes(count: Int) throws(CryptoError) -> Data {
        guard count > 0 else {
            return Data()
        }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw .randomGenerationFailed(status)
        }
        return data
    }
    
}

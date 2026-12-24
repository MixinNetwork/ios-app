import Foundation

public enum AttachmentCryptography {
    
    public static let aesKeyLength = 32
    public static let hmacKeyLength = 32
    public static let combinedKeyLength = aesKeyLength + hmacKeyLength
    public static let ivLength = 16
    public static let hmacLength = 32
    public static let digestLength = 32
    
}

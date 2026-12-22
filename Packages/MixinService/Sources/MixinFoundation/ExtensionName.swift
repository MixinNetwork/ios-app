import Foundation

public enum ExtensionName: String, Sendable {
    
    case jpeg = "jpg"
    case mp4
    case html
    case ogg
    case gif
    case pdf
    
    public var withDot: String {
        return "." + rawValue
    }
    
}

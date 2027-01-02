import Foundation

public struct SignalAddress: Sendable, Equatable, Hashable {
    
    public let name: String
    public let deviceID: Int32
    
    public var storageIdentifier: String {
        "\(name):\(deviceID)"
    }
    
    public init(name: String, deviceID: Int32) {
        self.name = name
        self.deviceID = deviceID
    }
    
}

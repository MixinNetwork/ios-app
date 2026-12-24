import Foundation

struct TIPNodeResponseError: Error, Decodable, Equatable, Sendable {
    
    static let tooManyRequests = TIPNodeResponseError(code: 429)
    static let incorrectPIN = TIPNodeResponseError(code: 403)
    static let internalServer = TIPNodeResponseError(code: 500)
    
    let code: Int
    
    var isFatal: Bool {
        [.tooManyRequests, .incorrectPIN, .internalServer].contains(self)
    }
    
}

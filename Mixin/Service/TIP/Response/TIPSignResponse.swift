import Foundation

enum TIPSignResponse: Decodable, Sendable {
    
    struct Success: Decodable, Sendable {
        
        struct SignData: Codable, Sendable {
            let cipher: String
        }
        
        let data: SignData
        let signature: String
        
    }
    
    struct Failure: Decodable, Sendable {
        
        let error: TIPNodeResponseError
        
    }
    
    case success(Success)
    case failure(Failure)
    
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        do {
            self = .success(try container.decode(Success.self))
        } catch let rawError {
            do {
                self = .failure(try container.decode(Failure.self))
            } catch {
                throw rawError
            }
        }
    }
    
}

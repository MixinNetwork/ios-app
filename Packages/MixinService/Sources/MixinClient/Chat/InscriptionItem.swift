import Foundation
import GRDB
import MixinFoundation

public final class InscriptionItem {
    
    public let collectionHash: String
    public let collectionName: String
    public let collectionIconURL: String
    public let inscriptionHash: String
    public let sequence: UInt64
    public let contentType: String
    public let contentURL: String
    public let traits: String?
    public let owner: String?
    
    public lazy var nameValueTraits: [NameValueTrait]? = {
        guard let traits, let data = traits.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder.default.decode([NameValueTrait].self, from: data)
    }()
    
    public var collectionSequenceRepresentation: String {
        collectionName + " " + sequenceRepresentation
    }
    
    public var sequenceRepresentation: String {
        "#\(sequence)"
    }
    
    public var shareLink: String {
        "https://mixin.one/inscriptions/\(inscriptionHash)"
    }
    
    public init(
        collectionHash: String, collectionName: String,
        collectionIconURL: String, inscriptionHash: String,
        sequence: UInt64, contentType: String, contentURL: String,
        traits: String?, owner: String?
    ) {
        self.collectionHash = collectionHash
        self.collectionName = collectionName
        self.collectionIconURL = collectionIconURL
        self.inscriptionHash = inscriptionHash
        self.sequence = sequence
        self.contentType = contentType
        self.contentURL = contentURL
        self.traits = traits
        self.owner = owner
    }
    
}

extension InscriptionItem: Codable, FetchableRecord {
    
    public enum CodingKeys: String, CodingKey {
        case collectionHash = "collection_hash"
        case collectionName = "name"
        case collectionIconURL = "icon_url"
        case inscriptionHash = "inscription_hash"
        case sequence
        case contentType = "content_type"
        case contentURL = "content_url"
        case traits
        case owner
    }
    
}

extension InscriptionItem {
    
    public struct NameValueTrait: Decodable {
        public let name: String
        public let value: String
    }
    
}

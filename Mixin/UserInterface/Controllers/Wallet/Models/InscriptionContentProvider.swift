import Foundation
import UniformTypeIdentifiers
import MixinClient

enum InscriptionContent {
    case image(URL)
    case text(icon: URL, text: URL)
}

protocol InscriptionContentProvider {
    var inscriptionCollectionIconURL: String? { get }
    var inscriptionContentType: String? { get }
    var inscriptionContentURL: String? { get }
}

extension InscriptionContentProvider {
    
    var inscriptionContent: InscriptionContent? {
        guard
            let type = inscriptionContentType,
            let urlString = inscriptionContentURL,
            let contentURL = URL(string: urlString)
        else {
            return nil
        }
        if type.starts(with: "image/") {
            let svg = UTType.svg.preferredMIMEType ?? "image/svg+xml"
            if type == svg {
                return nil
            } else {
                return .image(contentURL)
            }
        } else if type.starts(with: "text/") {
            if let collectionIconURLString = inscriptionCollectionIconURL,
               let iconURL = URL(string: collectionIconURLString)
            {
                return .text(icon: iconURL, text: contentURL)
            } else {
                return nil
            }
        } else {
            return nil
        }
    }
    
}

extension InscriptionItem: InscriptionContentProvider {
    
    var inscriptionCollectionIconURL: String? {
        collectionIconURL
    }
    
    var inscriptionContentType: String? {
        contentType
    }
    
    var inscriptionContentURL: String? {
        contentURL
    }
    
}

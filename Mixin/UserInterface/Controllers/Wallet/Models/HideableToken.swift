import Foundation
import MixinClient

protocol HideableToken: Token {
    
    var isHidden: Bool { get }
    
}

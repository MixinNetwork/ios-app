import Foundation

enum OrderingDirection: Equatable, Hashable, Sendable {
    
    case ascending
    case descending
    
    var sql: String {
        switch self {
        case .ascending:
            "ASC"
        case .descending:
            "DESC"
        }
    }
    
    func toggled() -> OrderingDirection {
        switch self {
        case .ascending:
            .descending
        case .descending:
            .ascending
        }
    }
    
}

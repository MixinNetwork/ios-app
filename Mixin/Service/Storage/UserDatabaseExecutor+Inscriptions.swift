import Foundation
import GRDB
import MixinClient

extension UserStore.InscriptionsTable {
    
    func item(hash: String) async throws(Executor.DatabaseFailure) -> sending InscriptionItem? {
        guard let item = try await fetchInscription(hash: hash),
              let collection = try await fetchCollection(hash: item.collectionHash)
        else {
            return nil
        }
        return InscriptionItem(
            collectionHash: item.collectionHash,
            collectionName: collection.name,
            collectionIconURL: collection.iconURL,
            inscriptionHash: item.inscriptionHash,
            sequence: item.sequence,
            contentType: item.contentType,
            contentURL: item.contentURL,
            traits: item.traits,
            owner: item.owner,
        )
    }
    
}

extension UserDatabaseExecutor {
    
    func inscriptionOutputs(collectionHash: String) async throws(DatabaseFailure) -> [InscriptionOutput] {
        try await inscriptionOutputs(hash: nil, collectionHash: collectionHash, keyword: nil, sortedBy: nil, limit: nil)
    }
    
    func inscriptionOutputs(
        hash: String?,
        keyword: String?,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [InscriptionOutput] {
        try await inscriptionOutputs(hash: hash, collectionHash: nil, keyword: keyword, sortedBy: nil, limit: limit)
    }
    
    func allInscriptionOutputs(
        collectionHash: String?,
        sortedBy order: CollectibleDisplayOrdering,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [InscriptionOutput] {
        try await inscriptionOutputs(
            hash: nil,
            collectionHash: collectionHash,
            keyword: nil,
            sortedBy: order,
            limit: limit,
        )
    }
    
    func allCollections(
        sortedBy order: CollectibleDisplayOrdering,
    ) async throws(DatabaseFailure) -> [InscriptionCollectionPreview] {
        let ordering = switch order {
        case .recent:
            " ORDER BY o.sequence DESC"
        case .alphabetical:
            " ORDER BY c.name ASC, o.sequence DESC"
        }
        let sql = """
            SELECT c.collection_hash, c.name, c.icon_url, c.description,
                count(i.inscription_hash) AS inscription_count, o.asset
            FROM outputs o
                INNER JOIN inscription_items i ON i.inscription_hash = o.inscription_hash
                INNER JOIN inscription_collections c ON c.collection_hash = i.collection_hash
            WHERE o.state = 'unspent'
            GROUP BY c.collection_hash
            """ + ordering
        return try await read { db in
            try InscriptionCollectionPreview.fetchAll(db, sql: sql)
        }
    }
    
    private func inscriptionOutputs(
        hash: String?,
        collectionHash: String?,
        keyword: String?,
        sortedBy order: CollectibleDisplayOrdering?,
        limit: Int?,
    ) async throws(DatabaseFailure) -> [InscriptionOutput] {
        let sql = """
            SELECT o.*, c.collection_hash AS collection_hash,
                c.name AS collection_name,
                c.icon_url AS collection_icon_url,
                i.sequence AS inscription_sequence,
                i.content_type AS inscription_content_type,
                i.content_url AS inscription_content_url,
                i.traits AS inscription_traits,
                i.owner AS inscription_owner
            FROM outputs o
                LEFT JOIN inscription_items i ON i.inscription_hash = o.inscription_hash
                LEFT JOIN inscription_collections c ON i.collection_hash = c.collection_hash
            WHERE o.state = 'unspent'
                AND o.inscription_hash IS NOT NULL
            """
        return try await read { db in
            var query = SQL(sql: sql)
            if let hash {
                query.append(literal: " AND o.inscription_hash = \(hash)")
            }
            if let keyword {
                let pattern = "%\(keyword.sqlEscaped)%"
                query.append(literal: " AND c.name LIKE \(pattern) ESCAPE '/'")
            }
            if let collectionHash {
                query.append(literal: " AND c.collection_hash = \(collectionHash)")
            }
            switch order {
            case .recent:
                query.append(sql: " ORDER BY o.sequence DESC")
            case .alphabetical:
                query.append(sql: " ORDER BY c.name ASC, o.sequence DESC")
            case .none:
                if collectionHash != nil {
                    query.append(sql: " ORDER BY i.sequence ASC")
                } else {
                    query.append(sql: " ORDER BY o.sequence DESC")
                }
            }
            if let limit {
                query.append(literal: " LIMIT \(limit)")
            }
            return try InscriptionOutput.fetchAll(db, SQLRequest<InscriptionOutput>(literal: query))
        }
    }
    
}

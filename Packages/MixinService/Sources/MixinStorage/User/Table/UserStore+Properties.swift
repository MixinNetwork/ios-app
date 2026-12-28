import Foundation
import GRDB
import MixinFoundation

extension UserStore {
    
    public typealias Properties = PropertiesTable<UserStore>
    
    public struct PropertiesTable<Executor: UserDatabaseExecutor>: Sendable {
        
        private let database: Executor
        
        init(database: Executor) {
            self.database = database
        }
        
        public func value<Value: LosslessStringConvertible & Sendable>(
            forKey key: Property.Key,
        ) async throws(Executor.DatabaseFailure) -> Value? {
            try await value(forKey: key.rawValue)
        }
        
        public static func set(
            _ value: some LosslessStringConvertible,
            forKey key: Property.Key,
            in db: Database,
        ) throws {
            try property(value, forKey: key.rawValue).save(db)
        }
        
        public func jsonObject<Value: Decodable & Sendable>(
            forKey key: Property.Key,
        ) async throws(Executor.DatabaseFailure) -> Value? {
            let string: String? = try await value(forKey: key)
            return Self.decode(string)
        }
        
        public func set(
            jsonObject: some Encodable & Sendable,
            forKey key: Property.Key,
        ) async throws {
            try await set(Self.encode(jsonObject), forKey: key.rawValue)
        }
        
        public func updateJSONObject<Value: Codable & Sendable>(
            forKey key: Property.Key,
            _ update: @Sendable (inout Value?) throws -> Void,
        ) async throws(Executor.DatabaseFailure) {
            try await updateValue(forKey: key.rawValue) { (string: inout String?) in
                var value: Value? = Self.decode(string)
                try update(&value)
                string = try value.map { try Self.encode($0) }
            }
        }
        
        public func delete(key: Property.Key) async throws(Executor.DatabaseFailure) {
            try await delete(key: key.rawValue)
        }
        
        public func viewedBadges() async throws(Executor.DatabaseFailure) -> Set<BadgeIdentifier> {
            try await database.read { db in
                let keys = BadgeIdentifier.allCases.map(\.propertyKey)
                let viewed = try SQLRequest<String>(literal: """
                    SELECT key FROM properties WHERE key IN \(keys) AND value = 'true'
                    """).fetchSet(db)
                return Set(BadgeIdentifier.allCases.filter { viewed.contains($0.propertyKey) })
            }
        }
        
        public func resetViewedBadges() async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                let keys = BadgeIdentifier.allCases.map(\.propertyKey)
                try db.execute(literal: "DELETE FROM properties WHERE key IN \(keys)")
            }
        }
        
        public func save(_ property: Property) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try property.save(db)
            }
        }
        
        public func fetch(key: String) async throws(Executor.DatabaseFailure) -> Property? {
            try await database.read { db in
                try Property.fetchOne(
                    db,
                    sql: "SELECT key, value, updated_at FROM properties WHERE key = ?",
                    arguments: [key],
                )
            }
        }
        
        public func value<Value: LosslessStringConvertible & Sendable>(
            forKey key: String,
        ) async throws(Executor.DatabaseFailure) -> Value? {
            try await database.read { db in
                try Self.value(forKey: key, in: db)
            }
        }
        
        public func set(
            _ value: some LosslessStringConvertible & Sendable,
            forKey key: String,
        ) async throws(Executor.DatabaseFailure) {
            try await save(Self.property(value, forKey: key))
        }
        
        /// Reads and updates the value in one transaction. Assign nil to remove the row.
        @discardableResult
        public func updateValue<Value: LosslessStringConvertible & Sendable, Result: Sendable>(
            forKey key: String,
            _ update: @Sendable (inout Value?) throws -> Result,
        ) async throws(Executor.DatabaseFailure) -> Result {
            try await database.write { db in
                var value: Value? = try Self.value(forKey: key, in: db)
                let result = try update(&value)
                if let value {
                    try Self.property(value, forKey: key).save(db)
                } else {
                    try Self.delete(key: key, in: db)
                }
                return result
            }
        }
        
        public func delete(key: String) async throws(Executor.DatabaseFailure) {
            try await database.write { db in
                try Self.delete(key: key, in: db)
            }
        }
        
        package func reservePINIterator(minimum: UInt64) async throws(StorageError) -> UInt64 where Executor == UserStore {
            try await updateValue(forKey: Property.Key.iterator.rawValue) { (value: inout UInt64?) in
                let iterator = max(value ?? 0, minimum)
                guard iterator < UInt64.max else {
                    throw StorageError.queryFailed("PIN iterator exhausted")
                }
                value = iterator + 1
                return iterator
            }
        }
        
        private static func encode(_ value: some Encodable) throws -> String {
            let data = try JSONEncoder.default.encode(value)
            return String(decoding: data, as: UTF8.self)
        }
        
        private static func decode<Value: Decodable>(_ string: String?) -> Value? {
            guard let string else {
                return nil
            }
            return try? JSONDecoder.default.decode(Value.self, from: Data(string.utf8))
        }
        
        private static func value<Value: LosslessStringConvertible>(
            forKey key: String,
            in db: Database,
        ) throws -> Value? {
            let value = try String.fetchOne(
                db,
                sql: "SELECT value FROM properties WHERE key = ?",
                arguments: [key],
            )
            return value.flatMap { Value($0) }
        }
        
        private static func property(_ value: some LosslessStringConvertible, forKey key: String) -> Property {
            Property(key: key, value: value.description, updatedAt: DateFormatter.iso8601Full.string(from: Date()))
        }
        
        private static func delete(key: String, in db: Database) throws {
            try db.execute(
                sql: "DELETE FROM properties WHERE key = ?",
                arguments: [key],
            )
        }
        
    }
    
}

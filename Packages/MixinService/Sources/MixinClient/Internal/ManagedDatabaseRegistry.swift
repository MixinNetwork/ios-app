import Foundation
import os
import MixinStorage

final class ManagedDatabaseRegistry: Sendable {
    
    private struct State {
        var databases: [String: ManagedDatabase] = [:]
        var isClosed = false
    }
    
    private let state = OSAllocatedUnfairLock(initialState: State())
    
    func database(for fileName: String) -> ManagedDatabase? {
        state.withLock { state in
            guard !state.isClosed else {
                return nil
            }
            return state.databases[fileName]
        }
    }
    
    func store(
        _ database: ManagedDatabase,
        for fileName: String,
    ) throws(StorageError) -> ManagedDatabase {
        enum Action {
            case stored(ManagedDatabase)
            case closeIncoming(existing: ManagedDatabase?)
        }
        let action: Action = state.withLock { state in
            guard !state.isClosed else {
                return .closeIncoming(existing: nil)
            }
            if let existing = state.databases[fileName] {
                return .closeIncoming(existing: existing)
            }
            state.databases[fileName] = database
            return .stored(database)
        }
        switch action {
        case let .stored(database):
            return database
        case let .closeIncoming(existing):
            try? database.close()
            if let existing {
                return existing
            }
            throw .sessionClosed
        }
    }
    
    func removeAndClose(for fileName: String) throws(StorageError) {
        let existing: ManagedDatabase? = state.withLock { state in
            state.databases.removeValue(forKey: fileName)
        }
        if let existing {
            try existing.close()
        }
    }
    
    func closeAll() throws(StorageError) {
        let openDatabases: [ManagedDatabase] = state.withLock { state in
            state.isClosed = true
            let values = Array(state.databases.values)
            state.databases.removeAll()
            return values
        }
        var firstError: StorageError?
        for database in openDatabases {
            do {
                try database.close()
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError {
            throw firstError
        }
    }
    
}

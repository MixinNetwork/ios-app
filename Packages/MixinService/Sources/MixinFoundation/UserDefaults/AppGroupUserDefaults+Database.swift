import Foundation

extension AppGroupUserDefaults {
    
    public enum Database: Sendable {}
    
}

extension AppGroupUserDefaults.Key where Scope == AppGroupUserDefaults.Database {
    
    // There were "fts_initialized" and "fts_v2_initialized" distributed with internal betas.
    public static var isFTSInitialized: AppGroupUserDefaults.Key<AppGroupUserDefaults.Database, Bool> {
        .init("fts_v3_initialized", defaultValue: false)
    }
    
    public static var vacuumDate: AppGroupUserDefaults.Key<AppGroupUserDefaults.Database, Date> {
        .init("vacuum_date", defaultValue: .distantPast)
    }
    
}

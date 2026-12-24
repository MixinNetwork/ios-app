import Foundation
import GRDB

package struct UserApp: Sendable {
    
    let appID: String
    let appNumber: String
    let redirectURI: String
    let name: String
    let category: String?
    let iconURL: String
    let capabilities: [String]?
    let resourcePatterns: [String]?
    let homeURI: String
    let creatorID: String
    let updatedAt: String?
    
    package init(
        appID: String,
        appNumber: String,
        redirectURI: String,
        name: String,
        category: String?,
        iconURL: String,
        capabilities: [String]?,
        resourcePatterns: [String]?,
        homeURI: String,
        creatorID: String,
        updatedAt: String?,
    ) {
        self.appID = appID
        self.appNumber = appNumber
        self.redirectURI = redirectURI
        self.name = name
        self.category = category
        self.iconURL = iconURL
        self.capabilities = capabilities
        self.resourcePatterns = resourcePatterns
        self.homeURI = homeURI
        self.creatorID = creatorID
        self.updatedAt = updatedAt
    }
    
    func save(in db: Database) throws {
        let capabilitiesData = try capabilities.map { try JSONEncoder.default.encode($0) }
        let resourcePatternsData = try resourcePatterns.map { try JSONEncoder.default.encode($0) }
        try db.execute(
            sql: """
            INSERT OR REPLACE INTO apps (
                app_id, app_number, redirect_uri, name, category, icon_url,
                capabilites, resource_patterns, home_uri, creator_id, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                appID,
                appNumber,
                redirectURI,
                name,
                category,
                iconURL,
                capabilitiesData,
                resourcePatternsData,
                homeURI,
                creatorID,
                updatedAt,
            ],
        )
    }
    
}

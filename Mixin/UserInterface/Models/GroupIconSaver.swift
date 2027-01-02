import UIKit
import CryptoKit
import MixinClient

enum GroupIconSaver {
    
    enum Error: Swift.Error {
        case fileExists(String)
        case unableToCompress
    }
    
    @concurrent
    static func saveNewGroupIcon(
        image: UIImage,
        conversationID: String,
        client: MixinClient,
    ) async throws {
        let participants = try await client.participants.fetchGroupIconParticipants(
            GroupProfileViewController.IconParticipant.self,
            conversationID: conversationID,
        )
        try Task.checkCancellation()
        let filename: String
        let created: Bool
        do {
            filename = try save(
                image: image,
                forGroupWith: conversationID,
                participants: participants,
                directory: client.groupIconsURL,
            )
            created = true
        } catch Error.fileExists(let existing) {
            filename = existing
            created = false
        }
        let updated = try await client.conversations.updateGeneratedIcon(
            conversationID: conversationID,
            previousIcon: "",
            filename: filename,
        )
        // Home may have installed the same image while the group was being saved.
        if created, !updated, try await client.conversations.fetch(id: conversationID)?.iconURL != filename {
            try? FileManager.default.removeItem(at: client.groupIconsURL.appendingPathComponent(filename))
        }
    }
    
    static func save<P: GroupIconMaker.Participant>(
        image: UIImage,
        forGroupWith conversationId: String,
        participants: [P],
        directory: URL,
    ) throws -> String {
        let participantIds: [String] = participants.map { (participant) in
            if participant.userAvatarUrl.isEmpty {
                return String(participant.userFullName.prefix(1))
            } else {
                return participant.userAvatarUrl
            }
        }
        let digest = Insecure.MD5.hash(data: Data(participantIds.joined().utf8))
        let filename = conversationId + "-" + digest.hexEncodedString() + ".jpg"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(filename)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw Error.fileExists(filename)
        }
        if let data = image.jpegData(compressionQuality: JPEGCompressionQuality.medium) {
            try data.write(to: url)
            return filename
        } else {
            throw Error.unableToCompress
        }
    }
    
}

import Foundation
import MixinClient

enum DeviceTransferError: Error {
    case remoteComplete
    case mismatchedConnection
    case encrypt(Error)
    case mismatchedHMAC(local: Data, remote: Data)
    case failed(Error)
    case receiveFile(Error)
    case storageUnavailable(Error)
    
    /// Records are skipped if they can't be read or saved on their own. Stop the transfer
    /// if the storage doesn't work at all, or it finishes with nothing transferred.
    static func isStorageUnavailable(_ error: any Error) -> Bool {
        switch error {
        case StorageError.queryFailed, MixinClientError.storage(.queryFailed):
            false
        default:
            true
        }
    }
    
}

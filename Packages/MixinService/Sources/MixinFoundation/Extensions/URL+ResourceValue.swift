import Foundation

public extension URL {
    
    var isDownloaded: Bool {
        (try? resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus == .current) ?? false
    }
    
    var isDownloading: Bool {
        (try? resourceValues(forKeys: [.ubiquitousItemIsDownloadingKey]).ubiquitousItemIsDownloading) ?? false
    }
    
    var isUploaded: Bool {
        (try? resourceValues(forKeys: [.ubiquitousItemIsUploadedKey]).ubiquitousItemIsUploaded) ?? false
    }
    
    var isUploading: Bool {
        (try? resourceValues(forKeys: [.ubiquitousItemIsUploadingKey]).ubiquitousItemIsUploading) ?? false
    }
    
}

import Foundation

public extension FileManager {
    
    func fileSize(_ path: String) -> Int64 {
        guard let fileSize = try? attributesOfItem(atPath: path)[FileAttributeKey.size] as? NSNumber else {
            return 0
        }
        return fileSize.int64Value
    }
    
    func isAvailable(_ path: String) -> Bool {
        fileExists(atPath: path) && fileSize(path) > 0
    }
    
    // Returns true if the file is newly created, false if the file already exists
    // Beware this is removing the file with same name if it requires a directory, or vice versa
    @discardableResult
    func createFileIfNotExists(at url: URL) throws -> Bool {
        try createFileIfNotExists(at: url, isDirectory: false)
    }
    
    @discardableResult
    func createFileIfNotExists(at url: URL, isDirectory shouldBeDirectory: Bool) throws -> Bool {
        var isDirectory = ObjCBool(false)
        
        if fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue == shouldBeDirectory {
                return false
            } else {
                try removeItem(at: url)
            }
        }
        
        if shouldBeDirectory {
            try createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: nil,
            )
            return true
        } else {
            let directoryURL = url.deletingLastPathComponent()
            try createFileIfNotExists(at: directoryURL, isDirectory: true)
            try Data().write(to: url)
            return true
        }
    }
    
    @discardableResult
    func createDirectoryIfNotExists(at url: URL) throws -> Bool {
        try createFileIfNotExists(at: url, isDirectory: true)
    }
    
    func directoryExists(atPath path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
    
    func mimeType(ext: String) -> String {
        FileManager.mimeTypes[ext.lowercased()] ?? FileManager.defaultMimeType
    }
    
    func pathExtension(mimeType: String) -> String? {
        guard !mimeType.isEmpty else {
            return nil
        }
        for (key, value) in FileManager.mimeTypes {
            guard value == mimeType else {
                continue
            }
            let result = key.uppercased()
            guard result.count <= 4 else {
                return String(result.prefix(4))
            }
            return result
        }
        return nil
    }
    
    private static let defaultMimeType = "application/octet-stream"
    
    private static let mimeTypes: [String: String] = [
        "html": "text/html",
        "htm": "text/html",
        "shtml": "text/html",
        "css": "text/css",
        "xml": "text/xml",
        "gif": "image/gif",
        "jpeg": "image/jpeg",
        "jpg": "image/jpeg",
        "js": "application/javascript",
        "atom": "application/atom+xml",
        "rss": "application/rss+xml",
        "mml": "text/mathml",
        "txt": "text/plain",
        "jad": "text/vnd.sun.j2me.app-descriptor",
        "wml": "text/vnd.wap.wml",
        "htc": "text/x-component",
        "png": "image/png",
        "tif": "image/tiff",
        "tiff": "image/tiff",
        "wbmp": "image/vnd.wap.wbmp",
        "ico": "image/x-icon",
        "jng": "image/x-jng",
        "bmp": "image/x-ms-bmp",
        "svg": "image/svg+xml",
        "svgz": "image/svg+xml",
        "webp": "image/webp",
        "woff": "application/font-woff",
        "jar": "application/java-archive",
        "war": "application/java-archive",
        "ear": "application/java-archive",
        "json": "application/json",
        "hqx": "application/mac-binhex40",
        "doc": "application/msword",
        "pdf": "application/pdf",
        "ps": "application/postscript",
        "eps": "application/postscript",
        "ai": "application/postscript",
        "rtf": "application/rtf",
        "m3u8": "application/vnd.apple.mpegurl",
        "xls": "application/vnd.ms-excel",
        "eot": "application/vnd.ms-fontobject",
        "ppt": "application/vnd.ms-powerpoint",
        "wmlc": "application/vnd.wap.wmlc",
        "kml": "application/vnd.google-earth.kml+xml",
        "kmz": "application/vnd.google-earth.kmz",
        "7z": "application/x-7z-compressed",
        "cco": "application/x-cocoa",
        "jardiff": "application/x-java-archive-diff",
        "jnlp": "application/x-java-jnlp-file",
        "run": "application/x-makeself",
        "pl": "application/x-perl",
        "pm": "application/x-perl",
        "prc": "application/x-pilot",
        "pdb": "application/x-pilot",
        "rar": "application/x-rar-compressed",
        "rpm": "application/x-redhat-package-manager",
        "sea": "application/x-sea",
        "swf": "application/x-shockwave-flash",
        "sit": "application/x-stuffit",
        "tcl": "application/x-tcl",
        "tk": "application/x-tcl",
        "der": "application/x-x509-ca-cert",
        "pem": "application/x-x509-ca-cert",
        "crt": "application/x-x509-ca-cert",
        "xpi": "application/x-xpinstall",
        "xhtml": "application/xhtml+xml",
        "xspf": "application/xspf+xml",
        "zip": "application/zip",
        "bin": "application/octet-stream",
        "exe": "application/octet-stream",
        "dll": "application/octet-stream",
        "deb": "application/octet-stream",
        "dmg": "application/octet-stream",
        "iso": "application/octet-stream",
        "img": "application/octet-stream",
        "msi": "application/octet-stream",
        "msp": "application/octet-stream",
        "msm": "application/octet-stream",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        "apk": "application/vnd.android.package-archive",
        "mid": "audio/midi",
        "midi": "audio/midi",
        "kar": "audio/midi",
        "mp3": "audio/mpeg",
        "ogg": "audio/ogg",
        "m4a": "audio/x-m4a",
        "ra": "audio/x-realaudio",
        "3gpp": "video/3gpp",
        "3gp": "video/3gpp",
        "ts": "video/mp2t",
        "mp4": "video/mp4",
        "mpeg": "video/mpeg",
        "mpg": "video/mpeg",
        "mov": "video/quicktime",
        "webm": "video/webm",
        "flv": "video/x-flv",
        "m4v": "video/x-m4v",
        "mng": "video/x-mng",
        "asx": "video/x-ms-asf",
        "asf": "video/x-ms-asf",
        "wmv": "video/x-ms-wmv",
        "avi": "video/x-msvideo",
    ]
    
}

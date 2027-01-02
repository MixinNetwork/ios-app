import MixinClient
import UIKit
import UniformTypeIdentifiers

enum SharedItemLoader {
    
    /// Loaded files are only available until `operation` returns.
    static func withInputs(
        from items: [NSExtensionItem],
        _ operation: ([SharedMediaInput]) async throws -> Void,
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        var providers = items.flatMap { $0.attachments ?? [] }
        // Safari includes the page URL as a second item when sharing a PDF.
        if items.count == 2, providers.count == 2,
           let pdf = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) }),
           providers.contains(where: { $0 !== pdf && $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            providers = [pdf]
        }
        var inputs: [SharedMediaInput] = []
        for provider in providers {
            try Task.checkCancellation()
            let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
            let preferred: [UTType] = [.movie, .image, .sourceCode, .script, .text, .pdf, .fileURL, .url, .data]
            guard let type = preferred.lazy.compactMap({ parent in
                types.first { $0.conforms(to: parent) }
            }).first ?? types.first else {
                throw CocoaError(.fileReadUnknown)
            }
            let input: SharedMediaInput = try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { [directory] item, error in
                    do {
                        if let error {
                            throw error
                        }
                        let input = try SharedMediaInput(
                            item: item,
                            type: type,
                            directory: directory,
                        )
                        continuation.resume(returning: input)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            inputs.append(input)
        }
        guard !inputs.isEmpty else {
            throw CocoaError(.fileReadUnknown)
        }
        try Task.checkCancellation()
        try await operation(inputs)
    }
    
}

private extension SharedMediaInput {
    
    init(item: NSSecureCoding?, type: UTType, directory: URL) throws {
        let isPost = type.conforms(to: .sourceCode) || type.conforms(to: .script) || type.identifier == "dyn.age80s52"
        if isPost {
            let code: String
            if let url = item as? URL, url.isFileURL {
                code = try String(contentsOf: url, encoding: .utf8)
            } else if let string = item as? String {
                code = string
            } else if let data = item as? Data, let string = String(data: data, encoding: .utf8) {
                code = string
            } else {
                throw CocoaError(.fileReadCorruptFile)
            }
            self = .post("```\n\(code)\n```")
        } else if let url = item as? URL, !url.isFileURL {
            self = .url(url)
        } else if let text = item as? String {
            self = .text(text)
        } else if let image = item as? UIImage, let data = image.pngData() {
            self = .imageData(data, mimeType: "image/png")
        } else if let data = item as? Data, type.conforms(to: .image) {
            self = .imageData(data, mimeType: type.preferredMIMEType)
        } else if let data = item as? Data, type.conforms(to: .text),
                  let text = String(data: data, encoding: .utf8) {
            self = .text(text)
        } else {
            // Provider URLs may expire as soon as this callback returns.
            let folder = directory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file: URL
            if let url = item as? URL {
                guard AttachmentStorageLocation.isSafePathComponent(url.lastPathComponent) else {
                    throw CocoaError(.fileReadInvalidFileName)
                }
                file = folder.appendingPathComponent(url.lastPathComponent)
                try FileManager.default.copyItem(at: url, to: file)
            } else if let data = item as? Data {
                file = folder.appendingPathComponent("file." + (type.preferredFilenameExtension ?? "bin"))
                try data.write(to: file)
            } else {
                throw CocoaError(.fileReadUnknown)
            }
            let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? type.preferredMIMEType
            if type.conforms(to: .movie) {
                self = .videoFile(file, mimeType: mime)
            } else if type.conforms(to: .image) {
                self = .imageFile(file, mimeType: mime)
            } else {
                self = .file(file, filename: file.lastPathComponent, mimeType: mime)
            }
        }
    }
    
}

import UIKit
import UniformTypeIdentifiers

struct Payload {
    static let limit = 16 * 1024 * 1024
    static let tooLarge = Failure(message: "附件不能超过 16 MiB")
    let bytes: Data
    let mime: String
    var filename: String?

    static func text(_ value: String) throws -> Self {
        guard !value.isEmpty, value.utf8.count <= 1024 * 1024 else {
            throw Failure(message: "文本不能为空或超过 1 MiB")
        }
        return Self(bytes: try JSONEncoder().encode(["text": value]), mime: "application/json")
    }

    static func open(_ url: URL) async throws -> Self {
        if url.isFileURL {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var error: NSError?
            var result: Result<Self, Error>?
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { readable in
                result = Result { try snapshot(readable, name: url.lastPathComponent) }
            }
            if let error { throw error }
            guard let result else { throw Failure(message: "无法读取文件") }
            return try result.get()
        }
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { throw Failure(message: "不支持此链接") }
        return try text(url.absoluteString)
    }

    static func file(_ url: URL, name: String? = nil) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try snapshot(url, name: name)
    }

    private static func snapshot(_ url: URL, name: String?) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true else { throw Failure(message: "请选择一个普通文件") }
        guard (info.fileSize ?? 0) <= limit else { throw tooLarge }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            if data.count > limit { throw tooLarge }
        }
        let filename = name ?? url.lastPathComponent
        switch (filename as NSString).pathExtension.lowercased() {
        case "png": return Self(bytes: data, mime: "image/png")
        case "jpg", "jpeg": return Self(bytes: data, mime: "image/jpeg")
        default: return Self(bytes: data, mime: "application/octet-stream", filename: filename)
        }
    }

    static func read(_ providers: [NSItemProvider]) async throws -> Self {
        guard providers.count == 1, let provider = providers.first else {
            throw Failure(message: "请一次选择一个项目")
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                        guard let url, url.isFileURL else { throw Failure(message: "无法读取文件") }
                        return try file(url)
                    })
                }
            }
        }
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let suggested = provider.suggestedName
        let ext = ((suggested ?? "") as NSString).pathExtension
        let fileType = types.first { type in
            guard type.conforms(to: .data), !type.conforms(to: .url) else { return false }
            if !ext.isEmpty, UTType(filenameExtension: ext) == type { return true }
            return !type.conforms(to: .text) && !type.conforms(to: .rtfd) && type != .data && type != .image
        }
        if let type = fileType ?? types.first(where: { $0 == .data && types.count == 1 }) {
            // The temporary URL is only valid during this callback.
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let url else { throw Failure(message: "无法读取附件") }
                        var name = suggested ?? url.lastPathComponent
                        if type == .png || type == .jpeg {
                            return try file(url, name: type == .png ? "image.png" : "image.jpg")
                        }
                        if (name as NSString).pathExtension.isEmpty, type.conforms(to: .image), let suffix = type.preferredFilenameExtension {
                            name += "." + suffix
                        }
                        return try file(url, name: name)
                    })
                }
            }
        }
        if provider.canLoadObject(ofClass: UIImage.self) {
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadObject(ofClass: UIImage.self) { value, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let image = value as? UIImage, let data = image.pngData() else {
                            throw Failure(message: "无法读取图片")
                        }
                        guard data.count <= limit else { throw tooLarge }
                        return Self(bytes: data, mime: "image/png")
                    })
                }
            }
        }
        if provider.canLoadObject(ofClass: NSURL.self) {
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadObject(ofClass: NSURL.self) { value, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let url = value as? URL else { throw Failure(message: "无法读取链接") }
                        return try url.isFileURL ? file(url) : text(url.absoluteString)
                    })
                }
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            provider.loadObject(ofClass: NSString.self) { value, error in
                continuation.resume(with: Result {
                    if let error { throw error }
                    guard let string = value as? String else { throw Failure(message: "不支持此内容") }
                    return try text(string)
                })
            }
        }
    }
}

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

    static func file(_ url: URL, name: String? = nil) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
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
        if let type = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .url) && !$0.conforms(to: .text) && !$0.conforms(to: .rtf) && !$0.conforms(to: .rtfd) }) {
            // The temporary URL is only valid during this callback.
            return try await withCheckedThrowingContinuation { continuation in
                provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                    continuation.resume(with: Result {
                        if let error { throw error }
                        guard let url else { throw Failure(message: "无法读取附件") }
                        var name = provider.suggestedName ?? url.lastPathComponent
                        if (name as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension {
                            name += "." + ext
                        }
                        return try file(url, name: name)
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

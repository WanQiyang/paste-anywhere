import Foundation
import Security

struct Failure: LocalizedError {
    let message: String
    var status = 0
    var errorDescription: String? { message }
}

struct Identity: Codable, Identifiable {
    let id, name: String
    let onlineDevices: Int?
}

struct Credentials: Codable {
    let user, device: Identity
    let token: String
    var label: String { "\(user.name)-\(device.name)" }
}

struct Account: Codable {
    let server: URL
    let auth: Credentials
    var api: API { API(server: server, token: auth.token) }

    // The extension is signed with the host's default keychain group.
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.ribo.pasteanywhere", kSecAttrAccount as String: "device"]
    }

    static func load() throws -> Self? {
        var query = Self.query
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else {
            throw Failure(message: "无法读取钥匙串")
        }
        return try JSONDecoder().decode(Self.self, from: data)
    }

    func save() throws {
        var query = Self.query
        query[kSecValueData as String] = try JSONEncoder().encode(self)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else {
            throw Failure(message: "无法保存设备凭证")
        }
    }

    static func remove() throws {
        let result = SecItemDelete(query as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else {
            throw Failure(message: "无法删除设备凭证")
        }
    }
}

struct Entry: Decodable, Identifiable {
    struct Attachment: Decodable {
        let id, name, mime: String
    }
    enum Kind: String, Decodable { case text, image, file }
    let id: String
    let size: Int
    let kind: Kind
    let text: String?
    let attachment: Attachment?
    let createdAt: Int64
    var number: Int64 { Int64(id) ?? 0 }
    var date: Date { Date(timeIntervalSince1970: Double(createdAt) / 1000) }
    var summary: String {
        switch kind {
        case .text: return String((text ?? "").prefix(200)).replacingOccurrences(of: "\n", with: " ")
        case .image: return "<图片>"
        case .file: return "<文件> " + (attachment?.name ?? "")
        }
    }
}

struct Event: Decodable {
    let type: String
    let itemId: String?
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct API {
    let server: URL
    var token: String? = nil
    static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 75
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func request(_ path: String, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: server.appending(path: "v1/\(path)"))
        r.httpMethod = method
        r.setValue("iOS", forHTTPHeaderField: "X-Paste-Platform")
        r.setValue(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                   forHTTPHeaderField: "X-Paste-Version")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    func socket() -> URLSessionWebSocketTask {
        var r = request("events")
        var url = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!
        url.scheme = url.scheme == "https" ? "wss" : "ws"
        r.url = url.url
        r.timeoutInterval = 20
        return Self.session.webSocketTask(with: r)
    }

    func check(_ response: URLResponse) throws {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if (200..<300).contains(code) { return }
        let messages = [400: token == nil ? "请检查设备名和配对码" : "内容无效或超出限制",
                        401: token == nil ? "配对码不正确" : "设备凭证已失效，请重新配对",
                        404: "内容或目标不存在", 409: "设备名已被使用", 413: "附件过大", 415: "不支持的格式"]
        throw Failure(message: messages[code] ?? "服务器错误（\(code)）", status: code)
    }

    @discardableResult
    func send(_ path: String, _ method: String, json: [String: String]? = nil,
              payload: Payload? = nil) async throws -> Data {
        var r = request(path, method: method)
        if let json {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONEncoder().encode(json)
        } else if let payload {
            r.setValue(payload.mime, forHTTPHeaderField: "Content-Type")
            r.httpBody = payload.bytes
            if let name = payload.filename {
                let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
                r.setValue(name.addingPercentEncoding(withAllowedCharacters: safe), forHTTPHeaderField: "X-Paste-Filename")
            }
        }
        let (data, response) = try await Self.session.data(for: r)
        try check(response)
        return data
    }

    func list<T: Decodable>(_ path: String, limit: Int? = nil) async throws -> [T] {
        var r = request(path)
        if let limit { r.url?.append(queryItems: [URLQueryItem(name: "limit", value: String(limit))]) }
        let (data, response) = try await Self.session.data(for: r)
        try check(response)
        return try JSONDecoder().decode([T].self, from: data)
    }

    func download(_ entry: Entry, progress: @MainActor (Int) -> Void) async throws -> Data {
        guard (0...Payload.limit).contains(entry.size) else { throw Payload.tooLarge }
        let (stream, response) = try await Self.session.bytes(for: request("entries/\(entry.id)/content"))
        try check(response)
        var data = Data(capacity: entry.size)
        for try await byte in stream {
            guard data.count < entry.size else { throw Failure(message: "附件大小不符") }
            data.append(byte)
            if data.count % 65536 == 0 {
                try Task.checkCancellation()
                await progress(data.count)
            }
        }
        guard data.count == entry.size else { throw Failure(message: "附件下载不完整") }
        return data
    }
}

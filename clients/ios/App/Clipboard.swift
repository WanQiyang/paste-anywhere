import SwiftUI

@MainActor @Observable final class Clipboard {
    private(set) var account: Account?
    private(set) var entries: [Entry] = []
    private(set) var users: [Identity] = []
    private(set) var connected = false
    private(set) var busy = false
    private(set) var message = ""
    var selection: Entry?
    var available: Bool { connected && !busy }
    private var cutoff: Int64 = 0
    private var refreshID = 0
    private var notice: Task<Void, Never>?
    private let cache = NSCache<NSString, NSData>()
    private(set) var dragKey = UUID().uuidString

    init() {
        cache.countLimit = 20
        cache.totalCostLimit = 64 * 1024 * 1024
        do { account = try Account.load() } catch { show(error.localizedDescription) }
    }

    func show(_ text: String) {
        notice?.cancel()
        message = text
        notice = Task {
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { message = "" }
        }
    }

    func pair(_ address: String, device: String, code: String) async {
        guard !busy, account == nil else { return }
        guard let server = URL(string: address), let host = server.host, !host.isEmpty,
              server.user == nil, server.password == nil, server.query == nil, server.fragment == nil,
              server.scheme == "https" || (server.scheme == "http" && ["localhost", "127.0.0.1"].contains(host)) else {
            return show("请输入有效的 HTTPS 服务器地址")
        }
        guard device.range(of: "^[A-Za-z0-9]{1,128}$", options: .regularExpression) != nil else {
            return show("设备名只能包含 1–128 个英文字母或数字")
        }
        busy = true
        defer { busy = false }
        do {
            let data = try await API(server: server).send("devices", "POST", json: ["invite": code, "deviceName": device])
            let auth = try JSONDecoder().decode(Credentials.self, from: data)
            guard !auth.device.id.isEmpty, auth.device.name == device, !auth.user.id.isEmpty,
                  auth.user.name.range(of: "^[A-Za-z0-9]{1,128}$", options: .regularExpression) != nil,
                  auth.token.count == 64, auth.token.allSatisfy(\.isHexDigit) else {
                throw Failure(message: "服务器返回数据不正确。")
            }
            let paired = Account(server: server, auth: auth)
            do { try paired.save() } catch {
                _ = try? await paired.api.send("devices/\(auth.label)", "DELETE")
                throw error
            }
            account = paired
            message = ""
        } catch { show("配对失败：" + error.localizedDescription) }
    }

    private func reset() {
        do { try Account.remove() } catch { show(error.localizedDescription) }
        account = nil
        connected = false
        selection = nil
        users = []
        entries = []
        cache.removeAllObjects()
        cutoff = 0
        dragKey = UUID().uuidString
    }

    private func handle(_ error: Error, for current: Account, silent: Bool = false) {
        guard current.auth.token == account?.auth.token, !Task.isCancelled else { return }
        if (error as? Failure)?.status == 401 { reset() } else if silent { return }
        show(error.localizedDescription)
    }

    func refresh() async {
        guard let current = account else { return }
        refreshID += 1
        let id = refreshID
        do {
            async let members: [Identity] = current.api.list("users")
            async let recent: [Entry] = current.api.list("entries", limit: 5)
            let (all, items) = try await (members, recent)
            guard id == refreshID, current.auth.token == account?.auth.token, !Task.isCancelled else { return }
            let me = current.auth.user.id
            users = all.sorted { a, b in
                if a.id == me || b.id == me { return a.id == me && b.id != me }
                return (a.name.lowercased(), a.name) < (b.name.lowercased(), b.name)
            }
            entries = items.filter { $0.number > cutoff }
        } catch { handle(error, for: current, silent: true) }
    }

    private func clear(through event: Event) {
        guard let id = Int64(event.itemId ?? "") else { return }
        cutoff = max(cutoff, id)
        entries.removeAll { $0.number <= cutoff }
        if let selection, selection.number <= cutoff { self.selection = nil }
        cache.removeAllObjects()
    }

    private var connectionID = UUID()
    func listen() async {
        guard let current = account else { return }
        let id = UUID()
        connectionID = id
        defer { if connectionID == id { connected = false } }
        while !Task.isCancelled && account?.auth.token == current.auth.token {
            let socket = current.api.socket()
            socket.resume()
            await withTaskCancellationHandler {
                do {
                    while !Task.isCancelled {
                        let frame = try await socket.receive()
                        guard !Task.isCancelled, connectionID == id, account?.auth.token == current.auth.token else { break }
                        let bytes: Data
                        switch frame {
                        case .data(let data): bytes = data
                        case .string(let string): bytes = Data(string.utf8)
                        @unknown default: continue
                        }
                        let event = try JSONDecoder().decode(Event.self, from: bytes)
                        switch event.type {
                        case "ready": connected = true
                        case "clipboard.cleared": clear(through: event)
                        case "clipboard.updated": break
                        default: continue
                        }
                        Task { await refresh() }
                    }
                } catch { handle(error, for: current, silent: true) }
            } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            socket.cancel(with: .goingAway, reason: nil)
            guard connectionID == id else { return }
            connected = false
            try? await Task.sleep(for: .seconds(3))
        }
    }

    func open(_ url: URL) {
        guard let current = account else { return show("请先配对，再重新分享") }
        guard !busy else { return show("操作进行中，请稍后重新分享") }
        selection = nil
        busy = true
        // An external open can cold-start the app before the WebSocket is ready.
        Task {
            defer { busy = false }
            do {
                let payload = try await Payload.open(url)
                try await upload(payload, for: current)
            } catch { handle(error, for: current) }
        }
    }

    private func upload(_ payload: Payload, for current: Account) async throws {
        guard account?.auth.token == current.auth.token else { return }
        try await current.api.send("entries", "POST", payload: payload)
        guard account?.auth.token == current.auth.token else { return }
        show("已上传")
        await refresh()
    }

    enum Action { case paste([NSItemProvider]), transfer(String, String), logout, clear }
    func perform(_ action: Action) async {
        guard let current = account, !busy else { return }
        if !connected {
            guard case .logout = action else { return }
        }
        busy = true
        defer { busy = false }
        do {
            switch action {
            case .logout:
                try await current.api.send("devices/\(current.auth.label)", "DELETE")
                if account?.auth.token == current.auth.token { reset() }
                return
            case .paste(let providers):
                let payload = try await Payload.read(providers)
                try await upload(payload, for: current)
                return
            case .transfer(let id, let user):
                guard entries.contains(where: { $0.id == id }) else { return }
                try await current.api.send("transfers", "POST", json: ["entryId": id, "userId": user])
            case .clear:
                let data = try await current.api.send("entries", "DELETE")
                guard account?.auth.token == current.auth.token else { return }
                clear(through: try JSONDecoder().decode(Event.self, from: data))
            }
            guard account?.auth.token == current.auth.token else { return }
            if case .transfer = action { show("已发送") } else { show("已清空") }
            await refresh()
        } catch { handle(error, for: current) }
    }

    func valid(_ entry: Entry) -> Bool {
        account != nil && selection?.id == entry.id && entry.number > cutoff
    }

    func content(_ entry: Entry, progress: @MainActor (Int) -> Void) async throws -> Data {
        guard let current = account, valid(entry), let attachment = entry.attachment else { throw CancellationError() }
        let key = attachment.id as NSString
        if let hit = cache.object(forKey: key) { return hit as Data }
        do {
            let bytes = try await current.api.download(entry, progress: progress)
            try Task.checkCancellation()
            guard current.auth.token == account?.auth.token, valid(entry) else { throw CancellationError() }
            cache.setObject(bytes as NSData, forKey: key, cost: bytes.count)
            return bytes
        } catch {
            handle(error, for: current, silent: true)
            throw error
        }
    }
}

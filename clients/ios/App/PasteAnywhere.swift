import SwiftUI
import UniformTypeIdentifiers

@main struct PasteAnywhere: App {
    @State private var clipboard = Clipboard()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: clipboard)
                .task(id: phase == .background ? nil : clipboard.account?.auth.token) {
                    guard phase != .background, clipboard.account != nil else { return }
                    async let events: Void = clipboard.listen()
                    while !Task.isCancelled && clipboard.account != nil {
                        await clipboard.refresh()
                        try? await Task.sleep(for: .seconds(5))
                    }
                    await events
                }
        }
    }
}

struct RootView: View {
    @Bindable var model: Clipboard
    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                if let account = model.account {
                    Dashboard(model: model, account: account)
                } else {
                    Pairing(model: model)
                }
                Text("Paste Anywhere · v" + (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 520).padding(.horizontal, 22).padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .overlay(alignment: .bottom) {
            if !model.message.isEmpty {
                Text(model.message).padding().background(.regularMaterial, in: Capsule()).padding()
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $model.selection) { entry in
            Preview(model: model, entry: entry)
        }
    }
}

private struct Pairing: View {
    let model: Clipboard
    @State private var address = ""
    @State private var device = ""
    @State private var code = ""

    var body: some View {
        let fields = [address, device, code].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        VStack(spacing: 18) {
            Image("app-icon").resizable().frame(width: 72, height: 72)
            Text("Paste Anywhere").font(.largeTitle.bold()).padding(.bottom, 24)
            VStack(alignment: .leading, spacing: 10) {
                Text("服务器地址")
                TextField("https://clip.example.com", text: $address).keyboardType(.URL)
                Text("设备名").padding(.top, 8)
                TextField("英文字母或数字", text: $device).keyboardType(.asciiCapable)
                Text("配对码").padding(.top, 8)
                SecureField("8 位配对码", text: $code).keyboardType(.asciiCapable)
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            Button {
                Task { await model.pair(fields[0], device: fields[1], code: fields[2]) }
            } label: {
                Text(model.busy ? "配对中…" : "配对").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).disabled(fields.contains(""))
        }
        .controlSize(.large).disabled(model.busy).frame(maxWidth: 380)
    }
}

private struct Dashboard: View {
    let model: Clipboard
    let account: Account
    @State private var confirmLogout = false
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Circle().fill(model.connected ? Color.green : .red).frame(width: 10, height: 10)
                Text(account.auth.label).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                if model.connected, let count = model.users.first(where: { $0.id == account.auth.user.id })?.onlineDevices {
                    Text("(\(count) 台在线)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("登出") { confirmLogout = true }.disabled(model.busy)
                    .alert("确定登出当前设备？", isPresented: $confirmLogout) {
                        Button("取消", role: .cancel) {}
                        Button("登出", role: .destructive) { Task { await model.perform(.logout) } }
                    }
            }
            Text("信任域").font(.headline).padding(.top, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(model.users) { user in
                        UserCard(model: model, user: user)
                    }
                }
            }.frame(height: 54)
            HStack {
                Text("在线剪贴板").font(.headline)
                Spacer()
                PasteControl { providers in Task { await model.perform(.paste(providers)) } }
                    .frame(width: 80, height: 36)
                Button("清空") { confirmClear = true }
                    .font(.system(size: 14)).foregroundStyle(.white).frame(width: 80, height: 36)
                    .background(.red, in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle()).disabled(model.entries.isEmpty)
                    .opacity(model.entries.isEmpty ? 0.45 : 1)
                    .alert("确定清空在线剪贴板？", isPresented: $confirmClear) {
                        Button("取消", role: .cancel) {}
                        Button("清空", role: .destructive) { Task { await model.perform(.clear) } }
                    }
            }.disabled(!model.available).opacity(model.available ? 1 : 0.55).padding(.top, 14)
            ForEach(0..<5, id: \.self) { index in
                Group {
                    if index < model.entries.count {
                        let entry = model.entries[index]
                        Button { model.selection = entry } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(entry.summary).lineLimit(1).truncationMode(entry.kind == .file ? .middle : .tail)
                                HStack {
                                    Text(bytes(entry.size))
                                    Spacer()
                                    Text(entry.date, format: .dateTime.month().day().hour().minute().second())
                                }.font(.caption).foregroundStyle(.secondary)
                            }.padding(.horizontal).frame(minHeight: 66).contentShape(Rectangle())
                        }.buttonStyle(.plain).draggable(model.dragKey + ":" + entry.id)
                    } else {
                        Color.clear.frame(height: 66)
                    }
                }.background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }
}

private struct UserCard: View {
    let model: Clipboard
    let user: Identity
    @State private var targeted = false
    var body: some View {
        HStack {
            Circle().fill((user.onlineDevices ?? 0) > 0 ? Color.green : .gray).frame(width: 8, height: 8)
            Text(user.name).lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal).frame(maxWidth: 200, minHeight: 48)
        .background(targeted ? Color.blue.opacity(0.25) : Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12))
        .dropDestination(for: String.self) { items, _ in
            let prefix = model.dragKey + ":"
            guard model.available, items.count == 1, let value = items.first, value.hasPrefix(prefix) else { return false }
            Task { await model.perform(.transfer(String(value.dropFirst(prefix.count)), user.id)) }
            return true
        } isTargeted: { targeted = $0 }
    }
}

private struct PasteControl: UIViewRepresentable {
    let action: ([NSItemProvider]) -> Void
    final class Target: UIView {
        var action: (([NSItemProvider]) -> Void)?
        override func paste(itemProviders: [NSItemProvider]) { action?(itemProviders) }
    }

    func makeCoordinator() -> Target {
        let target = Target()
        target.pasteConfiguration = UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.item.identifier])
        return target
    }

    func makeUIView(context: Context) -> UIPasteControl {
        let config = UIPasteControl.Configuration()
        config.displayMode = .labelOnly
        config.cornerStyle = .medium
        let control = UIPasteControl(configuration: config)
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) {
        context.coordinator.action = context.environment.isEnabled ? action : nil
        control.isUserInteractionEnabled = context.environment.isEnabled
    }
}

func bytes(_ count: Int) -> String {
    if count < 1024 { return "\(count) B" }
    let mib = count >= 1024 * 1024
    let number = Double(count) / (mib ? 1048576 : 1024)
    return number.formatted(.number.precision(.fractionLength(0...2))) + (mib ? " MiB" : " KiB")
}

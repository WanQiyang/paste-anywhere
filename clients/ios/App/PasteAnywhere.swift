import SwiftUI
import UniformTypeIdentifiers

@main struct PasteAnywhere: App {
    @State private var clipboard = Clipboard()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(model: clipboard)
                .onOpenURL { clipboard.open($0) }
                .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                    if let url = activity.webpageURL { clipboard.open(url) }
                }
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
        VStack(spacing: 4) {
            GeometryReader { viewport in
                ScrollView {
                    if let account = model.account {
                        Dashboard(model: model, account: account, height: viewport.size.height)
                            .padding(.horizontal, 24).frame(maxWidth: 520).frame(maxWidth: .infinity)
                    } else {
                        Pairing(model: model).padding(.horizontal, 24).padding(.vertical, 40)
                            .frame(maxWidth: 440).frame(maxWidth: .infinity, minHeight: viewport.size.height)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                Text("v\(version)").font(.system(size: 11)).foregroundStyle(.secondary)
                    .frame(height: 16).padding(.bottom, 28)
            }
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
        VStack(spacing: 20) {
            Image("app-icon").resizable().frame(width: 64, height: 64)
            Text("Paste Anywhere").font(.system(size: 32, weight: .medium)).padding(.bottom, 28)
            VStack(alignment: .leading, spacing: 10) {
                Text("服务器地址")
                TextField("https://clip.example.com", text: $address).keyboardType(.URL)
                Text("设备名").padding(.top, 8)
                TextField("英文字母或数字", text: $device).keyboardType(.asciiCapable)
                Text("配对码").padding(.top, 8)
                SecureField("8 位配对码", text: $code).keyboardType(.asciiCapable)
                Button {
                    Task { await model.pair(fields[0], device: fields[1], code: fields[2]) }
                } label: {
                    Text(model.busy ? "配对中…" : "配对").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).disabled(fields.contains("")).padding(.top, 20)
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
            .font(.system(size: 15)).padding(26).panel(radius: 20)
        }
        .controlSize(.large).disabled(model.busy).frame(maxWidth: 380)
    }
}

private struct Dashboard: View {
    let model: Clipboard
    let account: Account
    let height: CGFloat
    @State private var confirmLogout = false
    @State private var confirmClear = false

    private func fit(_ compact: CGFloat, _ regular: CGFloat) -> CGFloat {
        compact + (regular - compact) * min(1, max(0, (height - 628) / 100))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 11) {
                    Text("Paste Anywhere").font(.system(size: 26, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                    HStack(spacing: 8) {
                        Circle().fill(model.connected ? Color.green : .red).frame(width: 8, height: 8)
                            .accessibilityLabel(model.connected ? "已连接" : "未连接")
                        Text(account.auth.label).lineLimit(1).truncationMode(.middle)
                        if model.connected, let count = model.users.first(where: { $0.id == account.auth.user.id })?.onlineDevices {
                            Text("(\(count) 台在线)").fixedSize()
                        }
                    }.font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { confirmLogout = true } label: {
                    Image(systemName: "rectangle.portrait.and.arrow.right").font(.title3).frame(width: 40, height: 40)
                }.accessibilityLabel("登出").tint(.secondary).disabled(model.busy)
                    .alert("确定登出当前设备？", isPresented: $confirmLogout) {
                        Button("取消", role: .cancel) {}
                        Button("登出", role: .destructive) { Task { await model.perform(.logout) } }
                    }
            }
            Text("信任域").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                .padding(.top, fit(16, 24)).padding(.bottom, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.users) { user in
                        UserCard(model: model, user: user)
                            .frame(width: fit(76, 86), height: fit(76, 86))
                    }
                }
            }.frame(height: fit(76, 86)).padding(13).panel(radius: 18)
            HStack(spacing: 8) {
                Text("在线剪贴板").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                Spacer()
                PasteControl { providers in Task { await model.perform(.paste(providers)) } }
                    .frame(width: 80, height: 36)
                Button { confirmClear = true } label: {
                    Text("清空").font(.system(size: 14)).foregroundStyle(.red).frame(width: 80, height: 36)
                        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 7))
                }.disabled(model.entries.isEmpty)
                    .opacity(model.entries.isEmpty ? 0.45 : 1)
                    .alert("确定清空在线剪贴板？", isPresented: $confirmClear) {
                        Button("取消", role: .cancel) {}
                        Button("清空", role: .destructive) { Task { await model.perform(.clear) } }
                    }
            }.disabled(!model.available).opacity(model.available ? 1 : 0.55)
                .padding(.top, fit(18, 28)).padding(.bottom, 12)
            VStack(spacing: 9) {
                ForEach(0..<5, id: \.self) { index in
                    slot(index)
                }
            }
        }.padding(.top, fit(40, 64)).padding(.bottom, 12)
    }

    @ViewBuilder private func slot(_ index: Int) -> some View {
        let entry = index < model.entries.count ? model.entries[index] : nil
        let card = HStack(spacing: 12) {
            Text("0\(index + 1)").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 20)
            VStack(alignment: .leading, spacing: 5) {
                Text(entry?.summary ?? "暂无内容").font(.system(size: 14)).lineLimit(1)
                    .truncationMode(entry?.kind == .file ? .middle : .tail)
                if let entry {
                    HStack {
                        Text(bytes(entry.size))
                        Spacer()
                        Text(Self.time.string(from: entry.date))
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16).frame(height: fit(54, 62)).panel(radius: 12).contentShape(Rectangle())
        if let entry {
            Button { model.selection = entry } label: { card }
                .buttonStyle(.plain).disabled(model.busy).draggable(model.dragKey + ":" + entry.id)
        } else {
            card.opacity(0.6)
        }
    }

    private static let time: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "MM/dd HH:mm"
        return format
    }()
}

private extension View {
    func panel(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius)
        return background(Color(uiColor: .secondarySystemGroupedBackground), in: shape)
            .overlay(shape.strokeBorder(.secondary.opacity(0.15)))
    }
}

private struct UserCard: View {
    let model: Clipboard
    let user: Identity
    @State private var targeted = false
    var body: some View {
        let own = user.id == model.account?.auth.user.id
        VStack(spacing: 6) {
            Text(user.name.prefix(1).uppercased()).font(.system(size: 27, weight: .medium)).accessibilityHidden(true)
            Text(user.name).font(.system(size: 11)).lineLimit(1)
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(own ? Color.accentColor : .secondary)
        .background(targeted || own ? Color.blue.opacity(targeted ? 0.22 : 0.09) : Color(uiColor: .systemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.blue.opacity(targeted ? 1 : own ? 0.15 : 0), lineWidth: targeted ? 2 : 1))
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
        config.baseForegroundColor = .systemBlue
        config.baseBackgroundColor = .tertiarySystemFill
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

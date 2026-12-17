import SwiftUI
import UniformTypeIdentifiers

struct Preview: View {
    let model: Clipboard
    let entry: Entry
    @State private var image: UIImage?
    @State private var received = 0
    @State private var loading = false
    @State private var failure = ""
    @State private var operation: Operation?
    @State private var presentation: Presentation?
    @State private var directory: URL?

    private enum Operation { case preview, download, share }
    private struct Presentation: Identifiable {
        let id = UUID()
        let controller: UIViewController
    }

    var body: some View {
        VStack(spacing: 18) {
            Group {
                switch entry.kind {
                case .text:
                    ScrollView {
                        Text(entry.text ?? "").textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .image:
                    if let image { Image(uiImage: image).resizable().scaledToFit() }
                case .file:
                    ScrollView {
                        Image(systemName: "doc").font(.largeTitle).padding()
                        Text(entry.attachment?.name ?? "")
                        Text(bytes(entry.size)).foregroundStyle(.secondary)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if loading {
                ProgressView(value: Double(received), total: Double(max(1, entry.size)))
                Text("\(bytes(received)) / \(bytes(entry.size))").font(.caption)
            }
            if !failure.isEmpty {
                Text(failure).foregroundStyle(.red)
                if entry.kind == .image && image == nil { Button("重试") { operation = .preview } }
            }
            HStack {
                Button("关闭") { model.selection = nil }
                Group {
                    if entry.kind == .file {
                        Button("下载") { operation = .download }
                    } else {
                        Button("复制") {
                            guard model.valid(entry) else { return }
                            if let image { UIPasteboard.general.image = image }
                            else if let text = entry.text { UIPasteboard.general.string = text }
                            else { return }
                            model.selection = nil
                            model.show("已复制")
                        }
                    }
                    Button("分享") { operation = .share }
                }.disabled(loading || (entry.kind == .image && image == nil))
            }.buttonStyle(.bordered)
        }
        .padding(24)
        .onAppear { if entry.kind == .image && image == nil { operation = .preview } }
        .task(id: operation) {
            guard let operation else { return }
            await run(operation)
            self.operation = nil
        }
        .sheet(item: $presentation, onDismiss: clean) { item in ControllerView(controller: item.controller) }
        .onDisappear { if !model.valid(entry) { clean() } }
    }

    private func clean() {
        if let directory { try? FileManager.default.removeItem(at: directory) }
        directory = nil
    }

    @MainActor private func run(_ action: Operation) async {
        guard model.valid(entry) else { return }
        loading = true
        received = 0
        failure = ""
        defer { loading = false }
        do {
            if entry.kind == .text {
                presentShare(entry.text ?? "")
                return
            }
            let data = try await model.content(entry) { received = $0 }
            guard model.valid(entry), !Task.isCancelled else { return }
            if action == .preview {
                guard let decoded = UIImage(data: data) else { throw Failure(message: "无法解码图片") }
                image = decoded
                return
            }
            guard let name = entry.attachment?.name, !name.isEmpty, ![".", ".."].contains(name),
                  name == (name as NSString).lastPathComponent, !name.contains("\0") else {
                throw Failure(message: "无效的文件名")
            }
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            directory = folder
            let file = folder.appendingPathComponent(name)
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            if action == .download {
                presentation = Presentation(controller: UIDocumentPickerViewController(forExporting: [file], asCopy: true))
            } else { presentShare(file) }
        } catch {
            clean()
            failure = error.localizedDescription
        }
    }

    private func presentShare(_ item: Any) {
        presentation = Presentation(controller: UIActivityViewController(activityItems: [item], applicationActivities: nil))
    }
}

private struct ControllerView: UIViewControllerRepresentable {
    let controller: UIViewController
    func makeUIViewController(context: Context) -> UIViewController { controller }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}

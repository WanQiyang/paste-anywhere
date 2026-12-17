import UIKit

final class ShareController: UIViewController {
    private let label = UILabel()
    private let button = UIButton(type: .system)
    private var upload: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.numberOfLines = 0
        label.textAlignment = .center
        button.setTitle("取消", for: .normal)
        button.addTarget(self, action: #selector(close), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [label, button])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24)
        ])
        upload = Task {
            do {
                guard let account = try Account.load() else {
                    throw Failure(message: "请先在 Paste Anywhere 配对，并检查共享钥匙串签名")
                }
                label.text = "正在上传至 \(account.auth.label)…"
                let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
                let providers = items.flatMap { $0.attachments ?? [] }
                let payload: Payload
                if providers.isEmpty, items.count == 1, let text = items.first?.attributedContentText?.string {
                    payload = try Payload.text(text)
                } else {
                    payload = try await Payload.read(providers)
                }
                try Task.checkCancellation()
                guard try Account.load()?.auth.token == account.auth.token else { throw Failure(message: "配对已变更") }
                try await account.api.send("entries", "POST", payload: payload)
                label.text = "已上传"
                try await Task.sleep(for: .milliseconds(600))
                close()
            } catch {
                label.text = error.localizedDescription
                button.setTitle("关闭", for: .normal)
            }
        }
    }

    @objc private func close() {
        upload?.cancel()
        extensionContext?.completeRequest(returningItems: nil)
    }
}

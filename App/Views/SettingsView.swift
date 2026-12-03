import MirageKit
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("通用", systemImage: "gearshape") }
            EmulatorSettings().tabItem { Label("模拟器", systemImage: "cpu") }
            ArchiveSettings().tabItem { Label("归档", systemImage: "shippingbox") }
        }
        .frame(width: 560, height: 380)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @State private var choosing = false
    @AppStorage("shutdownOnQuit") private var shutdownOnQuit = true

    var body: some View {
        Form {
            Section {
                LabeledContent("资料库") {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(model.library.root.path).font(.callout.monospaced()).lineLimit(2).truncationMode(.middle)
                            .textSelection(.enabled)
                        HStack {
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([model.library.root]) }
                            Button("选择…") { choosing = true }
                        }
                        .controlSize(.small)
                    }
                }
            } footer: {
                Text("固件、设备和存储镜像保存在此处。eMMC 稀疏镜像可能增长到数 GB，请选择空间充足的磁盘。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("退出 Mirage 时关闭运行中的设备", isOn: $shutdownOnQuit)
            } footer: {
                Text("保留运行的设备会继续在后台运行，Mirage 和 miragectl 可重新连接。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder]) { r in
            if case .success(let url) = r { model.setLibraryRoot(url) }
        }
    }
}

private struct EmulatorSettings: View {
    @State private var custom = MirageLibrary.defaults.string(forKey: QEMULocator.overrideKey) ?? ""
    @State private var info: (version: String, boards: [String])?
    @State private var candidates = QEMULocator.candidates()

    var body: some View {
        Form {
            Section("QEMU") {
                ForEach(candidates) { c in
                    HStack {
                        Image(systemName: c.exists ? (c.url == QEMULocator.locate() ? "checkmark.circle.fill" : "circle") : "xmark.circle")
                            .foregroundStyle(c.exists ? (c.url == QEMULocator.locate() ? Color.green : Color.secondary) : Color.red.opacity(0.6))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title)
                            Text(c.url.path).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                    }
                }
                HStack {
                    TextField("自定义 qemu-system-arm", text: $custom, prompt: Text("/path/to/qemu-system-arm"))
                    Button("应用") {
                        MirageLibrary.defaults.set(custom, forKey: QEMULocator.overrideKey)
                        candidates = QEMULocator.candidates()
                        load()
                    }
                }
                if let info {
                    LabeledContent("版本", value: info.version)
                    LabeledContent("开发板", value: info.boards.joined(separator: ", "))
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: load)
    }

    private func load() {
        Task.detached {
            guard let q = QEMULocator.locate() else { return }
            let v = QEMULocator.version(of: q) ?? "?"
            let b = QEMULocator.boards(of: q)
            await MainActor.run { info = (v, b) }
        }
    }
}

private struct ArchiveSettings: View {
    @State private var token = MirageLibrary.defaults.string(forKey: FirmwareArchiveClient.tokenKey) ?? ""

    var body: some View {
        Form {
            Section {
                LabeledContent("仓库", value: FirmwareArchiveClient.repository)
                SecureField("GitHub 令牌", text: $token, prompt: Text("可选"))
                    .onSubmit(save)
                    .onChange(of: token) { save() }
            } footer: {
                Text("通过 GitHub API 获取发行列表。未设置令牌时每小时限 60 次请求；可填写无需额外权限的令牌。下载不计入此限制。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func save() {
        MirageLibrary.defaults.set(token, forKey: FirmwareArchiveClient.tokenKey)
    }
}

import MirageKit
import SwiftUI
import UniformTypeIdentifiers

/// Watchfaces and quick apps on the device, through the companion core over the
/// emulator's Bluetooth bridge.
struct AppsTab: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice
    @State private var importing = false
    @State private var dropTargeted = false
    @State private var showLog = false

    var body: some View {
        let ab = model.astrobox
        let session = model.session(device.id)
        let connected = ab.isConnected(device.id)
        VStack(alignment: .leading, spacing: 0) {
            if !ab.isAvailable {
                Unavailable(icon: "shippingbox", title: "伴侣核心尚未构建",
                            text: "运行 Scripts/build-companion-core.sh 并重新构建 Mirage 后，即可管理表盘和快应用。")
            } else if !device.binding.bound {
                Unavailable(icon: "link.badge.plus", title: "设备尚未配对",
                            text: "伴侣核心需要连接已配对的设备，请在“配对”页启用“已与手机配对”。")
            } else if !device.options.bluetoothBridge {
                Unavailable(icon: "antenna.radiowaves.left.and.right.slash", title: "蓝牙桥接已关闭",
                            text: "请在设备设置中启用蓝牙桥接。")
            } else if !session.state.isActive {
                Unavailable(icon: "power", title: "设备尚未运行",
                            text: "启动设备后连接伴侣核心。")
            } else {
                connection(ab: ab, session: session, connected: connected)
                if connected {
                    installSection(ab: ab)
                    watchfaces(ab: ab)
                    quickApps(ab: ab)
                }
                if let err = ab.lastError, ab.deviceID == device.id {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).padding(.top, 10).textSelection(.enabled)
                }
                DisclosureGroup("伴侣日志", isExpanded: $showLog) {
                    ScrollView {
                        Text(ab.log.suffix(300).joined(separator: "\n"))
                            .font(.system(size: 10, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(height: 180)
                }
                .font(.callout)
                .padding(.top, 14)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: Self.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { install(urls) }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard connected else { return false }
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in install([url]) } }
                }
            }
            return true
        }
        .overlay {
            if dropTargeted && connected {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6]))
            }
        }
    }

    static let types: [UTType] = [UTType(filenameExtension: "rpk") ?? .data, UTType(filenameExtension: "mwz") ?? .data, UTType(filenameExtension: "canopus") ?? .data, .data]

    private func install(_ urls: [URL]) {
        for url in urls {
            guard let kind = AstroBoxService.Kind.of(url) else {
                model.report("不支持的文件", "\(url.lastPathComponent): install .rpk quick apps, Canopus packages (.canopus), or watchface packages (.bin, .mwz).")
                continue
            }
            let access = url.startAccessingSecurityScopedResource()
            Task {
                await model.astrobox.install(url, kind: kind)
                if access { url.stopAccessingSecurityScopedResource() }
            }
        }
    }

    @ViewBuilder
    private func connection(ab: AstroBoxService, session: DeviceSession, connected: Bool) -> some View {
        InspectorSection(title: "Companion") {
            HStack(spacing: 10) {
                Image(systemName: connected ? "checkmark.circle.fill" : "antenna.radiowaves.left.and.right")
                    .foregroundStyle(connected ? .green : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    if connected, let info = ab.info {
                        Text(info.name.isEmpty ? "已连接" : info.name)
                        Text("\(info.model) · \(info.firmwareVersion)").font(.caption).foregroundStyle(.secondary)
                    } else if ab.state == .connecting && ab.deviceID == device.id {
                        Text("正在连接…")
                        Text("首次连接时请在设备上确认配对请求。").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("未连接")
                        Text(ab.deviceID != nil && ab.deviceID != device.id && ab.state == .connected
                             ? "已连接到其他设备" : "Bluetooth bridge 127.0.0.1:\(session.bluetoothPort.map(String.init) ?? "—")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if connected {
                    Button("断开连接") { Task { await ab.disconnect() } }.controlSize(.small)
                } else if ab.state == .connecting && ab.deviceID == device.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button("连接") {
                        guard let port = session.bluetoothPort else { return }
                        Task {
                            await ab.connect(device: device, port: port,
                                             stateDirectory: model.library.paths(for: device).astrobox)
                        }
                    }
                    .controlSize(.small)
                    .disabled(session.bluetoothPort == nil || session.state != .running)
                }
            }
            .padding(.vertical, 10)
            if connected, let info = ab.info {
                InfoRow(label: "序列号", value: info.serialNumber, mono: true)
                InfoRow(label: "固件", value: info.firmwareVersion)
                if let b = info.battery { InfoRow(label: "电池", value: "\(b)%") }
            }
        }
    }

    @ViewBuilder
    private func installSection(ab: AstroBoxService) -> some View {
        InspectorSection {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("安装")
                    Text("将 .canopus、.rpk 快应用或表盘包拖到此处").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("选择…") { importing = true }.controlSize(.small)
            }
            .padding(.vertical, 9)
            ForEach(ab.installs) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(i.file).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(Int(i.progress * 100))%").monospacedDigit().foregroundStyle(.secondary)
                    }
                    ProgressView(value: i.progress)
                    Text(i.message).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.vertical, 8)
            }
        }
    }

    @ViewBuilder
    private func watchfaces(ab: AstroBoxService) -> some View {
        InspectorSection(title: "表盘") {
            if ab.watchfaces.isEmpty {
                Text(ab.loadingApps ? "正在加载…" : "无").foregroundStyle(.secondary).padding(.vertical, 9)
            }
            ForEach(ab.watchfaces) { w in
                HStack {
                    Image(systemName: w.current ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(w.current ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(w.name).lineLimit(1)
                        Text(w.id).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Menu {
                        Button("使用") { Task { await ab.setWatchface(w.id) } }.disabled(w.current)
                        Button("移除", role: .destructive) { Task { await ab.removeWatchface(w.id) } }.disabled(!w.canRemove)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private func quickApps(ab: AstroBoxService) -> some View {
        InspectorSection(title: "快应用") {
            if ab.quickApps.isEmpty {
                Text(ab.loadingApps ? "正在加载…" : "无").foregroundStyle(.secondary).padding(.vertical, 9)
            }
            ForEach(ab.quickApps) { app in
                HStack {
                    Image(systemName: "app.dashed").foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name.isEmpty ? app.packageName : app.name).lineLimit(1)
                        Text([app.packageName, app.version].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Menu {
                        Button("打开") { Task { await ab.launch(app) } }
                        Button("移除", role: .destructive) { Task { await ab.remove(app) } }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                .padding(.vertical, 6)
            }
        }
        HStack {
            Spacer()
            Button { Task { await ab.refreshApps() } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                .controlSize(.small)
                .disabled(ab.loadingApps)
        }
        .padding(.top, 8)
    }
}

private struct Unavailable: View {
    let icon: String
    let title: String
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(.secondary)
            Text(title).font(.headline)
            Text(.init(text)).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

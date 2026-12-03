import MirageKit
import SwiftUI
import UniformTypeIdentifiers

struct NewDeviceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    var initialFirmware: String?

    @State private var firmwareID: String?
    @State private var profileID: String?
    @State private var name = ""
    @State private var binding = BindInfo.generate()
    @State private var options = RuntimeOptions()
    @State private var identity: FactoryIdentity?
    @State private var importing = false
    @State private var advanced = false

    var body: some View {
        let firmware = firmwareID.flatMap(model.firmware)
        let candidates = firmware.map { fw in model.profiles.filter { $0.runs(fw) } } ?? []
        let profile = candidates.first { $0.id == profileID } ?? candidates.first
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                firmwareList
                    .frame(width: 300)
                Divider()
                Form {
                    if let firmware, let profile {
                        Section {
                            HStack(spacing: 14) {
                                DeviceGlyph(profile: profile, size: 46, active: true)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(firmware.marketingName).font(.headline)
                                    Text("HyperOS \(firmware.version) · \(profile.chip.uppercased()) · \(profile.storage.kindTitle)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            TextField("名称", text: $name, prompt: Text(firmware.marketingName))
                            if candidates.count > 1 {
                                Picker("配置", selection: Binding(get: { profile.id }, set: { profileID = $0 })) {
                                    ForEach(candidates) { Text($0.name).tag($0.id) }
                                }
                            } else {
                                LabeledContent("配置", value: profile.name)
                            }
                        }
                        Section {
                            Toggle("已与手机配对", isOn: $binding.bound)
                            if binding.bound {
                                LabeledContent("AuthKey") {
                                    HStack {
                                        TextField("", text: $binding.authKey).font(.body.monospaced()).labelsHidden()
                                        Button { binding.authKey = BindInfo.randomKey() } label: { Image(systemName: "arrow.clockwise") }
                                            .buttonStyle(.borderless)
                                            .help("生成")
                                    }
                                }
                            }
                        } header: { Text("配对") } footer: {
                            Text(binding.bound
                                 ? "设备初始状态为已配对，伴侣应用可通过此 AuthKey 连接。填写已有伴侣的密钥可复用配对。"
                                 : "设备将进入设置向导。此固件不支持离线首次配对。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Section("启动") {
                            Toggle("在控制台启用 NuttX Shell", isOn: $options.shell)
                            Toggle("供伴侣应用使用的蓝牙桥接", isOn: $options.bluetoothBridge)
                        }
                        if let id = identity {
                            Section("出厂身份", isExpanded: $advanced) {
                                TextField("设备 ID", text: Binding(get: { id.did }, set: { identity = id.withDID($0) }))
                                TextField("序列号", text: Binding(get: { id.serial }, set: { identity = id.withSerial($0) }))
                                TextField("蓝牙", text: Binding(get: { id.bluetoothAddress }, set: { identity = id.withAddress($0) }))
                            }
                        }
                    } else {
                        ContentUnavailableView("选择固件", systemImage: "shippingbox",
                                               description: Text("从左侧选择固件包、导入本地固件，或从 MiWear 固件归档下载。"))
                    }
                }
                .formStyle(.grouped)
                .onChange(of: firmwareID) { profileID = nil }
                .task(id: profile?.id) {
                    identity = profile.map { FactoryIdentity.generate(for: $0) }
                }
            }
            Divider()
            HStack {
                Button("导入固件包…") { importing = true }
                Button("固件归档…") {
                    openWindow(id: "archives")
                    dismiss()
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("创建") {
                    guard let firmware, let profile else { return }
                    model.createDevice(name: name, firmware: firmware, profile: profile, binding: binding,
                                       options: options, identity: identity ?? FactoryIdentity.generate(for: profile))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(firmware == nil || profile == nil || (binding.bound && !BindInfo.isValidKey(binding.authKey)))
            }
            .padding()
        }
        .frame(width: 780, height: 540)
        .onAppear {
            firmwareID = initialFirmware ?? model.firmwares.first(where: { fw in model.profiles.contains { $0.runs(fw) } })?.id
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .data, .folder]) { r in
            if case .success(let url) = r { model.importFirmware(at: url) }
        }
    }

    private var firmwareList: some View {
        List(selection: $firmwareID) {
            let grouped = Dictionary(grouping: model.firmwares) { $0.marketingName }
            ForEach(grouped.keys.sorted(), id: \.self) { key in
                Section(key) {
                    ForEach(grouped[key]!) { fw in
                        let runs = model.profiles.contains { $0.runs(fw) }
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("HyperOS \(fw.version)")
                                Text(fw.product).font(.caption.monospaced()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !runs {
                                Text("无配置").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        .tag(fw.id)
                        .disabled(!runs)
                    }
                }
            }
            if !model.archive.importsInProgress.isEmpty {
                Section("正在导入") {
                    ForEach(model.archive.importsInProgress, id: \.0) { path, t in
                        VStack(alignment: .leading) {
                            Text(URL(fileURLWithPath: path).lastPathComponent).lineLimit(1)
                            ProgressView(value: t.progress)
                        }
                    }
                }
            }
        }
        .overlay {
            if model.firmwares.isEmpty && model.archive.importsInProgress.isEmpty {
                ContentUnavailableView("暂无固件", systemImage: "shippingbox",
                                       description: Text("导入或下载官方完整 OTA 固件包。"))
            }
        }
    }
}

private extension FactoryIdentity {
    func withDID(_ s: String) -> FactoryIdentity { var c = self; c.did = s; return c }
    func withSerial(_ s: String) -> FactoryIdentity { var c = self; c.serial = s; return c }
    func withAddress(_ s: String) -> FactoryIdentity { var c = self; c.bluetoothAddress = s; return c }
}

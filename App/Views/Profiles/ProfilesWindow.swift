import MirageKit
import SwiftUI

/// Device profiles: built-in boards and user variants of them.
struct ProfilesWindow: View {
    @Environment(AppModel.self) private var model
    @State private var selection: String?
    @State private var boards: [String] = []

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("内置") {
                    ForEach(model.profiles.filter(\.builtin)) { row($0) }
                }
                let custom = model.profiles.filter { !$0.builtin }
                if !custom.isEmpty {
                    Section("自定义") {
                        ForEach(custom) { row($0) }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
            .toolbar {
                ToolbarItem {
                    Menu {
                        ForEach(model.profiles) { p in
                            Button("基于 \(p.name)") { duplicate(p) }
                        }
                    } label: { Label("新建配置", systemImage: "plus") }
                }
            }
        } detail: {
            if let p = model.profile(selection ?? "") {
                ProfileEditor(profile: p, boards: boards, onDuplicate: { duplicate(p) })
                    .id(p.id)
            } else {
                ContentUnavailableView("选择设备配置", systemImage: "cpu")
            }
        }
        .frame(minWidth: 820, minHeight: 560)
        .onAppear {
            if selection == nil { selection = model.profiles.first?.id }
            Task.detached {
                let b = QEMULocator.locate().map(QEMULocator.boards) ?? []
                await MainActor.run { boards = b }
            }
        }
    }

    private func row(_ p: DeviceProfile) -> some View {
        HStack(spacing: 10) {
            DeviceGlyph(profile: p, size: 28, active: true)
            VStack(alignment: .leading, spacing: 1) {
                Text(p.name).lineLimit(1)
                Text("\(p.id) · \(p.chip)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if p.builtin { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.tertiary) }
        }
        .tag(p.id)
    }

    private func duplicate(_ p: DeviceProfile) {
        var c = p
        var n = 1
        repeat {
            c.id = "\(p.id)-custom\(n == 1 ? "" : String(n))"
            n += 1
        } while model.profile(c.id) != nil
        c.name = "\(p.name) (Custom)"
        c.builtin = false
        model.saveProfile(c)
        selection = c.id
    }
}

private struct ProfileEditor: View {
    @Environment(AppModel.self) private var model
    let profile: DeviceProfile
    let boards: [String]
    let onDuplicate: () -> Void
    @State private var p: DeviceProfile
    @State private var prefixes = ""
    @State private var confirmDelete = false

    init(profile: DeviceProfile, boards: [String], onDuplicate: @escaping () -> Void) {
        self.profile = profile
        self.boards = boards
        self.onDuplicate = onDuplicate
        _p = State(initialValue: profile)
        _prefixes = State(initialValue: profile.productPrefixes.joined(separator: ", "))
    }

    var body: some View {
        let locked = profile.builtin
        VStack(spacing: 0) {
            HStack(spacing: 20) {
                DeviceChrome(profile: p, scale: 0.32) { Color.black }
                VStack(alignment: .leading, spacing: 6) {
                    Text(p.name).font(.title2.weight(.semibold))
                    Text(p.notes.isEmpty ? "\(p.chip) · board \(p.qemuBoard)" : p.notes)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if locked {
                        HStack {
                            Text("内置配置与 qemu-miwear 中的开发板一致。").font(.caption).foregroundStyle(.secondary)
                            Button("复制并自定义", action: onDuplicate).controlSize(.small)
                        }
                    }
                }
                Spacer()
            }
            .padding(20)
            Divider()
            Form {
                Section("身份信息") {
                    TextField("名称", text: $p.name)
                    LabeledContent("标识符", value: p.id)
                    Picker("设备类型", selection: $p.family) {
                        ForEach(DeviceProfile.Family.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    TextField("固件机型", text: $prefixes, prompt: Text("miwear.watch.p67, …"))
                    ColorPicker("强调色", selection: Binding(get: { Color(hex: p.accent) ?? .gray }, set: { p.accent = $0.hexString }))
                    TextField("说明", text: $p.notes, axis: .vertical).lineLimit(1...3)
                }
                Section("模拟器") {
                    TextField("芯片（CHIP=）", text: $p.chip)
                    if boards.isEmpty {
                        TextField("QEMU 开发板", text: $p.qemuBoard)
                    } else {
                        Picker("QEMU 开发板", selection: $p.qemuBoard) {
                            ForEach(Array(Set(boards + [p.qemuBoard])).sorted(), id: \.self) { Text($0).tag($0) }
                        }
                    }
                    Stepper("控制台 UART：\(p.consoleUART)", value: $p.consoleUART, in: 0...7)
                    Stepper("UART 数量：\(p.uartCount)", value: $p.uartCount, in: 1...8)
                }
                Section("显示") {
                    HStack {
                        TextField("宽度", value: $p.screen.width, format: .number)
                        Text("×")
                        TextField("高度", value: $p.screen.height, format: .number)
                    }
                    Picker("形状", selection: $p.screen.shape) {
                        Text("圆角矩形").tag(DeviceProfile.Screen.Shape.roundedRect)
                        Text("圆形").tag(DeviceProfile.Screen.Shape.circle)
                    }
                    if p.screen.shape == .roundedRect {
                        LabeledContent("圆角半径") {
                            Slider(value: $p.screen.cornerRadius, in: 0...Double(min(p.screen.width, p.screen.height) / 2))
                        }
                    }
                }
                Section("硬件按键") {
                    ForEach($p.buttons) { $b in
                        HStack {
                            TextField("标题", text: $b.title)
                            TextField("QEMU 键码", text: $b.qcode).frame(width: 90).font(.body.monospaced())
                            Picker("", selection: $b.placement) {
                                Text("表冠").tag(DeviceProfile.HardwareButton.Placement.crown)
                                Text("右侧上方").tag(DeviceProfile.HardwareButton.Placement.rightUpper)
                                Text("右侧下方").tag(DeviceProfile.HardwareButton.Placement.rightLower)
                                Text("左侧").tag(DeviceProfile.HardwareButton.Placement.left)
                            }
                            .labelsHidden()
                            .frame(width: 130)
                            Button { p.buttons.removeAll { $0.id == b.id } } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                        }
                    }
                    Button("添加按键") {
                        p.buttons.append(.init(id: UUID().uuidString, title: "Button", qcode: "home",
                                               placement: .rightLower, symbol: "button.horizontal.top.press"))
                    }
                    Text("开发板 gpio-keys 设备监听的键码（hw/arm/bes_board.c）。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                StorageEditor(storage: $p.storage)
                Section("已生成的身份") {
                    TextField("设备 ID 前缀", text: $p.defaults.didPrefix)
                    TextField("序列号前缀", text: $p.defaults.psnPrefix)
                }
            }
            .formStyle(.grouped)
            .disabled(locked)
            if !locked {
                Divider()
                HStack {
                    Button("删除配置…", role: .destructive) { confirmDelete = true }
                    Spacer()
                    Button("还原") { p = profile; prefixes = profile.productPrefixes.joined(separator: ", ") }
                    Button("保存") {
                        var q = p
                        q.productPrefixes = prefixes.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        model.saveProfile(q)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(12)
            }
        }
        .confirmationDialog("删除 \(p.name)？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) { model.deleteProfile(p.id) }
        }
    }
}

private struct StorageEditor: View {
    @Binding var storage: StorageLayout

    var body: some View {
        Section("存储") {
            Toggle("持久化启动 NOR（flash-image）", isOn: $storage.mainNOR)
            Toggle("传感器 NOR", isOn: Binding(get: { storage.sensorNORSize != nil },
                                                  set: { storage.sensorNORSize = $0 ? 0x80_0000 : nil }))
            Picker("大容量存储", selection: Binding(get: { storage.nand != nil ? 1 : storage.emmc != nil ? 2 : 0 }, set: { v in
                storage.nand = v == 1 ? (storage.nand ?? DeviceProfile.p67.storage.nand) : nil
                storage.emmc = v == 2 ? (storage.emmc ?? DeviceProfile.q63.storage.emmc) : nil
            })) {
                Text("无").tag(0)
                Text("SPI NAND").tag(1)
                Text("eMMC").tag(2)
            }
            if let nand = Binding($storage.nand) {
                TextField("资源镜像", text: nand.resourceImage)
                HStack {
                    TextField("块数", value: nand.blocks, format: .number)
                    TextField("每块页数", value: nand.pagesPerBlock, format: .number)
                    TextField("页", value: nand.pageSize, format: .number)
                    TextField("OOB", value: nand.oobSize, format: .number)
                }
                .font(.callout)
            }
            if let emmc = Binding($storage.emmc) {
                Stepper("大小：\(emmc.wrappedValue.sizeGiB) GiB", value: emmc.sizeGiB, in: 1...64)
                TextField("romfs 分区", text: Binding(get: { emmc.wrappedValue.romfs.joined(separator: ", ") }, set: {
                    emmc.wrappedValue.romfs = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                }), axis: .vertical)
                .font(.callout.monospaced())
                ForEach(emmc.blank) { $b in
                    HStack {
                        TextField("分区", text: $b.name).font(.callout.monospaced())
                        TextField("MiB", value: $b.mib, format: .number).frame(width: 80)
                        Text("MiB").foregroundStyle(.secondary)
                    }
                }
            }
        }
        Section("出厂分区（littlefs）") {
            Picker("闪存", selection: $storage.factory.flash) {
                ForEach(FactoryPartition.Flash.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            TextField("偏移", value: $storage.factory.offset, format: .number)
            HStack {
                TextField("块大小", value: $storage.factory.blockSize, format: .number)
                TextField("块数", value: $storage.factory.blockCount, format: .number)
                TextField("I/O 大小", value: $storage.factory.ioSize, format: .number)
            }
            Picker("磁盘版本", selection: $storage.factory.diskVersion) {
                Text("2.0").tag(UInt32(0x0002_0000))
                Text("2.1").tag(UInt32(0x0002_0001))
            }
        }
    }
}

extension EMMCSpec.Blank: Identifiable {
    public var id: String { name }
}

import MirageKit
import SwiftUI

/// The main window, modelled on Xcode's Device Hub: devices on the left,
/// the selected device in the middle, its details on the right.
struct HubView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @SceneStorage("inspector") private var showInspector = true
    @SceneStorage("console") private var showConsole = false
    @SceneStorage("inspectorTab") private var inspectorTab: InspectorTab = .info
    @SceneStorage("workspaceMode") private var workspaceMode = false
    @State private var zoom: ZoomMode = .natural
    @State private var scaleBox = ScaleBox()
    @AppStorage("consoleHeight") private var consoleHeight: Double = 280
    @State private var showSettings = false
    @State private var columns: NavigationSplitViewVisibility = .all

    var body: some View {
        @Bindable var model = model
        NavigationSplitView(columnVisibility: $columns) {
            DeviceSidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            detail
        }
        .inspector(isPresented: $showInspector) {
            Group {
                if let d = model.device(model.selection) {
                    InspectorView(device: d, tab: $inspectorTab)
                } else {
                    Color.clear
                }
            }
            .inspectorColumnWidth(min: 290, ideal: 330, max: 440)
            .toolbar {
                ToolbarSpacer(.flexible, placement: .primaryAction)
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showSettings = true } label: { Label("设备设置", systemImage: "slider.horizontal.3") }
                        .disabled(model.selection == nil)
                    Button { showConsole.toggle() } label: { Label("控制台", systemImage: "doc.text") }
                        .disabled(model.selection == nil)
                        .help("切换 NSH 控制台")
                    Button { if let id = model.selection { openWindow(id: "files", value: id) } } label: {
                        Label("文件", systemImage: "folder")
                    }
                    .disabled(model.selection == nil)
                    .help("浏览设备文件")
                    Button { showInspector.toggle() } label: { Label("检查器", systemImage: "sidebar.right") }
                }
            }
        }
        .sheet(isPresented: $model.showNewDevice) {
            NewDeviceSheet(initialFirmware: model.newDeviceFirmware)
        }
        .sheet(isPresented: $showSettings) {
            if let d = model.device(model.selection) { DeviceSettingsSheet(device: d) }
        }
        .alert(item: $model.alert) { a in
            Alert(title: Text(a.title), message: a.message.isEmpty ? nil : Text(a.message))
        }
        .focusedSceneValue(\.hubActions, HubActions(showConsole: $showConsole, zoom: $zoom, workspace: $workspaceMode))
    }

    @ViewBuilder
    private var detail: some View {
        if workspaceMode {
            VStack(spacing: 0) {
                WorkspaceView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showConsole, let d = model.device(model.selection) {
                    DrawerHandle(height: $consoleHeight)
                    ConsolePane(device: d)
                        .id(d.id)
                        .frame(height: consoleHeight)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationTitle("工作区")
            .navigationSubtitle(workspaceSubtitle)
            .toolbar {
                ToolbarItem(placement: .navigation) { ViewModePicker(workspace: $workspaceMode) }
                WorkspaceToolbar(model: model)
                if let d = model.device(model.selection) {
                    DeviceToolbar(device: d, showConsole: $showConsole)
                }
            }
        } else if let d = model.device(model.selection) {
            VStack(spacing: 0) {
                DeviceStage(device: d, zoom: $zoom, scaleBox: scaleBox)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if showConsole {
                    DrawerHandle(height: $consoleHeight)
                    ConsolePane(device: d)
                        .id(d.id)
                        .frame(height: consoleHeight)
                }
            }
            // Keep the split column's minimum independent of the console drawer.
            // Otherwise its hosting controller can feed changing minima back into layout.
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .navigationTitle(d.name)
            .navigationSubtitle(model.firmware(d.firmwareID).map { "HyperOS \($0.version)" } ?? "")
            .toolbar {
                ToolbarItem(placement: .navigation) { ViewModePicker(workspace: $workspaceMode) }
                DeviceToolbar(device: d, showConsole: $showConsole)
            }
            .background(Color(nsColor: .underPageBackgroundColor).opacity(0.35))
        } else {
            ContentUnavailableView {
                Label("暂无设备", systemImage: "applewatch.slash")
            } description: {
                Text("从官方固件包创建虚拟设备。")
            } actions: {
                Button("新建设备…") { model.newDevice() }
                Button("浏览固件归档…") { openWindow(id: "archives") }
            }
        }
    }
}

private extension HubView {
    var workspaceSubtitle: String {
        let ws = model.workspace
        let running = ws.tiles.filter { model.state(of: $0.id).isActive }.count
        let n = ws.tiles.count
        return n == 0 ? "" : "\(n) 台设备 · \(running) 台运行中"
    }
}

/// Divider above the console; drag to resize it.
private struct DrawerHandle: View {
    @Binding var height: Double
    @State private var start: Double?

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { v in
                    if start == nil { start = height }
                    height = min(700, max(140, (start ?? height) - v.translation.height))
                }
                .onEnded { _ in start = nil })
    }
}

struct HubActions {
    var showConsole: Binding<Bool>
    var zoom: Binding<ZoomMode>
    var workspace: Binding<Bool>
}

extension FocusedValues {
    @Entry var hubActions: HubActions?
}

private struct DeviceToolbar: ToolbarContent {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice
    @Binding var showConsole: Bool

    var body: some ToolbarContent {
        let session = model.session(device.id)
        let profile = model.profile(device.profileID)
        let active = session.state.isActive

        ToolbarItemGroup {
            if let profile {
                ForEach(profile.buttons) { button in
                    Button {
                        Task { await session.press(button.qcode) }
                    } label: {
                        Label(button.title, systemImage: button.symbol)
                    }
                    .help("按下 \(button.title)")
                    .disabled(session.state != .running)
                }
            }
            BatteryToolbarButton(device: device)
            Button { screenshot(session) } label: { Label("截图", systemImage: "camera") }
                .help("保存截图")
                .disabled(!active)
            Button {
                showConsole.toggle()
            } label: {
                Label("控制台", systemImage: "terminal")
            }
            .help("切换 NSH 控制台")
        }

        ToolbarSpacer(.fixed)
        ToolbarItemGroup {
            if active {
                Button { model.shutdown(device.id) } label: { Label("关机", systemImage: "stop.fill") }
                    .help("关机")
                    .disabled(session.state == .stopping)
            } else {
                Button { model.boot(device.id) } label: { Label("启动", systemImage: "play.fill") }
                    .help("启动")
                    .disabled(model.deviceJobs[device.id] != nil)
            }
            Menu {
                Button("重新启动") { model.restart(device.id) }.disabled(!active)
                if session.state == .paused {
                    Button("继续运行") { Task { await session.resume() } }
                } else {
                    Button("暂停") { Task { await session.pause() } }.disabled(session.state != .running)
                }
                Button("强制退出") { session.forceQuit() }.disabled(!active)
                Divider()
                Button("复制 QEMU 命令行") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(session.commandLine ?? "", forType: .string)
                }
                .disabled(session.commandLine == nil)
                Button("在访达中显示日志") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.library.paths(for: device).logs])
                }
                Divider()
                Button("抹掉所有内容和设置…") { model.eraseDevice(device.id) }.disabled(active)
            } label: {
                Label("更多", systemImage: "ellipsis")
            }
        }

    }

    private func screenshot(_ session: DeviceSession) {
        guard let png = session.screenshotPNG() else { return }
        let dir = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        let stamp = Date().formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false))
            .replacingOccurrences(of: ":", with: ".")
        let url = dir.appendingPathComponent("\(device.name) \(stamp).png")
        do {
            try png.write(to: url)
            NSSound(named: "Grab")?.play()
        } catch {
            model.report(error, "无法保存截图")
        }
    }
}

// MARK: - Sidebar

struct DeviceSidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @State private var search = ""
    @AppStorage("sidebarFamily") private var family = "all"

    var body: some View {
        @Bindable var model = model
        let shown = model.devices.filter { d in
            (search.isEmpty || d.name.localizedCaseInsensitiveContains(search)
                || (model.firmware(d.firmwareID)?.version.contains(search) ?? false))
                && (family == "all" || model.profile(d.profileID)?.family.rawValue == family)
        }
        let running = shown.filter { model.state(of: $0.id).isActive }
        let idle = shown.filter { !model.state(of: $0.id).isActive }
        List(selection: $model.selection) {
            if !running.isEmpty {
                Section("运行中") {
                    ForEach(running) { DeviceRow(device: $0).tag($0.id) }
                }
            }
            Section("可用设备") {
                ForEach(idle) { DeviceRow(device: $0).tag($0.id) }
            }
        }
        .searchable(text: $search, placement: .sidebar)
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let d = model.device(id) {
                let active = model.state(of: id).isActive
                Button(active ? "关机" : "启动") { active ? model.shutdown(id) : model.boot(id) }
                Button(model.workspace.contains(id) ? "从工作区移除" : "在工作区显示") {
                    model.workspace.toggle(id)
                }
                Button("复制设备") { model.duplicateDevice(id) }.disabled(active)
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([model.library.deviceDirectory(d.id)]) }
                Divider()
                Button("删除", role: .destructive) { model.deleteDevice(id) }.disabled(active)
            }
        } primaryAction: { ids in
            if let id = ids.first, !model.state(of: id).isActive { model.boot(id) }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { model.newDevice() } label: { Label("新建设备", systemImage: "plus") }
                    .help("新建设备")
                Menu {
                    Picker("显示", selection: $family) {
                        Text("所有设备").tag("all")
                        Text("手环").tag(DeviceProfile.Family.band.rawValue)
                        Text("手表").tag(DeviceProfile.Family.watch.rawValue)
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("固件归档…") { openWindow(id: "archives") }
                    Button("设备配置…") { openWindow(id: "profiles") }
                } label: {
                    Label("筛选", systemImage: "line.3.horizontal.decrease")
                }
            }
        }
    }
}

private struct DeviceRow: View {
    @Environment(AppModel.self) private var model
    let device: VirtualDevice

    var body: some View {
        let profile = model.profile(device.profileID)
        let state = model.state(of: device.id)
        let job = model.deviceJobs[device.id]
        HStack(spacing: 10) {
            DeviceGlyph(profile: profile, size: 32, active: state.isActive)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).font(.body.weight(.semibold)).lineLimit(1)
                Text(job?.title ?? (state.isActive ? state.title : profile?.name ?? device.profileID))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let job {
                ProgressView(value: job.progress).progressViewStyle(.circular).controlSize(.small)
            } else if let fw = model.firmware(device.firmwareID) {
                Text(fw.version).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Device settings

struct DeviceSettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let device: VirtualDevice
    @State private var options = RuntimeOptions()
    @State private var extra = ""
    @State private var traces = ""
    @State private var port = ""

    var body: some View {
        let session = model.session(device.id)
        VStack(alignment: .leading, spacing: 0) {
            Form {
                Section {
                    Toggle(isOn: $options.shell) {
                        Text("在控制台启用 NuttX Shell")
                        Text("启动时通过 gdbstub 启用固件内置的 sh，不修改固件。")
                    }
                    Toggle(isOn: $options.bluetoothBridge) {
                        Text("蓝牙桥接")
                        Text("通过 TCP 将手环蓝牙作为标准 HCI 控制器提供给伴侣应用。")
                    }
                    if options.bluetoothBridge {
                        TextField("端口", text: $port, prompt: Text("自动"))
                            .help("留空可在每次启动时自动分配空闲端口。")
                    }
                } header: { Text("启动") }
                Section {
                    TextField("日志项目（-d）", text: $options.debugLog, prompt: Text("例如 guest_errors,unimp"))
                    TextField("跟踪事件（-trace）", text: $traces, prompt: Text("例如 bes_btss_*，每行一项"), axis: .vertical)
                        .lineLimit(2...4)
                    TextField("额外 QEMU 参数", text: $extra, prompt: Text("每行一个参数"), axis: .vertical)
                        .lineLimit(2...6)
                        .font(.body.monospaced())
                } header: { Text("调试") } footer: {
                    Text("下次启动时生效。日志保存在设备的 Logs 文件夹中。").font(.caption).foregroundStyle(.secondary)
                }
                if let cmd = session.commandLine {
                    Section("最近一次命令行") {
                        Text(cmd).font(.caption.monospaced()).textSelection(.enabled).lineLimit(8)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    var d = device
                    var o = options
                    o.extraArguments = extra.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    o.traceEvents = traces.split(whereSeparator: { $0 == "\n" || $0 == "," }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                    o.bluetoothPort = Int(port) ?? 0
                    d.options = o
                    model.update(d)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(width: 520, height: 560)
        .onAppear {
            options = device.options
            extra = device.options.extraArguments.joined(separator: "\n")
            traces = device.options.traceEvents.joined(separator: "\n")
            port = device.options.bluetoothPort > 0 ? String(device.options.bluetoothPort) : ""
        }
    }
}

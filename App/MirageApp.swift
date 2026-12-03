import AppKit
import MirageKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct MirageApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel()

    var body: some Scene {
        Window("Mirage", id: "hub") {
            HubView()
                .environment(model)
                .frame(minWidth: 900, minHeight: 560)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1240, height: 820)
        .commands { MirageCommands(model: model) }

        Window("固件归档", id: "archives") {
            ArchiveWindow().environment(model)
        }
        .defaultSize(width: 980, height: 640)
        .keyboardShortcut("a", modifiers: [.command, .shift])

        Window("设备配置", id: "profiles") {
            ProfilesWindow().environment(model)
        }
        .defaultSize(width: 980, height: 700)

        WindowGroup("控制台", id: "console", for: UUID.self) { $id in
            if let id, let d = model.device(id) {
                ConsolePane(device: d, poppedOut: true)
                    .environment(model)
                    .navigationTitle("\(d.name) — Console")
                    .frame(minWidth: 560, minHeight: 300)
            }
        }
        .defaultSize(width: 900, height: 520)

        WindowGroup("文件", id: "files", for: UUID.self) { $id in
            if let id, let d = model.device(id) {
                FilesWindow(device: d)
                    .environment(model)
                    .frame(minWidth: 720, minHeight: 420)
            }
        }
        .defaultSize(width: 1040, height: 640)

        Settings {
            SettingsView().environment(model)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var model: AppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, UserDefaults.standard.object(forKey: "shutdownOnQuit") as? Bool ?? true else { return .terminateNow }
        let running = MainActor.assumeIsolated { model.runningCount }
        guard running > 0 else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = running == 1 ? "有设备正在运行" : "\(running) devices are running"
        alert.informativeText = "是否在退出前关闭设备？保留的设备会在后台运行，Mirage 下次启动时会重新连接。"
        alert.addButton(withTitle: "关机并退出")
        alert.addButton(withTitle: "保持运行")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            Task { @MainActor in
                await model.shutdownAll()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        case .alertSecondButtonReturn:
            return .terminateNow
        default:
            return .terminateCancel
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls { model?.importFirmware(at: url) }
        }
    }
}

struct MirageCommands: Commands {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.hubActions) private var hub

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("新建设备…") { model.newDevice() }.keyboardShortcut("n")
            Button("导入固件包…") { importPackage() }.keyboardShortcut("i", modifiers: [.command, .shift])
        }
        CommandMenu("设备") {
            let id = model.selection
            let session = id.map { model.session($0) }
            let active = session?.state.isActive ?? false
            Button(active ? "关机" : "启动") {
                guard let id else { return }
                active ? model.shutdown(id) : model.boot(id)
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(id == nil)
            Button("重新启动") { if let id { model.restart(id) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!active)
            Button(session?.state == .paused ? "继续运行" : "暂停") {
                guard let session else { return }
                Task { session.state == .paused ? await session.resume() : await session.pause() }
            }
            .keyboardShortcut("p", modifiers: [.command, .option])
            .disabled(!active)
            Divider()
            if let id, let profile = model.device(id).flatMap({ model.profile($0.profileID) }) {
                ForEach(profile.buttons) { b in
                    Button("按下 \(b.title)") { Task { await session?.press(b.qcode) } }
                        .disabled(session?.state != .running)
                }
                if !profile.buttons.isEmpty { Divider() }
            }
            Button("显示控制台") { hub?.showConsole.wrappedValue.toggle() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            Button("显示文件") { if let id { openWindow(id: "files", value: id) } }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(id == nil)
            Button("缩放以适应窗口") {
                if hub?.workspace.wrappedValue == true { model.workspace.fitAll() } else { hub?.zoom.wrappedValue = .fit }
            }
                .keyboardShortcut("0")
            Button("像素精确显示") { hub?.zoom.wrappedValue = .scale(1 / (NSScreen.main?.backingScaleFactor ?? 2)) }
                .keyboardShortcut("1")
            Divider()
            Button("抹掉所有内容和设置…") { if let id { model.eraseDevice(id) } }
                .disabled(id == nil || active)
        }
        CommandMenu("工作区") {
            Button(hub?.workspace.wrappedValue == true ? "显示选中设备" : "显示工作区") {
                hub?.workspace.wrappedValue.toggle()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(hub == nil)
            Divider()
            ForEach(Array(WorkspaceLayout.allCases.enumerated()), id: \.element) { i, l in
                Toggle(l.title, isOn: Binding(get: { model.workspace.layout == l },
                                              set: { if $0 { model.workspace.layout = l } }))
                    .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: [.control, .command])
            }
            Divider()
            WorkspaceArrangeItems(model: model, shortcuts: true)
        }
        CommandGroup(after: .windowArrangement) {
            Button("固件归档") { openWindow(id: "archives") }
            Button("设备配置") { openWindow(id: "profiles") }
        }
    }

    private func importPackage() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.message = "选择完整 OTA 固件包（.zip / .bin）或已解包文件夹"
        if panel.runModal() == .OK {
            for url in panel.urls { model.importFirmware(at: url) }
        }
    }
}

import MirageKit
import SwiftUI

/// Device / Workspace switch at the left of the toolbar.
struct ViewModePicker: View {
    @Binding var workspace: Bool

    var body: some View {
        Picker("视图", selection: $workspace) {
            Label("设备", systemImage: "applewatch").tag(false)
            Label("工作区", systemImage: "rectangle.3.group").tag(true)
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .help("显示单个设备或工作区中的全部设备（⇧⌘E）")
    }
}

/// The workspace's layout and arranging controls.
struct WorkspaceToolbar: ToolbarContent {
    let model: AppModel

    var body: some ToolbarContent {
        let ws = model.workspace
        ToolbarItemGroup {
            Toggle(isOn: Binding(get: { ws.positionsLocked }, set: { ws.positionsLocked = $0 })) {
                Label("锁定设备位置", systemImage: ws.positionsLocked ? "lock.fill" : "lock.open")
            }
            .toggleStyle(.button)
            .help(ws.positionsLocked ? "解锁后可拖动标题栏及调整大小" : "锁定设备位置和大小，避免误拖动")
            Picker("布局", selection: Binding(get: { ws.layout }, set: { ws.layout = $0 })) {
                ForEach(WorkspaceLayout.allCases) { l in
                    Label(l.title, systemImage: l.symbol).tag(l)
                }
            }
            .pickerStyle(.segmented)
            .labelStyle(.iconOnly)
            .help("布局：自由摆放或固定分屏")
            Menu {
                WorkspaceArrangeItems(model: model)
            } label: {
                Label("排列", systemImage: "align.horizontal.center")
            }
            .help("对齐、分布和调整所选设备大小；未选择时作用于全部设备")
            Button {
                ws.fitAll()
            } label: {
                Label("显示全部", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .help("缩放画布以显示全部设备（⌘0）")
            .disabled(ws.layout != .free || ws.tiles.isEmpty)
        }
    }
}

/// Arrange commands, shared by the toolbar menu and the Workspace menu.
struct WorkspaceArrangeItems: View {
    let model: AppModel
    var shortcuts = false

    var body: some View {
        let ws = model.workspace
        let none = ws.tiles.count < 2
        Section("对齐") {
            item("左对齐", "align.horizontal.left", .leftArrow) { ws.align(.left) }
            item("水平居中", "align.horizontal.center", nil) { ws.align(.centerX) }
            item("右对齐", "align.horizontal.right", .rightArrow) { ws.align(.right) }
            item("顶端对齐", "align.vertical.top", .upArrow) { ws.align(.top) }
            item("垂直居中", "align.vertical.center", nil) { ws.align(.centerY) }
            item("底端对齐", "align.vertical.bottom", .downArrow) { ws.align(.bottom) }
        }
        .disabled(none)
        Section("排列") {
            item("水平分布", "distribute.horizontal.center", "h") { ws.distribute(horizontally: true) }
            item("垂直分布", "distribute.vertical.center", "j") { ws.distribute(horizontally: false) }
            item("统一高度", "arrow.up.and.down.square", "=") { ws.matchSize() }
            item("横向排列", "rectangle.split.3x1", "r") { ws.arrange(horizontally: true) }
            item("纵向排列", "rectangle.split.1x2", "c") { ws.arrange(horizontally: false) }
            item("自动整理", "square.grid.3x2", "t") { ws.tidy() }
        }
        .disabled(none)
        Section {
            Toggle("锁定设备位置", isOn: Binding(get: { ws.positionsLocked }, set: { ws.positionsLocked = $0 }))
            Toggle("拖动时吸附", isOn: Binding(get: { ws.snapping }, set: { ws.snapping = $0 }))
            Toggle("显示网格", isOn: Binding(get: { ws.showGrid }, set: { ws.showGrid = $0 }))
            Toggle("启动时自动添加设备", isOn: Binding(get: { ws.autoAdd }, set: { ws.autoAdd = $0 }))
        }
        Section {
            Button("添加所有运行中的设备") {
                for (id, s) in model.sessions where s.state.isActive { ws.add(id) }
            }
            Button("实际大小") { ws.resetZoom() }
                .disabled(ws.layout != .free)
            Button("从工作区移除所选设备") { ws.remove(ws.selection) }
                .disabled(ws.selection.isEmpty)
        }
    }

    @ViewBuilder
    private func item(_ title: String, _ symbol: String, _ key: KeyEquivalent?, action: @escaping () -> Void) -> some View {
        if shortcuts, let key {
            Button(action: action) { Label(title, systemImage: symbol) }
                .keyboardShortcut(key, modifiers: [.control, .command])
        } else {
            Button(action: action) { Label(title, systemImage: symbol) }
        }
    }
}

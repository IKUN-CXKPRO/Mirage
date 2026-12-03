import MirageKit
import SwiftUI
import UniformTypeIdentifiers

/// Firmware library and the MiWear Firmware Archives on GitHub.
struct ArchiveWindow: View {
    @Environment(AppModel.self) private var model
    @State private var selection: Item? = .library
    @State private var search = ""
    @AppStorage("archiveEmulatableOnly") private var emulatableOnly = true

    enum Item: Hashable {
        case library
        case product(String)
    }

    var body: some View {
        let archive = model.archive
        NavigationSplitView {
            List(selection: $selection) {
                Section("资料库") {
                    Label {
                        HStack {
                            Text("已安装固件")
                            Spacer()
                            Text("\(model.firmwares.count)").foregroundStyle(.secondary).monospacedDigit()
                        }
                    } icon: { Image(systemName: "shippingbox.fill").foregroundStyle(.tint) }
                    .tag(Item.library)
                }
                Section {
                    ForEach(products(archive), id: \.self) { p in
                        ProductRow(product: p, emulatable: archive.isEmulatable(p), count: archive.releases(of: p).count)
                            .tag(Item.product(p))
                    }
                } header: {
                    HStack {
                        Text("MiWear 固件归档")
                        Spacer()
                        if archive.loading { ProgressView().controlSize(.mini) }
                    }
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Products")
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("仅显示可模拟的设备", isOn: $emulatableOnly).toggleStyle(.checkbox)
                    if let e = archive.error {
                        Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(3)
                    } else if let t = archive.fetchedAt {
                        Text("更新于 \(Format.relative(t))").foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
        } detail: {
            switch selection {
            case .product(let p):
                ProductDetail(product: p)
            default:
                LibraryDetail()
            }
        }
        .toolbar {
            ToolbarItem {
                Button { archive.refresh() } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    .disabled(archive.loading)
                    .help("从 GitHub 获取发行版本")
            }
        }
        .onAppear { archive.refreshIfStale() }
        .frame(minWidth: 820, minHeight: 520)
    }

    private func products(_ archive: ArchiveModel) -> [String] {
        archive.products
            .filter { !emulatableOnly || archive.isEmulatable($0) }
            .filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) || ProductCatalog.name(of: $0).localizedCaseInsensitiveContains(search) }
            .sorted { (ProductCatalog.name(of: $0), $0) < (ProductCatalog.name(of: $1), $1) }
    }
}

private struct ProductRow: View {
    @Environment(AppModel.self) private var model
    let product: String
    let emulatable: Bool
    let count: Int

    var body: some View {
        let profile = model.profiles.first { $0.runs(product: product) }
        HStack(spacing: 10) {
            DeviceGlyph(profile: profile, size: 26, active: emulatable)
            VStack(alignment: .leading, spacing: 1) {
                Text(ProductCatalog.name(of: product)).lineLimit(1)
                Text(product).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if emulatable {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green).help("Mirage 支持模拟此设备")
            }
        }
    }
}

private struct ProductDetail: View {
    @Environment(AppModel.self) private var model
    let product: String

    var body: some View {
        let archive = model.archive
        let releases = archive.releases(of: product)
        let emulatable = archive.isEmulatable(product)
        let profile = model.profiles.first { $0.runs(product: product) }
        List {
            Section {
                HStack(spacing: 16) {
                    DeviceGlyph(profile: profile, size: 56, active: emulatable)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ProductCatalog.name(of: product)).font(.title2.weight(.semibold))
                        Text(product).font(.callout.monospaced()).foregroundStyle(.secondary)
                        if emulatable, let profile {
                            Label("Runs on the \(profile.name) profile (\(profile.chip))", systemImage: "checkmark.seal.fill")
                                .font(.callout).foregroundStyle(.green)
                        } else {
                            Label("尚无支持此机型的设备配置", systemImage: "info.circle")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            Section("发行版本") {
                ForEach(releases) { r in
                    ReleaseRow(release: r, emulatable: emulatable)
                }
            }
        }
        .navigationTitle(ProductCatalog.name(of: product))
    }
}

private struct ReleaseRow: View {
    @Environment(AppModel.self) private var model
    let release: ArchiveRelease
    let emulatable: Bool
    @State private var showNotes = false

    var body: some View {
        let archive = model.archive
        let asset = release.fullPackage
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("HyperOS \(release.version)").font(.headline)
                    Text("\(Format.date(release.publishedAt)) · \(asset.map { Format.bytes($0.size) } ?? "无完整固件包") · \(release.assets.count) package\(release.assets.count == 1 ? "" : "s")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let asset {
                    if let fw = archive.installed(asset) {
                        Label("已在资料库中", systemImage: "checkmark.circle.fill").foregroundStyle(.green).font(.callout)
                        if emulatable {
                            Button("创建设备") { model.newDevice(with: fw) }
                        }
                    } else if let t = archive.transfer(for: asset) {
                        VStack(alignment: .trailing, spacing: 3) {
                            ProgressView(value: t.progress).frame(width: 160)
                            Text(t.phase == .downloading ? t.detail : "正在导入 · \(t.detail)")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if t.phase == .downloading {
                            Button { archive.cancel(asset) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless)
                                .help("取消")
                        }
                    } else {
                        Button("下载") { archive.download(release) }
                        if emulatable {
                            Button("下载并创建设备") { archive.download(release, then: true) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            if !release.notes.isEmpty {
                DisclosureGroup("发行说明", isExpanded: $showNotes) {
                    Text(release.notes).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
            }
            HStack {
                Link("在 GitHub 中查看", destination: release.url).font(.caption)
                if let asset, let sha = asset.sha256 {
                    Text("SHA-256 \(sha.prefix(16))…").font(.caption2.monospaced()).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 6)
    }
}

private struct LibraryDetail: View {
    @Environment(AppModel.self) private var model
    @State private var importing = false
    @State private var targeted = false
    @State private var toDelete: Firmware?

    var body: some View {
        let imports = model.archive.importsInProgress
        Table(model.firmwares) {
            TableColumn("设备") { fw in
                HStack {
                    DeviceGlyph(profile: model.profiles.first { $0.runs(fw) }, size: 22)
                    Text(fw.marketingName)
                }
            }
            .width(min: 180, ideal: 220)
            TableColumn("版本") { fw in Text(fw.version).monospacedDigit() }.width(80)
            TableColumn("芯片") { fw in Text(fw.chip ?? "?") }.width(70)
            TableColumn("大小") { fw in Text(Format.bytes(fw.totalSize)).monospacedDigit() }.width(70)
            TableColumn("Devices") { fw in
                Text("\(model.devices.filter { $0.firmwareID == fw.id }.count)").monospacedDigit()
            }
            .width(55)
            TableColumn("来源") { fw in Text(fw.sourceTitle).foregroundStyle(.secondary).lineLimit(1) }
            TableColumn("") { fw in
                HStack {
                    if model.profiles.contains(where: { $0.runs(fw) }) {
                        Button("创建设备") { model.newDevice(with: fw) }.controlSize(.small)
                    }
                    Menu {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([model.library.firmwareDirectory(fw.id)]) }
                        Button("从资料库移除", role: .destructive) { toDelete = fw }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
            .width(150)
        }
        .overlay {
            if model.firmwares.isEmpty && imports.isEmpty {
                ContentUnavailableView {
                    Label("暂无固件", systemImage: "shippingbox")
                } description: {
                    Text("将完整 OTA 固件包（.zip、.bin 或解包文件夹）拖到此处，或从左侧归档下载。")
                } actions: {
                    Button("导入固件包…") { importing = true }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !imports.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(imports, id: \.0) { path, t in
                        HStack {
                            Text("正在导入 \(URL(fileURLWithPath: path).lastPathComponent)").lineLimit(1)
                            ProgressView(value: t.progress)
                            Text(t.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 200, alignment: .leading)
                        }
                    }
                }
                .padding(10)
                .background(.bar)
            }
        }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8])).padding(6)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            for p in providers {
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.importFirmware(at: url) } }
                }
            }
            return true
        }
        .navigationTitle("已安装固件")
        .toolbar {
            ToolbarItem {
                Button { importing = true } label: { Label("导入固件包", systemImage: "square.and.arrow.down") }
                    .help("导入官方固件包")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.zip, .data, .folder], allowsMultipleSelection: true) { r in
            if case .success(let urls) = r { urls.forEach(model.importFirmware) }
        }
        .confirmationDialog("Remove \(toDelete?.marketingName ?? "") \(toDelete?.version ?? "")?",
                            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            presenting: toDelete) { fw in
            Button("移除", role: .destructive) { model.deleteFirmware(fw.id) }
        } message: { _ in
            Text("将从资料库中删除已解包的镜像。")
        }
    }
}

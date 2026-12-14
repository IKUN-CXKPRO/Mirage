import Foundation
import Testing
@testable import MirageKit

@Test func o62lteImportSelectsBEST1600Profile() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let source = tmp.appendingPathComponent("firmware")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try Data("CHIP=best1600\nro.build.version=3.202.79\nmijia.watch.o62lte\0".utf8)
        .write(to: source.appendingPathComponent("vela_ap.bin"))
    let library = try MirageLibrary(root: tmp.appendingPathComponent("Library"))
    let firmware = try await FirmwareImporter(library: library).importPackage(at: source)
    #expect(library.profiles(for: firmware).map(\.id) == ["o62lte"])
    #expect(try library.makeDevice(firmware: firmware).profileID == "o62lte")
    #expect(!DeviceProfile.o62lte.runs(product: "mijia.watch.o62"))
    #expect(!DeviceProfile.o62lte.runs(product: "miwear.watch.p62lte"))
}

@Test func o62lteStorageIncludesItsCPAndAudioImages() throws {
    let profile = DeviceProfile.o62lte
    #expect(profile.chip == "best1600" && profile.qemuBoard == "o62lte")
    #expect(profile.screen.width == 466 && profile.screen.height == 466)
    let spec = try #require(profile.storage.emmc)
    #expect(Set(spec.romfs) == ["vendor", "system", "app", "misc", "i18n", "font",
                               "watchface", "quickapp", "cp", "audio"])
    #expect(spec.blank.filter { $0.format == .exfat }.map(\.name) == ["nv", "data"])
    let part = profile.storage.factory
    #expect(part.offset == 0x3BF000 && part.size == 0x40000)
    #expect(part.offset + part.size < (try #require(profile.storage.sensorNORSize)))
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    try ImageBuilder.createErasedNOR(at: url, size: try #require(profile.storage.sensorNORSize))
    let properties = ImageBuilder.factoryProperties(identity: .generate(for: profile), binding: .generate())
    try ImageBuilder.writeFactory(into: url, part: part, properties: properties)
    #expect(try ImageBuilder.readFactory(from: url, part: part) == properties)
}

@Test func provisionedExFATMountsAndPreservesPartitionBounds() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let offset = 1 << 20, size = 32 << 20
    try Data(repeating: 0xA5, count: offset).write(to: url)
    let handle = try FileHandle(forUpdating: url)
    defer { try? handle.close() }
    try handle.truncate(atOffset: UInt64(offset + size + 512))
    try handle.seek(toOffset: UInt64(offset + size))
    try handle.write(contentsOf: Data(repeating: 0x5A, count: 512))
    try ExFATFormatter.format(handle, offset: UInt64(offset), size: UInt64(size))
    try handle.seek(toOffset: 0)
    #expect(try handle.read(upToCount: offset) == Data(repeating: 0xA5, count: offset))
    try handle.seek(toOffset: UInt64(offset + size))
    #expect(try handle.read(upToCount: 512) == Data(repeating: 0x5A, count: 512))
    try handle.seek(toOffset: UInt64(offset))
    let boot = try #require(try handle.read(upToCount: 12 * 512))
    try handle.seek(toOffset: UInt64(offset + 12 * 512))
    #expect(try handle.read(upToCount: boot.count) == boot)
    #expect(boot.u32(11 * 512) == ExFATFormatter.checksum(Data(boot.prefix(11 * 512)), boot: true))
    let volume = try ExFATVolume(url: url, offset: UInt64(offset), size: UInt64(size), writable: true)
    #expect(try await volume.list("/").isEmpty)
    try await volume.write("/Probe.txt", data: Data("o62lte".utf8))
    #expect(try await volume.read("/probe.TXT") == Data("o62lte".utf8))
}

@Test func best1600LegacyLayoutUsesBootInfoPointer() throws {
    var data = Data(repeating: 0, count: 0x2000)
    func word(_ n: UInt32, _ o: Int) {
        var v = n.littleEndian
        withUnsafeBytes(of: &v) { data.replaceSubrange(o..<o + 4, with: $0) }
    }
    word(0xffffffff, 0)
    word(0x00040000, 4)
    word(0x2c1c1000, 12)
    let cfg = Data("CHIP=best1600\nFLASH_BASE=0x28000000\nOTA_CODE_OFFSET=0x1C0000\n\0".utf8)
    data.replaceSubrange(0x1000..<0x1000 + cfg.count, with: cfg)
    let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: path) }
    try data.write(to: path)
    let layout = try FirmwareLayout(url: path)
    #expect(layout.xip == 0x2c1c0000)
    #expect(layout.offset(of: 0x281c1010) == 0x1010)
    #expect(layout.offset(of: 0x2c1c1010) == 0x1010)
}

@Test func o62lteLegacyLaunchAddsOnlyMissingBootNOR() async throws {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let source = tmp.appendingPathComponent("firmware")
    try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
    try Data("CHIP=best1600\nro.build.version=3.202.79\nmijia.watch.o62lte\0".utf8)
        .write(to: source.appendingPathComponent("vela_ap.bin"))
    let library = try MirageLibrary(root: tmp.appendingPathComponent("Library"))
    let firmware = try await FirmwareImporter(library: library).importPackage(at: source)
    let device = try library.makeDevice(firmware: firmware)
    let paths = library.paths(for: device)
    try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
    func launch() throws -> LaunchPlan {
        try LaunchPlan.make(device: device, profile: .o62lte, firmware: firmware,
                            library: library, qemu: tmp.appendingPathComponent("qemu"))
    }
    let marker = Data([0x12, 0x34])
    try marker.write(to: paths.sensorNOR)
    #expect(throws: MirageError.self) { try launch() }
    #expect(!FileManager.default.fileExists(atPath: paths.nor.path))
    try marker.write(to: paths.emmc)
    let plan = try launch()
    #expect(plan.arguments.contains { $0.contains("flash-image=\(paths.nor.path)") })
    #expect(try Data(contentsOf: paths.nor) == Data(repeating: 0xff, count: 16 << 20))
    try marker.write(to: paths.nor)
    _ = try launch()
    for url in [paths.nor, paths.sensorNOR, paths.emmc] {
        #expect(try Data(contentsOf: url) == marker)
    }
}

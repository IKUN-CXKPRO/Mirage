import Foundation
import Testing
@testable import MirageKit

@Test(arguments: ["miwear.watch.p62", "miwear.watch.p62lte", "miwear.watch.p62g"])
func p62FirmwareSelectsItsOwnProfile(product: String) async throws {
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("mirage-p62-\(UUID())")
    defer { try? fm.removeItem(at: tmp) }
    let source = tmp.appendingPathComponent("firmware")
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try Data("CHIP=best1700\nro.build.version=4.103.055\n\(product)\0".utf8)
        .write(to: source.appendingPathComponent("vela_ap.bin"))
    let library = try MirageLibrary(root: tmp.appendingPathComponent("Library"))
    let firmware = try await FirmwareImporter(library: library).importPackage(at: source)
    #expect(library.profiles(for: firmware).map(\.id) == ["p62"])
    let device = try library.makeDevice(firmware: firmware)
    #expect(device.profileID == "p62")
    #expect(!firmware.marketingName.contains("miwear.watch."))
    #expect(!DeviceProfile.q63.runs(firmware))
    #expect(!DeviceProfile.r62.runs(firmware))
}

@Test func p62StorageIncludesEveryOTADataPartition() throws {
    let p = DeviceProfile.p62
    #expect(p.screen.width == 480 && p.screen.height == 480 && p.screen.shape == .circle)
    #expect(p.consoleUART == 0 && p.uartCount == 3)
    #expect(p.qemuBoard == "p62")
    #expect(p.buttons.map(\.qcode) == ["home", "pgdn"])
    #expect(!p.storage.mainNOR && p.storage.nand == nil)
    let spec = try #require(p.storage.emmc)
    #expect(spec.romfs.contains("factory"))
    #expect(spec.romfs.contains("sensor"))
    let fm = FileManager.default
    let tmp = fm.temporaryDirectory.appendingPathComponent("mirage-p62-emmc-\(UUID())")
    try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: tmp) }
    // Model the actual package's data partitions; AP and TEE are boot images.
    let ota = ["quickapp", "system", "audio_image", "sensor", "misc", "i18n", "watchface",
               "vendor", "factory", "health", "font", "app", "cp_image", "store"]
    for name in ota {
        try Data(repeating: 0, count: 1024).write(to: tmp.appendingPathComponent("vela_\(name).bin"))
    }
    let plan = try ImageBuilder.emmcLayout(spec: spec, firmwareDirectory: tmp)
    #expect(Set(plan.filter { $0.source != nil }.map(\.name)) == Set(ota))
    #expect(Set(plan.filter { $0.source == nil }.map(\.name)) == ["nv", "data", "userlog"])
    #expect(plan.allSatisfy { $0.offset % (1 << 20) == 0 })
}

@Test func p62FactoryDataFitsSensorNORAndRoundTrips() throws {
    let p = DeviceProfile.p62
    let part = p.storage.factory
    #expect(part.flash == .sensorNOR)
    #expect(part.offset == 0x3BF000)
    #expect(part.size == 0x40000)
    #expect(part.offset + part.size == 0x3FF000)
    #expect(p.storage.sensorNORSize == 0x400000)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mirage-p62-nor-\(UUID()).img")
    defer { try? FileManager.default.removeItem(at: url) }
    try ImageBuilder.createErasedNOR(at: url, size: try #require(p.storage.sensorNORSize))
    let identity = FactoryIdentity.generate(for: p)
    #expect(identity.extra.contains(.init(key: "ro.factory.sku", value: "M2530W1")))
    let props = ImageBuilder.factoryProperties(identity: identity, binding: .generate())
    try ImageBuilder.writeFactory(into: url, part: part, properties: props)
    #expect(try ImageBuilder.readFactory(from: url, part: part) == props)
}

@Test func p62ShellResolvesNamesCopiedToPSRAM() throws {
    // Reproduce the startup copy table and the function-name location from
    // p62 4.103.055 without distributing any firmware bytes.
    var image = Data(repeating: 0, count: 0x36B100)
    func word(_ value: UInt32, at offset: Int) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { image.replaceSubrange(offset..<offset + 4, with: $0) }
    }
    word(0x101C0015, at: 0x64)
    word(0x1022B518, at: 0x668)
    word(0x1052B0D8, at: 0x66C)
    word(0x18200000, at: 0x670)
    let boot = Data("FLASH_BASE=0x10000000\nFLASH_NC_BASE=0x30000000\nOTA_CODE_OFFSET=0x1C0000\n".utf8)
    image.replaceSubrange(0x36B000..<0x36B000 + boot.count, with: boot)
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mirage-p62-layout-\(UUID()).bin")
    defer { try? FileManager.default.removeItem(at: url) }
    try image.write(to: url)
    let layout = try FirmwareLayout(url: url)
    #expect(layout.offset(of: 0x1820BA69) == 0x76F81)
    #expect(layout.runAddr(of: 0x76F81) == 0x10236F81)
}

@Test(arguments: [16, 24, 28]) func shellBuiltinSupportsNuttXEntrySizes(entrySize: Int) throws {
    var image = Data(repeating: 0, count: 0x2000)
    func word(_ value: UInt32, at offset: Int) {
        var value = value.littleEndian
        withUnsafeBytes(of: &value) { image.replaceSubrange(offset..<offset + 4, with: $0) }
    }
    word(0x101C0015, at: 0x64)
    let boot = Data("FLASH_BASE=0x10000000\nFLASH_NC_BASE=0x30000000\nOTA_CODE_OFFSET=0x1C0000\n".utf8)
    image.replaceSubrange(0x1F00..<0x1F00 + boot.count, with: boot)
    for i in 0..<10 {
        let name = Data((i == 0 ? "sh\0" : "command\(i)\0").utf8)
        let offset = 0x900 + i * 32
        image.replaceSubrange(offset..<offset + name.count, with: name)
        let entry = 0x400 + i * entrySize
        word(0x101C0000 + UInt32(offset), at: entry)
        word(100, at: entry + 4)
        word(4096, at: entry + 8)
        word(0x101C1001 + UInt32(i * 4), at: entry + 12)
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mirage-builtins-\(UUID()).bin")
    defer { try? FileManager.default.removeItem(at: url) }
    try image.write(to: url)
    let (main, name) = try NSHInjector.builtin(FirmwareLayout(url: url), "sh")
    #expect(main == 0x101C1001)
    #expect(name == 0x101C0900)
}

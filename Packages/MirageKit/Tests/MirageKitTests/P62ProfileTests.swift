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
    let props = ImageBuilder.factoryProperties(identity: .generate(for: p), binding: .generate())
    try ImageBuilder.writeFactory(into: url, part: part, properties: props)
    #expect(try ImageBuilder.readFactory(from: url, part: part) == props)
}

import Testing
@testable import MirageKit

@Test(arguments: ["miwear.watch.r63", "miwear.watch.r63gl"])
func s641FirmwareSelectsItsBoard(product: String) {
    let matches = DeviceProfile.builtins.filter { $0.runs(product: product) }
    #expect(matches.map(\.qemuBoard) == ["r63"])
    #expect(ProductCatalog.name(of: product).contains("S6 41mm"))
}

@Test func s641StorageMatchesFirmwareLayout() throws {
    let profile = DeviceProfile.r63
    #expect(profile.screen.width == 466 && profile.screen.height == 466)
    #expect(profile.storage.sensorNORSize == 0x800000)
    #expect(profile.storage.factory.flash == .sensorNOR)
    #expect(profile.storage.factory.offset == 0x400000)
    #expect(profile.storage.factory.size == 0x40000)
    let emmc = try #require(profile.storage.emmc)
    #expect(emmc.romfs.contains("factory"))
    let identity = FactoryIdentity.generate(for: profile)
    try identity.validate()
    #expect(identity.serial.hasPrefix("70284/"))
    #expect(profile.defaults.sku == "M2530W1")
}

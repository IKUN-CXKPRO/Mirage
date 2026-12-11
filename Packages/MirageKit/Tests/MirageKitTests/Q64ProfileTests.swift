import Testing
@testable import MirageKit

@Test func q64CNSelectsTheRectangularBoard() throws {
    let profiles = DeviceProfile.builtins.filter { $0.runs(product: "miwear.watch.q64cn") }
    #expect(profiles.map(\.qemuBoard) == ["q64"])
    let profile = try #require(profiles.first)
    #expect(profile.name == "Xiaomi Watch Fit")
    #expect(profile.name == ProductCatalog.name(of: "miwear.watch.q64cn"))
    #expect(profile.screen.width == 408 && profile.screen.height == 480)
    #expect(profile.screen.shape == .roundedRect)
    #expect(profile.defaults.sku == "M2625W1")
    #expect(!profile.runs(product: "miwear.watch.q64gl"))
    #expect(profile.storage.sensorNORSize == 0x800000)
    #expect(profile.storage.factory.offset == 0x400000)
    #expect(profile.storage.factory.size == 0x40000)
    let emmc = try #require(profile.storage.emmc)
    #expect(Set(emmc.romfs) == ["vendor", "system", "app", "health", "misc", "i18n",
                                "font", "watchface", "quickapp", "cp_image", "audio_image", "sensor"])
}

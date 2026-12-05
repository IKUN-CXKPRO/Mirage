import Foundation
import Testing
@testable import MirageKit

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

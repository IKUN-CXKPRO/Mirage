import Foundation

/// Empty exFAT volumes for firmware which mounts nv/data without autoformat.
/// Layout and checksums: Microsoft exFAT specification, sections 3, 4, 7.1–7.2.
/// https://learn.microsoft.com/windows/win32/fileio/exfat-specification
enum ExFATFormatter {
    static func checksum(_ data: Data, boot: Bool = false) -> UInt32 {
        var sum: UInt32 = 0
        for (i, byte) in data.enumerated() {
            if boot && (i == 106 || i == 107 || i == 112) { continue }
            sum = ((sum >> 1) | (sum << 31)) &+ UInt32(byte)
        }
        return sum
    }

    static func format(_ file: FileHandle, offset: UInt64, size: UInt64) throws {
        let sector = 512, sectorsPerCluster = 8, clusterSize = 4096
        guard offset % 512 == 0, size % 512 == 0,
              size >= 4 << 20, size <= 4 << 30 else {
            throw MirageError.invalid("exFAT provisioning supports aligned volumes from 4 MiB to 4 GiB")
        }
        let sectors = Int(size / 512)
        let fatStart = 128
        // Upper bound avoids a circular dependency between FAT and heap sizes.
        let fatLength = ((sectors / sectorsPerCluster + 2) * 4 + sector - 1) / sector
        let heap = (fatStart + fatLength + sectorsPerCluster - 1) / sectorsPerCluster * sectorsPerCluster
        let clusters = (sectors - heap) / sectorsPerCluster
        let bitmapLength = (clusters + 7) / 8
        let bitmapClusters = (bitmapLength + clusterSize - 1) / clusterSize

        // Complete BMP mapping. Compress identity runs after the mandatory
        // first 128 entries; the guest's fsckexfat expects the compact form.
        // Surrogates and multi-character expansions preserve the code unit.
        var mappings = [UInt16](repeating: 0, count: 65536)
        for c in 0...65535 {
            let upper = UnicodeScalar(c).map { Array(String($0).uppercased().utf16) } ?? []
            mappings[c] = upper.count == 1 ? upper[0] : UInt16(c)
        }
        var upcase = Data()
        func append(_ value: UInt16) { upcase.append(UInt8(value & 255)); upcase.append(UInt8(value >> 8)) }
        var c = 0
        while c < mappings.count {
            var end = c
            if c >= 128 {
                while end < mappings.count && mappings[end] == UInt16(end) && end - c < 65535 { end += 1 }
            }
            if end - c >= 2 {
                append(0xFFFF); append(UInt16(end - c)); c = end
            } else {
                append(mappings[c]); c += 1
            }
        }
        let upcaseClusters = (upcase.count + clusterSize - 1) / clusterSize
        let upcaseFirst = 2 + bitmapClusters
        let root = upcaseFirst + upcaseClusters
        let used = bitmapClusters + upcaseClusters + 1
        guard used < clusters else { throw MirageError.invalid("exFAT metadata exceeds the partition") }

        func write(_ data: Data, at relative: Int) throws {
            guard UInt64(relative) + UInt64(data.count) <= size else {
                throw MirageError.io("exFAT metadata exceeds the partition")
            }
            try file.seek(toOffset: offset + UInt64(relative))
            try file.write(contentsOf: data)
        }
        func clusterOffset(_ cluster: Int) -> Int { heap * sector + (cluster - 2) * clusterSize }

        var boot = Data(count: sector * 12)
        boot.replaceSubrange(0..<3, with: [0xEB, 0x76, 0x90])
        boot.replaceSubrange(3..<11, with: Data("EXFAT   ".utf8))
        boot.putLE64(offset / 512, at: 64)
        boot.putLE64(UInt64(sectors), at: 72)
        boot.putLE32(UInt32(fatStart), at: 80)
        boot.putLE32(UInt32(fatLength), at: 84)
        boot.putLE32(UInt32(heap), at: 88)
        boot.putLE32(UInt32(clusters), at: 92)
        boot.putLE32(UInt32(root), at: 96)
        boot.putLE32(0x4D495241, at: 100)
        boot.putLE16(0x0100, at: 104)
        boot[108] = 9
        boot[109] = 3
        boot[110] = 1
        boot[111] = 0x80
        boot[112] = UInt8(used * 100 / clusters)
        boot[510] = 0x55
        boot[511] = 0xAA
        for n in 1...8 { boot.putLE32(0xAA550000, at: n * sector + 508) }
        let sum = checksum(Data(boot.prefix(sector * 11)), boot: true)
        for i in stride(from: sector * 11, to: sector * 12, by: 4) { boot.putLE32(sum, at: i) }
        try write(boot, at: 0)
        try write(boot, at: sector * 12)

        var fat = Data(count: fatLength * sector)
        fat.putLE32(0xFFFFFFF8, at: 0)
        fat.putLE32(0xFFFFFFFF, at: 4)
        for (first, count) in [(2, bitmapClusters), (upcaseFirst, upcaseClusters), (root, 1)] {
            for c in first..<first + count {
                fat.putLE32(c + 1 == first + count ? 0xFFFFFFFF : UInt32(c + 1), at: c * 4)
            }
        }
        try write(fat, at: fatStart * sector)
        var bitmap = Data(count: bitmapClusters * clusterSize)
        for bit in 0..<used { bitmap[bit / 8] |= 1 << (bit % 8) }
        try write(bitmap, at: clusterOffset(2))
        try write(upcase, at: clusterOffset(upcaseFirst))
        var directory = Data(count: clusterSize)
        directory[0] = 0x81
        directory.putLE32(2, at: 20)
        directory.putLE64(UInt64(bitmapLength), at: 24)
        directory[32] = 0x82
        directory.putLE32(checksum(upcase), at: 36)
        directory.putLE32(UInt32(upcaseFirst), at: 52)
        directory.putLE64(UInt64(upcase.count), at: 56)
        try write(directory, at: clusterOffset(root))
    }
}

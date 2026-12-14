import Foundation
import Testing
@testable import MirageKit

private let missingObject = "ERR [58] ca_comsst:comsst_data_read:97: TEEC_InvokeCommand failed with code 0xffff0008 origin 0x00000000\r\n"

@MainActor @Test func s4BootSummaryHandlesFragmentedReadsAndRestarts() {
    var result = Data()
    let display = S4BootConsole { result.append($0) }
    let now = Date()
    for byte in (missingObject + "\r\n" + missingObject + "\r\nap> ").utf8 {
        display.receive(Data([byte]), startedAt: now)
    }
    let text = String(decoding: result, as: UTF8.self)
    #expect(text.components(separatedBy: "0xffff0008").count == 2)
    #expect(text.contains("Logs/console.log"))
    #expect(text.hasSuffix("\r\nap> "))
    result.removeAll()
    display.receive(Data(missingObject.utf8), startedAt: now.addingTimeInterval(1))
    #expect(String(decoding: result, as: UTF8.self).contains("[Mirage]"))
}

@MainActor @Test func s4BootSummaryPreservesOtherErrorsAndRawBytes() {
    var result = Data()
    let display = S4BootConsole { result.append($0) }
    let now = Date()
    display.receive(Data(missingObject.utf8), startedAt: now)
    result.removeAll()
    var other = Data(missingObject.replacingOccurrences(of: "0xffff0008", with: "0xffff0001").utf8)
    other.append(Data(missingObject.replacingOccurrences(of: "ca_comsst", with: "ca_other").utf8))
    other.append(Data("ERR [58] ca_triad:triad_load_did:162: TEEopen failed: Error 1\r\n\r\nap> ".utf8))
    other.append(contentsOf: [0xFF, 0x00, 0x1B, 0x5B, 0x4B, 10])
    other.append(Data("ERR [58] ca_wxcodepay:wxcodepay_tee_data_read:78: TEEC_".utf8))
    display.receive(other, startedAt: now)
    display.flush()
    #expect(result == other)
}

@MainActor @Test func s4SummaryOnlyAppliesToBoot() {
    var result = Data()
    let display = S4BootConsole { result.append($0) }
    let old = Date().addingTimeInterval(-120)
    let line = Data(missingObject.utf8)
    display.receive(line, startedAt: old, replay: true)
    #expect(result != line)
    result.removeAll()
    display.receive(line, startedAt: old)
    #expect(result == line)
    result.removeAll()
    let replay = Data(repeating: 10, count: 8192) + line
    display.receive(replay, startedAt: Date(), replay: true)
    #expect(result == replay)
}

@MainActor @Test func s4InterleavedBootReadsKeepIndependentOpenFailure() {
    var result = Data()
    let display = S4BootConsole { result.append($0) }
    let now = Date()
    let read = missingObject.replacingOccurrences(of: "ca_comsst:comsst_data_read", with: "ca_triad:triad_load_did")
    let nested = String(read.dropLast(9)) + read
    let failure = "open failed: Error 1\r\n"
    let interrupted = read.replacingOccurrences(of: "TEEC_", with: "TEE" + failure + "C_")
    for byte in (nested + interrupted).utf8 {
        display.receive(Data([byte]), startedAt: now)
    }
    display.flush()
    let text = String(decoding: result, as: UTF8.self)
    #expect(text.components(separatedBy: "0xffff0008").count == 2)
    #expect(text.hasSuffix(failure))
    result.removeAll()
    let unknown = interrupted.replacingOccurrences(of: "0xffff0008", with: "0xffff0001")
    display.receive(Data(unknown.utf8), startedAt: now)
    display.flush()
    #expect(result == Data(unknown.utf8))
}

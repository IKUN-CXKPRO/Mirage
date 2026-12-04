import Foundation
import Testing
@testable import MirageKit

@MainActor @Test func filePromptAcceptsCoreNamesAndInterleavedLogs() throws {
    let marker = Data("\r\nmirageprobe\r\n".utf8)
    for core in ["ap", "nsh", "sensor"] {
        let raw = Data("old> echo mirageprobe\r\nmirageprobe\r\n[boot] ready\r\n\(core)> \u{1b}[K".utf8)
        #expect(try ShellFileSystem.prompt(after: marker, in: raw) == Data("\(core)> \u{1b}[K".utf8))
    }
}

@MainActor @Test func filePromptRejectsEchoWithoutResponse() {
    #expect(throws: (any Error).self) {
        try ShellFileSystem.prompt(after: Data("\r\nmirageprobe\r\n".utf8),
                                   in: Data("ap> echo mirageprobe\r\n".utf8))
    }
}

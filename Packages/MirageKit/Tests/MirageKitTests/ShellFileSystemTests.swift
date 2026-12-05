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

@MainActor @Test func fileListingWithOwnersSeparatesNamesAndSizes() {
    let listing = """
    /:
     drwxrwxrwx          0          0          0 data/
     dr--r--r--          0          0          0 dev/
     -rw-r--r--       1000       1001       1234 report 2026.txt
     -rw-r--r--          0          0         42 12 34 notes.txt
    """
    #expect(ShellFileSystem.listingHasOwners(listing))
    let entries = ShellFileSystem.parseListing(listing, path: "/", hasOwners: true)
    #expect(entries.map(\.name) == ["data", "dev", "report 2026.txt", "12 34 notes.txt"])
    #expect(entries.map(\.size) == [0, 0, 1234, 42])
    #expect(entries[0].path == "/data")
    #expect(entries[0].isDirectory)
    #expect(entries[2].mode == "-rw-r--r--")
}

@MainActor @Test func legacyFileListingPreservesNumericFilenames() {
    let root = "/:\n drwxrwxrwx          0 dev/\n"
    #expect(!ShellFileSystem.listingHasOwners(root))
    let listing = """
    /data/:
     -rw-r--r--         42 12 34 notes.txt
     drwxrwxrwx          0 文件 2026/
    """
    let entries = ShellFileSystem.parseListing(listing, path: "/data", hasOwners: false)
    #expect(entries.map(\.name) == ["12 34 notes.txt", "文件 2026"])
    #expect(entries[0].path == "/data/12 34 notes.txt")
    #expect(entries[0].size == 42)
    #expect(entries[1].isDirectory)
}

@MainActor @Test(arguments: [1, 2, 4, 6, 16])
func binaryUploadsRespectShellArgumentLimit(limit: Int) {
    let lines = ShellFileSystem.printfLines(Data(repeating: 0, count: 64),
                                           target: "/data/file.elf", maxArguments: limit)
    #expect(!lines.isEmpty)
    for (index, line) in lines.enumerated() {
        let tokens = line.split(separator: " ")
        #expect(tokens.count <= limit + 3)
        #expect(tokens[tokens.count - 2] == (index == 0 ? ">" : ">>"))
        #expect(line.utf8.count < 160)
    }
    #expect(lines.joined().components(separatedBy: "\\x00").count - 1 == 64)
}

@MainActor @Test func binaryDownloadsRemoveSplitPromptSuffix() {
    let payload = Data((0...255).map(UInt8.init))
    for learned in ["ap> ", "ap> \u{1b}[K"] {
        for actual in ["ap> ", "ap> \u{1b}[K"] {
            #expect(ShellFileSystem.removingPrompt(from: payload + Data(actual.utf8),
                                                  prompt: Data(learned.utf8)) == payload)
        }
    }
}

@MainActor @Test(arguments: [1, 2])
func binaryUploadsUseProbedEscapeSyntax(backslashes: Int) {
    let line = ShellFileSystem.printfLines(Data([0, 127, 255]), target: "/data/test",
                                          escapeBackslashes: backslashes).joined()
    for hex in ["00", "7f", "ff"] {
        #expect(line.contains(String(repeating: "\\", count: backslashes) + "x" + hex))
    }
}

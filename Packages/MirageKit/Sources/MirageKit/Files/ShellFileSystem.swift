import Foundation

/// The whole file tree of a running device, through its NSH console.
///
/// Listings come from `ls -l`. Downloads use `cat`: the console only adds a
/// carriage return before every line feed (ONLCR), which is undone. The
/// console's input side echoes and edits lines, so uploads are `printf`
/// command lines: printable runs as quoted strings, every other byte as a
/// `\xNN` argument (one byte per argument is all NSH's printf takes).
@MainActor
public final class ShellFileSystem: GuestFileSystem {
    private let session: DeviceSession
    private let unstatable: Set<String>
    private var prompt: Data?
    private var listingHasOwners: Bool?
    private var queue: Task<Void, Never> = Task {}

    public nonisolated var isReadOnly: Bool { false }

    /// Lines NSH accepts: CONFIG_NSH_LINELEN and argument count limits of
    /// the firmware builds.
    private static let maxLine = 160
    private var printfArgumentLimit: Int?
    private var printfEscapeBackslashes: Int?

    /// `unstatable`: directories listed by name only (see
    /// DeviceFiles.unstatableDirectories).
    public init(session: DeviceSession, unstatable: Set<String> = []) {
        self.session = session
        self.unstatable = unstatable
    }

    /// Checks that the console answers (some firmwares have none).
    public func connect() async throws {
        _ = try await serialized { try await self.learnPrompt() }
    }

    // MARK: Console exchange

    private func serialized<T>(_ op: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = queue
        let task = Task { @MainActor () async throws -> T in
            await previous.value
            return try await op()
        }
        queue = Task { _ = try? await task.value }
        return try await task.value
    }

    /// Sends `text` and collects console output until `marker` shows up.
    private func exchange(_ text: String, until marker: Data, timeout: TimeInterval,
                          onData: ((Int) -> Void)? = nil, after prefix: Data? = nil) async throws -> Data {
        guard session.consoleConnected else { throw MirageError.process("The console is not connected") }
        var buffer = Data()
        var finished = false
        var lastData = Date()
        var continuation: CheckedContinuation<Void, Error>?
        let token = session.observeConsole(replay: false) { data in
            let searchFrom = max(0, buffer.count - marker.count)
            buffer.append(data)
            lastData = Date()
            onData?(buffer.count)
            let start = prefix.flatMap { buffer.range(of: $0)?.upperBound }
            let matched = prefix == nil
                ? buffer.range(of: marker, in: searchFrom..<buffer.count) != nil
                : start.map { buffer.range(of: marker, in: $0..<buffer.count) != nil } ?? false
            if !finished, matched {
                finished = true
                continuation?.resume()
                continuation = nil
            }
        }
        defer { session.removeObserver(token) }
        session.sendConsole(Data(text.utf8))
        let watchdog = Task { @MainActor in
            while !finished && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !finished && Date().timeIntervalSince(lastData) > timeout {
                    finished = true
                    continuation?.resume(throwing: MirageError.process("The device's shell did not answer"))
                    continuation = nil
                }
            }
        }
        defer { watchdog.cancel() }
        if !finished {
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                if finished { c.resume() } else { continuation = c }
            }
        }
        if buffer.range(of: marker) == nil { throw MirageError.process("The device's shell did not answer") }
        return buffer
    }

    private func learnPrompt() async throws -> Data {
        if let prompt { return prompt }
        let nonce = Self.nonce()
        let marker = Data("\r\n\(nonce)\r\n".utf8)
        // Wait for the prompt in the same exchange. An echo response may
        // arrive in an earlier UART packet; a fixed delay and shared history
        // can race with slow guests or another console command.
        let raw = try await exchange("echo \(nonce)\r", until: Data("> ".utf8), timeout: 10, after: marker)
        let p = try Self.prompt(after: marker, in: raw)
        prompt = p
        return p
    }

    static func prompt(after marker: Data, in raw: Data) throws -> Data {
        guard let r = raw.range(of: marker) else {
            throw MirageError.process("The device's shell did not answer")
        }
        let tail = String(decoding: raw[r.upperBound...], as: UTF8.self)
        let pattern = try NSRegularExpression(pattern: #"(?m)^[A-Za-z0-9_.-]{1,16}> (\x1b\[K)?"#)
        guard let m = pattern.firstMatch(in: tail, range: NSRange(tail.startIndex..., in: tail)),
              let range = Range(m.range, in: tail) else {
            throw MirageError.process("The device's shell prompt was not recognized")
        }
        return Data(tail[range].utf8)
    }

    /// Runs one command line; returns its raw output.
    private func command(_ line: String, timeout: TimeInterval = 15, onData: ((Int) -> Void)? = nil) async throws -> Data {
        let prompt = try await learnPrompt()
        let nonce = Self.nonce()
        let marker = Data("\r\n\(nonce)\r\n".utf8)
        let raw = try await exchange("\(line)\recho \(nonce)\r", until: marker, timeout: timeout, onData: onData)
        let echo = Data("\(line)\r\n".utf8)
        let start = raw.range(of: echo)?.upperBound ?? raw.startIndex
        guard let next = raw.range(of: Data("echo \(nonce)\r\n".utf8), in: start..<raw.endIndex) else {
            throw MirageError.process("Unexpected console output")
        }
        return Self.removingPrompt(from: raw.subdata(in: start..<next.lowerBound), prompt: prompt)
    }

    static func removingPrompt(from output: Data, prompt: Data) -> Data {
        let clear = Data("\u{1b}[K".utf8)
        let plain = prompt.suffix(clear.count) == clear ? Data(prompt.dropLast(clear.count)) : prompt
        // UART packets may split the prompt from its optional clear-to-EOL.
        // Do not depend on which part arrived when learnPrompt completed.
        for suffix in [plain + clear, plain] where output.suffix(suffix.count) == suffix {
            return Data(output.dropLast(suffix.count))
        }
        return output
    }

    /// Syslog lines some firmwares print on the console (Band 9 Pro).
    private static let logLine = try! NSRegularExpression(pattern: "(?m)^.*\\[\\d\\d/\\d\\d \\d\\d:\\d\\d:\\d\\d\\] \\[.*\\n?")

    private func text(_ line: String, allowShellErrors: Bool = false) async throws -> String {
        let out = try await command(line)
        var s = String(decoding: out, as: UTF8.self).replacingOccurrences(of: "\r", with: "")
        s = Self.logLine.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        if !allowShellErrors, let err = s.split(separator: "\n").first(where: { $0.hasPrefix("nsh: ") }) {
            throw MirageError.process(String(err.dropFirst(5)))
        }
        return s
    }

    private static func nonce() -> String {
        "mirage" + String(UInt64.random(in: 0..<UInt64.max), radix: 36)
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for c in s {
            if c == "\"" || c == "\\" || c == "$" || c == "`" { out.append("\\") }
            out.append(c)
        }
        return out + "\""
    }

    // MARK: Listing

    private static let lsLine = try! NSRegularExpression(pattern: #"^\s*([-dlcbps][-rwxsStT]{9})\s+(\d+)\s+(.+)$"#)
    private static let lsOwnerLine = try! NSRegularExpression(pattern: #"^\s*([-dlcbps][-rwxsStT]{9})\s+\d+\s+\d+\s+(\d+)\s+(.+)$"#)

    // NuttX can include UID/GID before size. Detect it using /dev's known
    // root entry so filenames starting with numbers and spaces stay intact.
    static func listingHasOwners(_ rootListing: String) -> Bool {
        let deviceLine = try! NSRegularExpression(pattern:
            #"(?m)^\s*d[-rwxsStT]{9}\s+\d+\s+\d+\s+\d+\s+(?:/)?dev/\r?$"#)
        return deviceLine.firstMatch(in: rootListing,
                                    range: NSRange(rootListing.startIndex..., in: rootListing)) != nil
    }

    static func parseListing(_ output: String, path: String, hasOwners: Bool) -> [GuestEntry] {
        let pattern = hasOwners ? lsOwnerLine : lsLine
        return output.split(separator: "\n").compactMap { line in
            let s = String(line).trimmingCharacters(in: .newlines)
            guard let match = pattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
                  let modeRange = Range(match.range(at: 1), in: s),
                  let sizeRange = Range(match.range(at: 2), in: s),
                  let nameRange = Range(match.range(at: 3), in: s) else { return nil }
            var name = String(s[nameRange])
            let mode = String(s[modeRange])
            let isDirectory = mode.hasPrefix("d") || name.hasSuffix("/")
            if name.hasSuffix("/") { name.removeLast() }
            return GuestEntry(name: GuestPath.name(name),
                              path: name.hasPrefix("/") ? name : GuestPath.join(path, name),
                              isDirectory: isDirectory, size: Int64(s[sizeRange]) ?? 0, mode: mode)
        }
    }

    private func entries(_ path: String) async throws -> [GuestEntry] {
        if unstatable.contains(path) {
            let out = try await text("ls \(Self.quote(path))")
            return out.split(separator: "\n").dropFirst().compactMap { line in
                var name = line.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return nil }
                let isDir = name.hasSuffix("/")
                if isDir { name.removeLast() }
                return GuestEntry(name: name, path: GuestPath.join(path, name), isDirectory: isDir, size: 0)
            }
        }
        let out = try await text("ls -l \(Self.quote(path))")
        if listingHasOwners == nil {
            let rootListing = path == "/" ? out : try await text("ls -l \"/\"")
            listingHasOwners = Self.listingHasOwners(rootListing)
        }
        return Self.parseListing(out, path: path, hasOwners: listingHasOwners == true)
    }

    public func list(_ path: String) async throws -> [GuestEntry] {
        try await serialized {
            try await self.entries(path).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    // MARK: Files

    public func read(_ path: String, progress: (@Sendable (Double) -> Void)?) async throws -> Data {
        try await serialized {
            let info = try await self.entries(path).first
            if let info, info.path != path { throw MirageError.invalid("\(path) is a directory") }
            let size = Int(info?.size ?? 0)
            let raw = try await self.command("cat \(Self.quote(path))", timeout: 20) { got in
                if size > 0 { progress?(min(1, Double(got) / Double(size))) }
            }
            var data = Data(capacity: raw.count)
            var i = raw.startIndex
            while i < raw.endIndex {
                let b = raw[i]
                if b == 0x0D, raw.index(after: i) < raw.endIndex, raw[raw.index(after: i)] == 0x0A {
                    i = raw.index(after: i)
                    continue
                }
                data.append(b)
                i = raw.index(after: i)
            }
            if size > 0 && data.count != size {
                let s = String(decoding: data.prefix(120), as: UTF8.self)
                if s.hasPrefix("nsh: ") { throw MirageError.process(String(s.dropFirst(5)).trimmingCharacters(in: .whitespacesAndNewlines)) }
                throw MirageError.io("Read \(data.count) of \(size) bytes from \(path); console output was interleaved")
            }
            return data
        }
    }

    /// Bytes NSH's parser may act on even inside double quotes (a quoted
    /// token ending in ">" is taken for a redirection).
    private static let metacharacters: Set<UInt8> = Set("\"\\$`<>|&;#'".utf8)

    /// printf argument lists, each fitting one NSH command line.
    static func printfLines(_ data: Data, target: String, maxArguments: Int = 6, escapeBackslashes: Int = 1) -> [String] {
        let quotedTarget = quote(target)
        var lines: [String] = []
        var args: [String] = []
        var length = 0
        var run = ""
        func flushRun() {
            guard !run.isEmpty else { return }
            args.append("\"" + run + "\"")
            length += run.count + 3
            run = ""
        }
        func flushLine() {
            flushRun()
            guard !args.isEmpty else { return }
            let redirect = lines.isEmpty ? ">" : ">>"
            lines.append("printf " + args.joined(separator: " ") + " \(redirect) " + quotedTarget)
            args = []
            length = 0
        }
        let budget = maxLine - quotedTarget.count - 12
        for b in data {
            let safe = b >= 0x20 && b < 0x7F && !Self.metacharacters.contains(b)
            if safe {
                if length + run.count + 3 >= budget || args.count + 1 > maxArguments { flushLine() }
                run.append(Character(UnicodeScalar(b)))
            } else {
                flushRun()
                let argument = String(repeating: "\\", count: escapeBackslashes) + String(format: "x%02x", b)
                if length + argument.count + 1 >= budget || args.count + 1 > maxArguments { flushLine() }
                args.append(argument)
                length += argument.count + 1
            }
        }
        flushLine()
        return lines
    }

    private func checkedUploadCommand(_ line: String) async throws {
        guard line.utf8.count < Self.maxLine else {
            throw MirageError.io("The upload path exceeds the device's shell line limit")
        }
        _ = try await text(line)
    }

    private func uploadEscapeBackslashes() async throws -> Int {
        if let printfEscapeBackslashes { return printfEscapeBackslashes }
        // Some NSH builds unescape arguments before cmd_printf, others pass
        // them through. Probe an ASCII byte without creating a guest file.
        for count in 1...2 {
            let escape = String(repeating: "\\", count: count) + "x41"
            let output = try await text("printf \(escape)")
            if output.trimmingCharacters(in: .whitespacesAndNewlines) == "A" {
                printfEscapeBackslashes = count
                return count
            }
        }
        throw MirageError.process("The device's printf does not support binary escapes")
    }

    private func uploadArgumentLimit() async throws -> Int {
        if let printfArgumentLimit { return printfArgumentLimit }
        var lower = 1
        var upper = 20
        var supported = 0
        while lower <= upper {
            let count = (lower + upper) / 2
            let arguments = Array(repeating: "\"x\"", count: count).joined(separator: " ")
            let output = try await text("printf \(arguments) > \"/dev/null\"", allowShellErrors: true)
            if output.contains("too many arguments") {
                upper = count - 1
            } else {
                if let error = output.split(separator: "\n").first(where: { $0.hasPrefix("nsh: ") }) {
                    throw MirageError.process(String(error))
                }
                supported = count
                lower = count + 1
            }
        }
        guard supported > 0 else { throw MirageError.process("The device's printf cannot accept upload data") }
        printfArgumentLimit = supported
        return supported
    }

    public func write(_ path: String, data: Data, progress: (@Sendable (Double) -> Void)?) async throws {
        try await serialized {
            let limit = try await self.uploadArgumentLimit()
            let escapes = try await self.uploadEscapeBackslashes()
            let temporary = GuestPath.join(GuestPath.parent(path), ".mirage-upload-" + Self.nonce())
            do {
                if data.isEmpty {
                    try await self.checkedUploadCommand("echo -n \"\" > \(Self.quote(temporary))")
                } else {
                    let lines = Self.printfLines(data, target: temporary, maxArguments: limit, escapeBackslashes: escapes)
                    for (index, line) in lines.enumerated() {
                        try await self.checkedUploadCommand(line)
                        progress?(Double(index + 1) / Double(lines.count))
                    }
                }
                guard let uploaded = try await self.entries(temporary).first,
                      uploaded.size == data.count else {
                    throw MirageError.io("The uploaded file size does not match the source")
                }
                try await self.checkedUploadCommand("mv \(Self.quote(temporary)) \(Self.quote(path))")
            } catch {
                try? await self.checkedUploadCommand("rm \(Self.quote(temporary))")
                throw error
            }
        }
    }

    public func createDirectory(_ path: String) async throws {
        try await serialized { _ = try await self.text("mkdir \(Self.quote(path))") }
    }

    private func removeTree(_ path: String, isDirectory: Bool) async throws {
        if isDirectory {
            for e in try await entries(path) {
                try await removeTree(e.path, isDirectory: e.isDirectory)
            }
            _ = try await text("rmdir \(Self.quote(path))")
        } else {
            _ = try await text("rm \(Self.quote(path))")
        }
    }

    public func remove(_ path: String) async throws {
        try await serialized {
            let parent = try await self.entries(GuestPath.parent(path))
            let isDir = parent.first { $0.name == GuestPath.name(path) }?.isDirectory ?? false
            try await self.removeTree(path, isDirectory: isDir)
        }
    }

    public func rename(_ path: String, to newPath: String) async throws {
        try await serialized { _ = try await self.text("mv \(Self.quote(path)) \(Self.quote(newPath))") }
    }
}

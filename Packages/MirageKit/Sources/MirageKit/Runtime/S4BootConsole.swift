import Foundation

/// Presentation only. Firmware 3.202.79 probes several optional TEE objects at
/// startup. An empty store returns ITEM_NOT_FOUND, even after a successful mount.
/// Keep the raw UART stream for NSH, file transfers and diagnosis.
@MainActor
final class S4BootConsole {
    private static let missing = try! NSRegularExpression(pattern:
        #"^ERR \[[0-9]+\] ca_(?:pin:pin_is_exist|comsst:comsst_data_read|triad:triad_load_did|alipay:alipay_tee_data_read|wxcodepay:(?:is_wxcodepay_tee_data_exited|wxcodepay_tee_data_read)):[0-9]+: TEEC_InvokeCommand failed with code 0xffff0008 origin 0x0{1,8}\r?\n$"#)
    private static let prefix = Data("ERR [".utf8)
    private let emit: (Data) -> Void
    private var boot: Date?
    private var pending = Data()
    private var flushTask: Task<Void, Never>?
    private var lineStart = true
    private var skipSeparator = false
    private var summarized = false
    private var remaining = 8192

    init(emit: @escaping (Data) -> Void) { self.emit = emit }

    func receive(_ data: Data, startedAt: Date?, replay: Bool = false) {
        guard let startedAt else { emit(data); return }
        if boot != startedAt {
            flush()
            boot = startedAt
            skipSeparator = false
            summarized = false
            remaining = 8192
            lineStart = true
        }
        guard remaining > 0, replay || Date().timeIntervalSince(startedAt) < 30 else {
            flush()
            emit(data)
            return
        }
        let count = min(remaining, data.count)
        remaining -= count
        var output = Data()
        for byte in data.prefix(count) {
            guard lineStart else {
                output.append(byte)
                lineStart = byte == 10
                continue
            }
            pending.append(byte)
            if byte == 10 {
                let line = String(decoding: pending, as: UTF8.self)
                if Self.missing.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    if !summarized {
                        output.append(contentsOf: "[Mirage] S4 eSIM 启动时未找到部分 TEE 对象（0xffff0008），重复读取已合并。详见 Logs/console.log。\r\n".utf8)
                        summarized = true
                    }
                    skipSeparator = true
                } else {
                    if !skipSeparator || (line != "\r\n" && line != "\n") { output.append(pending) }
                    skipSeparator = false
                }
                pending.removeAll(keepingCapacity: true)
            } else if pending.count > 256 || !(pending.starts(with: Self.prefix.prefix(pending.count))
                                               || (skipSeparator && pending.count == 1 && byte == 13)) {
                output.append(pending)
                pending.removeAll(keepingCapacity: true)
                lineStart = false
                skipSeparator = false
            }
        }
        if !output.isEmpty { emit(output) }
        if count < data.count {
            flush()
            emit(Data(data.dropFirst(count)))
        } else if !pending.isEmpty && flushTask == nil {
            // A truncated UART write must never hold a prompt indefinitely.
            flushTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                if !Task.isCancelled { self?.flush() }
            }
        }
    }

    func flush() {
        flushTask?.cancel()
        flushTask = nil
        if !pending.isEmpty {
            emit(pending)
            pending.removeAll()
            lineStart = false
        }
    }
}

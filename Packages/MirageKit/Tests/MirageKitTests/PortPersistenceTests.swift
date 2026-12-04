import Testing
@testable import MirageKit
#if canImport(Darwin)
import Darwin
#endif

@Test func loopbackPortsSurviveRepeatedAllocation() throws {
    let first = try DeviceEndpoints.loopback()
    for _ in 0..<3 {
        #expect(try DeviceEndpoints.loopback(preferred: first) == first)
    }
}

#if canImport(Darwin)
@Test func occupiedPortChangesOnlyItsEndpoint() throws {
    let first = try DeviceEndpoints.loopback()
    guard case .tcp(let port) = first.qmp else { return }
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    #expect(fd >= 0)
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = UInt16(port).bigEndian
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let result = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    #expect(result == 0)
    #expect(listen(fd, 1) == 0)
    #expect(!isLoopbackPortFree(port))
    let next = try DeviceEndpoints.loopback(preferred: first)
    #expect(next.qmp != first.qmp)
    #expect(next.qmpAux == first.qmpAux)
    #expect(next.vnc == first.vnc)
    #expect(next.console == first.console)
    #expect(next.gdb == first.gdb)
}
#endif

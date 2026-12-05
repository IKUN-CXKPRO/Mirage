import Testing
@testable import MirageKit

@Test(arguments: [DeviceProfile.o62lte, .q63, .p62, .r62])
func watchBootUsesGuestInstructionTime(profile: DeviceProfile) {
    #expect(LaunchPlan.clockArguments(profile: profile, extraArguments: []) ==
            ["-icount", "ips=130000000,align=on,sleep=on,exact-io=off"])
}

@Test(arguments: [["-icount", "shift=3"], ["-icount=shift=3"]])
func explicitGuestClockIsPreserved(arguments: [String]) {
    for profile in [DeviceProfile.r62, .o62lte] {
        #expect(LaunchPlan.clockArguments(profile: profile, extraArguments: arguments).isEmpty)
    }
}

@Test func bandKeepsExistingClockMode() {
    #expect(LaunchPlan.clockArguments(profile: .p67, extraArguments: []).isEmpty)
}

@Test func s4ESIMPreservesExplicitAccelerator() {
    #expect(LaunchPlan.clockArguments(profile: .o62lte, extraArguments: ["-accel", "tcg,thread=multi"]).isEmpty)
}

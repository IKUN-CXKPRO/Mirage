import Testing
@testable import MirageKit

@Test(arguments: [DeviceProfile.q63, .q64, .p62, .r62, .r63])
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

@Test(arguments: [DeviceProfile.p67, .o62lte])
func devicesKeepWallClockTiming(profile: DeviceProfile) {
    #expect(LaunchPlan.clockArguments(profile: profile, extraArguments: []).isEmpty)
}

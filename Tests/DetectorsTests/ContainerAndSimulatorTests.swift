import Testing
import Foundation
@testable import Detectors
import ProcessKit

private func container(name: String, hoursUp: Double) -> ContainerSample {
    ContainerSample(id: "id-\(name)", name: name, image: "\(name):latest",
                    startedAt: Fixtures.now.addingTimeInterval(-hoursUp * 3600))
}

@Test func flagsEachLongRunningContainer() {
    let snapshot = Fixtures.snapshot(
        processes: [],
        containers: [container(name: "selene-api", hoursUp: 22),
                     container(name: "selene-postgres", hoursUp: 22)])
    let findings = ContainerDetector().findings(in: snapshot, history: History(), settings: Settings())

    #expect(findings.count == 2)
    #expect(findings.allSatisfy { $0.kind == .container })
    #expect(findings.allSatisfy {
        if case .container = $0.target { return true } else { return false }
    })
}

@Test func ignoresContainersStartedMinutesAgo() {
    let snapshot = Fixtures.snapshot(processes: [], containers: [container(name: "fresh", hoursUp: 0.1)])

    #expect(ContainerDetector().findings(in: snapshot, history: History(), settings: Settings()).isEmpty)
}

@Test func containerIdentityUsesTheNameSoItSurvivesRecreation() {
    let snapshot = Fixtures.snapshot(processes: [], containers: [container(name: "selene-api", hoursUp: 22)])
    let findings = ContainerDetector().findings(in: snapshot, history: History(), settings: Settings())

    #expect(findings[0].identity == "container:selene-api")
}

@Test func flagsASimulatorBootedHoursAgo() {
    let simulator = SimulatorSample(id: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5",
                                    bootedAt: Fixtures.now.addingTimeInterval(-5 * 3600))
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: [], simulators: [simulator]),
        history: History(), settings: Settings())

    #expect(findings.count == 1)
    #expect(findings[0].target == .simulator("A1B2"))
    #expect(findings[0].title.contains("iPhone 17 Pro"))
}

@Test func ignoresASimulatorBootedMinutesAgo() {
    let simulator = SimulatorSample(id: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5",
                                    bootedAt: Fixtures.now.addingTimeInterval(-120))

    #expect(SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: [], simulators: [simulator]),
        history: History(), settings: Settings()).isEmpty)
}

@Test func flagsASimulatorWithAnUnknownBootTime() {
    // Boot time could not be resolved; being booted at all is still worth showing.
    let simulator = SimulatorSample(id: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5", bootedAt: nil)
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: [], simulators: [simulator]),
        history: History(), settings: Settings())

    #expect(findings.count == 1)
    #expect(findings[0].detail.contains("booted"))
}

// MARK: What a device is holding

private let runtimeRoot = "/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot"

/// One booted device as the process table shows it: everything descends from
/// the device's own `launchd_sim`.
private func bootedDevice(udid: String, launchd pid: Int32, memory: [UInt64],
                          charged: [UInt64]? = nil) -> [ProcessSample] {
    let home = "/Users/x/Library/Developer/CoreSimulator/Devices/\(udid)"
    var processes = [Fixtures.process(pid: pid, path: "\(runtimeRoot)/sbin/launchd_sim",
                                       args: ["launchd_sim", "\(home)/data"], ageHours: 5, rssMB: 20)]
    var parent = pid
    for (index, megabytes) in memory.enumerated() {
        let child = pid + Int32(index) + 1
        processes.append(Fixtures.process(
            pid: child, ppid: parent, path: "\(home)/data/Containers/Bundle/Application/7/App.app/App",
            args: ["App"], ageHours: 4, rssMB: megabytes,
            footprintMB: charged.map { $0[index] }))
        parent = child
    }
    return processes
}

private let booted = SimulatorSample(id: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5",
                                     bootedAt: Fixtures.now.addingTimeInterval(-5 * 3600))

@Test func aSimulatorRowSaysWhatTheDeviceIsHolding() {
    // The row used to carry nothing under its age, while the device was the
    // largest thing on the Mac — and the header's "held" figure agreed.
    let processes = bootedDevice(udid: "A1B2", launchd: 300, memory: [100, 300, 80])
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: processes, simulators: [booted]),
        history: History(), settings: Settings())

    #expect(findings.count == 1)
    #expect(findings[0].memoryBytes == 500 * 1_048_576)   // launchd_sim's own 20 too
    #expect(findings[0].detail == "iOS 26.5 · 4 processes")
    #expect(findings[0].explanation.contains("its 4 processes are charged up to 500 MB between them"))
    #expect(findings[0].details.contains("Holding: up to 500 MB across 4 processes"))
    // A device ticking over is a thing sitting there, not a thing burning
    // CPU: the row stays grey and says what it holds.
    #expect(findings[0].cpuPercent == 0)
}

@Test func aDevicesFigureIsWhatItsProcessesAreChargedNotWhatIsResident() {
    // Measured on a 16 GB Mac with one iPhone booted: added up by what was
    // resident, the device's processes came to 22.8 GB; by what the kernel
    // charges them, 10.3 GB; and shutting the device down gave the machine
    // back five. Resident size counts the runtime's code once for each of
    // its two hundred processes.
    let processes = bootedDevice(udid: "A1B2", launchd: 300, memory: [300, 300, 300],
                                 charged: [100, 100, 100])
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: processes, simulators: [booted]),
        history: History(), settings: Settings())

    #expect(findings[0].memoryBytes == 320 * 1_048_576)   // launchd_sim, which was given no charge, keeps its 20
}

@Test func aDeviceFoundBareAndWithAnUnknownBootTimeSaysBoth() {
    // Only its launchd_sim is to be seen, and simctl will not say when it
    // started: both things are said, without a plural where there is one.
    let processes = bootedDevice(udid: "A1B2", launchd: 300, memory: [])
    let justBooted = SimulatorSample(id: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5", bootedAt: nil)
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: processes, simulators: [justBooted]),
        history: History(), settings: Settings())

    #expect(findings[0].detail == "iOS 26.5 · 1 process · booted, start time unknown")
    #expect(findings[0].explanation.contains("its one process is charged 20 MB"))
    #expect(findings[0].details.contains("across 1 process"))
}

@Test func eachDeviceIsCountedOnItsOwn() {
    let processes = bootedDevice(udid: "A1B2", launchd: 300, memory: [100])
        + bootedDevice(udid: "C3D4", launchd: 400, memory: [1024, 300])
    let other = SimulatorSample(id: "C3D4", name: "iPad Pro", runtime: "iPadOS 26.5",
                                bootedAt: Fixtures.now.addingTimeInterval(-3 * 3600))
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: processes, simulators: [booted, other]),
        history: History(), settings: Settings())

    #expect(findings.map(\.title) == ["iPhone 17 Pro", "iPad Pro"])   // oldest first
    #expect(findings.map(\.memoryBytes) == [120 * 1_048_576, 1_344 * 1_048_576])
}

@Test func aDeviceThatCannotBeFoundStillGetsARow() {
    // simctl says it is booted and there is no launchd_sim to be seen: still
    // a device that is switched on, with nothing to say about its size.
    let findings = SimulatorDetector().findings(
        in: Fixtures.snapshot(processes: [], simulators: [booted]),
        history: History(), settings: Settings())

    #expect(findings.count == 1)
    #expect(findings[0].memoryBytes == 0)
    #expect(findings[0].detail == "iOS 26.5")
    #expect(!findings[0].explanation.contains("charged"))
}

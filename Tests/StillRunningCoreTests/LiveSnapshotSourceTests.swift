import Testing
import Foundation
@testable import StillRunningCore
import DockerClient
import ProcessKit
import SimulatorSource

private struct StubSimulators: SimulatorControl {
    let devices: [BootedSimulator]
    func booted() async throws -> [BootedSimulator] { devices }
    func shutdown(udid: String) async throws {}
    func boot(udid: String) async throws {}
}

@Test func resolvesSimulatorBootTimeFromItsLaunchdProcess() {
    let udid = "A1B2-C3D4"
    let bootTime = Date(timeIntervalSince1970: 1_785_000_000)
    let launchdSim = ProcessSample(
        pid: 8100, ppid: 1, uid: 501,
        executablePath: "/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot/sbin/launchd_sim",
        arguments: ["launchd_sim", "/Users/x/Library/Developer/CoreSimulator/Devices/\(udid)/data"],
        startedAt: bootTime, hasControllingTTY: false, cpuTimeNanos: 0, residentBytes: 0)

    #expect(LiveSnapshotSource.bootTime(forSimulator: udid, in: [launchdSim]) == bootTime)
}

@Test func returnsNilBootTimeWhenNoLaunchdProcessMatches() {
    #expect(LiveSnapshotSource.bootTime(forSimulator: "A1B2", in: []) == nil)
}

@Test func liveSampleIncludesTheCurrentProcessAndIsInternallyConsistent() async {
    let source = LiveSnapshotSource(simulators: StubSimulators(devices: []))
    let snapshot = await source.sample()

    #expect(snapshot.ownPID == ProcessInfo.processInfo.processIdentifier)
    #expect(snapshot.currentUID == getuid())
    #expect(snapshot.processes.contains { $0.pid == snapshot.ownPID })
    #expect(snapshot.takenAt.timeIntervalSinceNow > -5)
}

@Test func aMissingDockerDaemonDoesNotBreakTheSnapshot() async {
    let source = LiveSnapshotSource(docker: DockerDiscovery(candidates: { [] }),
                                    simulators: StubSimulators(devices: []))
    let snapshot = await source.sample()

    #expect(snapshot.containers.isEmpty)
    #expect(!snapshot.processes.isEmpty)
}

@Test func simctlIsOnlyConsultedWhenADeviceIsActuallyBooted() {
    // Spawning simctl is the most expensive part of a sample, and a booted
    // device always leaves a launchd_sim behind.
    let ordinary = ProcessSample(
        pid: 100, ppid: 1, uid: 501, executablePath: "/usr/bin/thing", arguments: ["thing"],
        startedAt: Date(), hasControllingTTY: false, cpuTimeNanos: 0, residentBytes: 0)
    let launchdSim = ProcessSample(
        pid: 200, ppid: 1, uid: 501,
        executablePath: "/Library/Developer/CoreSimulator/…/sbin/launchd_sim",
        arguments: ["launchd_sim"], startedAt: Date(), hasControllingTTY: false,
        cpuTimeNanos: 0, residentBytes: 0)

    #expect(LiveSnapshotSource.hasBootedSimulator(in: [ordinary]) == false)
    #expect(LiveSnapshotSource.hasBootedSimulator(in: [ordinary, launchdSim]) == true)
    #expect(LiveSnapshotSource.hasBootedSimulator(in: []) == false)
}

// MARK: When simctl is asked

/// Answers from a list — the last answer repeating — and counts the times it
/// is asked.
private final class AskedSimulators: SimulatorControl, @unchecked Sendable {
    private let answers: [[BootedSimulator]]
    private let times = Locked(0)
    var asked: Int { times.withLock { $0 } }

    init(_ answers: [[BootedSimulator]]) { self.answers = answers }

    func booted() async throws -> [BootedSimulator] {
        times.withLock { count in
            let answer = answers[min(count, answers.count - 1)]
            count += 1
            return answer
        }
    }
    func shutdown(udid: String) async throws {}
    func boot(udid: String) async throws {}
}

/// The machine, as the test says it is.
private final class Machine: @unchecked Sendable {
    private let processes = Locked<[ProcessSample]>([])
    func set(_ processes: [ProcessSample]) { self.processes.withLock { $0 = processes } }
    func read() -> [ProcessSample] { processes.withLock { $0 } }
}

private func launchdSim(pid: Int32, started: TimeInterval = 1_785_000_000) -> ProcessSample {
    ProcessSample(
        pid: pid, ppid: 1, uid: 501,
        executablePath: "/Library/Developer/CoreSimulator/Profiles/Runtimes/iOS.simruntime/Contents/Resources/RuntimeRoot/sbin/launchd_sim",
        arguments: ["launchd_sim"], startedAt: Date(timeIntervalSince1970: started),
        hasControllingTTY: false, cpuTimeNanos: 0, residentBytes: 0)
}

private let oneDevice = [BootedSimulator(udid: "A1B2", name: "iPhone 17 Pro", runtime: "iOS 26.5")]

@Test func simctlIsAskedWhenTheBootedDevicesChangeAndNotOtherwise() async {
    // With a device up this was the whole cost of a sample: 221 ms with the
    // panel open, of which all but a few was simctl being started again to
    // say what it had said five seconds before.
    let machine = Machine()
    let simctl = AskedSimulators([oneDevice])
    let source = LiveSnapshotSource(processes: machine.read, simulators: simctl)

    machine.set([launchdSim(pid: 300)])
    _ = await source.sample()
    _ = await source.sample()
    _ = await source.sample()
    #expect(simctl.asked == 1)     // the same device, with nothing new to say

    machine.set([launchdSim(pid: 300), launchdSim(pid: 400)])
    _ = await source.sample()
    #expect(simctl.asked == 2)     // a second one came up

    machine.set([launchdSim(pid: 400)])
    _ = await source.sample()
    #expect(simctl.asked == 3)     // the first one went

    machine.set([])
    _ = await source.sample()
    #expect(simctl.asked == 3)     // with none up there is nothing to ask
}

@Test func aPidHandedToANewDeviceIsNotTakenForTheOldOne() async {
    let machine = Machine()
    let simctl = AskedSimulators([oneDevice])
    let source = LiveSnapshotSource(processes: machine.read, simulators: simctl)
    machine.set([launchdSim(pid: 300, started: 1_785_000_000)])
    _ = await source.sample()

    machine.set([launchdSim(pid: 300, started: 1_785_009_000)])
    _ = await source.sample()
    #expect(simctl.asked == 2)     // the same pid, started later: another device
}

@Test func anEmptyAnswerFromSimctlIsNotKept() async {
    // A device's launchd_sim is up before simctl lists the device as booted.
    // Kept, that first empty answer would have hidden the device until
    // another one came up or went down.
    let machine = Machine()
    let simctl = AskedSimulators([[], oneDevice])
    let source = LiveSnapshotSource(processes: machine.read, simulators: simctl)
    machine.set([launchdSim(pid: 300)])

    #expect(await source.sample().simulators.isEmpty)
    #expect(simctl.asked == 1)
    #expect(await source.sample().simulators.map(\.id) == ["A1B2"])   // asked again, and it had it
    #expect(simctl.asked == 2)
    _ = await source.sample()
    #expect(simctl.asked == 2)     // an answer with something in it is kept
}

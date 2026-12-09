import Darwin
import Foundation
import DockerClient
import ProcessKit
import SimulatorSource

/// Assembles one `Snapshot` from all three sources. Every source failure
/// degrades to an empty list: a missing Docker daemon must never stop the app
/// from reporting processes.
public struct LiveSnapshotSource: SnapshotSource {
    private let readProcesses: @Sendable () -> [ProcessSample]
    private let docker: DockerDiscovery
    private let simulators: any SimulatorControl
    private let launchd: any LaunchdJobSource
    private let power: any PowerAssertionSource
    /// What simctl last said was booted, and which `launchd_sim`s it said it
    /// about.
    private let toldDevices: Locked<(about: Set<String>, devices: [BootedSimulator])?>

    public init(processes: LiveProcessSource = LiveProcessSource(),
                docker: DockerDiscovery = DockerDiscovery(),
                simulators: any SimulatorControl = SimctlSource(),
                launchd: any LaunchdJobSource = LaunchctlJobs(),
                power: any PowerAssertionSource = LivePowerAssertions(),
                containerTimeout: TimeInterval = Self.listTimeout) {
        self.readProcesses = { processes.processes() }
        self.docker = docker
        self.simulators = simulators
        self.launchd = launchd
        self.power = power
        self.containerTimeout = containerTimeout
        self.toldDevices = Locked(nil)
    }

    /// For tests, which say what is on the machine themselves.
    init(processes: @escaping @Sendable () -> [ProcessSample],
         docker: DockerDiscovery = DockerDiscovery(candidates: { [] }),
         simulators: any SimulatorControl) {
        self.readProcesses = processes
        self.docker = docker
        self.simulators = simulators
        self.launchd = LaunchctlJobs()
        self.power = LivePowerAssertions()
        self.containerTimeout = Self.listTimeout
        self.toldDevices = Locked(nil)
    }

    public func sample() async -> Snapshot {
        let samples = readProcesses()
        // Asked at the same time, because neither has any reason to wait for
        // the other, and either can be the slow one: an engine that is still
        // coming up, or the first simctl of a sample.
        async let containers = containerSamples()
        async let devices = simulatorSamples(processes: samples)
        return Snapshot(
            takenAt: Date(),
            processes: samples,
            containers: await containers,
            simulators: await devices,
            currentUID: getuid(),
            ownPID: ProcessInfo.processInfo.processIdentifier,
            managedPIDs: launchd.managedPIDs(),
            // Uptime excludes sleep, which is what makes it the right divisor
            // for a rate. This machine had been up eleven hours and awake for
            // under seven of them when that mattered.
            awakeUptime: ProcessInfo.processInfo.systemUptime,
            assertions: power.assertions()
        )
    }

    /// Half of what a click gets. A sample runs every few seconds while the
    /// panel is open, and an engine that takes the connection and never
    /// answers must not hold the panel up for most of that time.
    public static let listTimeout: TimeInterval = 5
    private let containerTimeout: TimeInterval

    private func containerSamples() async -> [ContainerSample] {
        guard let client = docker.client() else { return [] }
        do {
            return try await client.containers(timeout: containerTimeout).map {
                ContainerSample(id: $0.id, name: $0.displayName, image: $0.image, startedAt: $0.runningSince)
            }
        } catch {
            docker.engineDidNotAnswer()
            return []
        }
    }

    private func simulatorSamples(processes samples: [ProcessSample]) async -> [SimulatorSample] {
        let running = Self.launchdSimulators(in: samples)
        guard !running.isEmpty else { return [] }

        // simctl takes eighty milliseconds and well over that on a loaded
        // machine, and has nothing new to say while the same devices are up.
        // It is asked when they change. With a device booted this was most of
        // a sample — 221 ms on the Mac this is written on while it was busy —
        // and a sample is 40 without it.
        if let told = toldDevices.withLock({ $0?.about == running ? $0?.devices : nil }) {
            return Self.samples(told, in: samples)
        }
        guard let devices = try? await simulators.booted() else { return [] }
        // Nothing is kept from an empty answer: a device whose launchd_sim is
        // up and which simctl does not list yet is still booting, and will be
        // on the next answer.
        if !devices.isEmpty { toldDevices.withLock { $0 = (running, devices) } }
        return Self.samples(devices, in: samples)
    }

    private static func samples(_ devices: [BootedSimulator],
                                in processes: [ProcessSample]) -> [SimulatorSample] {
        devices.map {
            SimulatorSample(id: $0.udid, name: $0.name, runtime: $0.runtime,
                            bootedAt: bootTime(forSimulator: $0.udid, in: processes))
        }
    }

    /// Spawning simctl is the most expensive part of a sample, and a booted
    /// device always leaves a launchd_sim behind. So it is asked when there is
    /// one — which is not the common case — and then only when they change.
    static func hasBootedSimulator(in processes: [ProcessSample]) -> Bool {
        !launchdSimulators(in: processes).isEmpty
    }

    /// Every `launchd_sim` on the machine, each as a pid with its start time,
    /// so that a pid handed to a new process does not pass for the old one.
    static func launchdSimulators(in processes: [ProcessSample]) -> Set<String> {
        Set(processes.filter { $0.name == "launchd_sim" }
            .map { "\($0.pid) \($0.startedAt.timeIntervalSince1970)" })
    }

    /// simctl does not report boot time, but every booted device runs a
    /// launchd_sim whose arguments carry the device's UDID.
    static func bootTime(forSimulator udid: String, in processes: [ProcessSample]) -> Date? {
        processes.first { process in
            process.name == "launchd_sim" && process.arguments.contains { $0.contains(udid) }
        }?.startedAt
    }
}

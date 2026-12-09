import Darwin
import Foundation
import DockerClient
import ProcessKit
import SimulatorSource

/// Assembles one `Snapshot` from all three sources. Every source failure
/// degrades to an empty list: a missing Docker daemon must never stop the app
/// from reporting processes.
public struct LiveSnapshotSource: SnapshotSource {
    private let processes: LiveProcessSource
    private let docker: DockerDiscovery
    private let simulators: any SimulatorControl
    private let launchd: any LaunchdJobSource
    private let power: any PowerAssertionSource

    public init(processes: LiveProcessSource = LiveProcessSource(),
                docker: DockerDiscovery = DockerDiscovery(),
                simulators: any SimulatorControl = SimctlSource(),
                launchd: any LaunchdJobSource = LaunchctlJobs(),
                power: any PowerAssertionSource = LivePowerAssertions(),
                containerTimeout: TimeInterval = Self.listTimeout) {
        self.processes = processes
        self.docker = docker
        self.simulators = simulators
        self.launchd = launchd
        self.power = power
        self.containerTimeout = containerTimeout
    }

    public func sample() async -> Snapshot {
        let samples = processes.processes()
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
        guard Self.hasBootedSimulator(in: samples) else { return [] }
        guard let devices = try? await simulators.booted() else { return [] }
        return devices.map {
            SimulatorSample(id: $0.udid, name: $0.name, runtime: $0.runtime,
                            bootedAt: Self.bootTime(forSimulator: $0.udid, in: samples))
        }
    }

    /// Spawning simctl costs about eighty milliseconds, every few seconds,
    /// forever. A booted device always runs a launchd_sim, so when there is
    /// none there is nothing to ask about — which is the common case.
    static func hasBootedSimulator(in processes: [ProcessSample]) -> Bool {
        processes.contains { $0.name == "launchd_sim" }
    }

    /// simctl does not report boot time, but every booted device runs a
    /// launchd_sim whose arguments carry the device's UDID.
    static func bootTime(forSimulator udid: String, in processes: [ProcessSample]) -> Date? {
        processes.first { process in
            process.name == "launchd_sim" && process.arguments.contains { $0.contains(udid) }
        }?.startedAt
    }
}

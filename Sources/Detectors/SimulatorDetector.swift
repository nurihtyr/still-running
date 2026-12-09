import Foundation
import ProcessKit

/// A booted simulator holds a lot of memory and keeps a device's worth of
/// daemons alive long after the build you were testing.
public struct SimulatorDetector: Detector {
    public let kind: FindingKind = .simulator

    public init() {}

    public func findings(in snapshot: Snapshot, history: History, settings: Settings) -> [Finding] {
        let tree = ProcessTree(snapshot.processes)
        return snapshot.simulators.compactMap { simulator -> Finding? in
            let age = simulator.bootedAt.map { snapshot.takenAt.timeIntervalSince($0) }
            if let age, age < settings.minimumAge { return nil }

            // Everything the device runs descends from its launchd_sim, and
            // all of it is in this Mac's process table. An Android emulator
            // has always been able to say what it holds; this is the same
            // sentence for the same reason — and the header's "held" figure
            // was leaving out the largest thing on many machines.
            var claimed = Set<Int32>()
            var footprint: UInt64 = 0
            var count = 0
            if let root = Self.launchd(of: simulator, in: snapshot) {
                let device = tree.group(from: root, claimed: &claimed)
                footprint = device.totalFootprintBytes
                count = device.count
            }

            var detail = simulator.runtime
            if count > 0 { detail += " · \(count) process\(count == 1 ? "" : "es")" }
            if age == nil { detail += " · booted, start time unknown" }

            return Finding(
                identity: "simulator:\(simulator.id)",
                kind: .simulator,
                title: simulator.name,
                detail: detail,
                cpuPercent: 0,
                memoryBytes: footprint,
                age: age ?? 0,
                target: .simulator(simulator.id),
                severity: .notable,
                explanation: Self.explain(simulator, footprintBytes: footprint, processes: count),
                revealPath: nil,
                details: Self.details(simulator, footprintBytes: footprint, processes: count))
        }
        .sorted { $0.age > $1.age }
    }

    static func details(_ simulator: SimulatorSample, footprintBytes: UInt64, processes: Int) -> String {
        var lines = ["Simulator: \(simulator.name) (\(simulator.runtime))",
                     "UDID: \(simulator.id)"]
        if processes > 0 {
            lines.append("Holding: up to \(Formatting.memory(footprintBytes)) across \(processes) process\(processes == 1 ? "" : "es")")
        }
        lines += ["", "xcrun simctl shutdown \(simulator.id)", "xcrun simctl boot \(simulator.id)"]
        return lines.joined(separator: "\n")
    }

    /// The device's own `init`. simctl does not say which is which, but every
    /// booted device runs one, and its arguments carry the device's UDID.
    static func launchd(of simulator: SimulatorSample, in snapshot: Snapshot) -> ProcessSample? {
        snapshot.processes.first { process in
            process.name == "launchd_sim" && process.arguments.contains { $0.contains(simulator.id) }
        }
    }

    /// The figure is said as a ceiling, because that is what it is. What a
    /// device's processes are charged adds memory they share to each of them,
    /// and a booted iPhone runs two hundred of them: on a 16 GB Mac one read
    /// 10 GB while shutting it down gave the machine five back.
    static func explain(_ simulator: SimulatorSample, footprintBytes: UInt64, processes: Int) -> String {
        var sentence = "\(FindingKind.simulator.plainDescription) This one is running \(simulator.runtime)"
        if processes == 1 {
            sentence += ", and its one process is charged \(Formatting.memory(footprintBytes))"
        } else if processes > 1 {
            sentence += ", and its \(processes) processes are charged up to \(Formatting.memory(footprintBytes)) between them"
        }
        sentence += ". Shutting it down is undoable — it boots again from the panel."
        return sentence
    }
}

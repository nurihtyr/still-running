import Testing
import Foundation
import Darwin
@testable import ProcessKit

@Test func liveSourceSeesTheTestProcessItself() {
    let source = LiveProcessSource()
    let processes = source.processes()
    let me = processes.first { $0.pid == getpid() }

    #expect(processes.count > 20)
    #expect(me != nil)
    #expect(me?.uid == getuid())
    #expect(me?.executablePath.isEmpty == false)
    #expect(me?.arguments.isEmpty == false)
    #expect(me!.startedAt < Date())
}

@Test func liveSourceReadsArgumentsOfOtherProcesses() {
    // The point is that argv of a process we did not spawn is readable
    // without elevated privileges.
    let processes = LiveProcessSource().processes()
    let others = processes.filter { $0.pid != getpid() && !$0.arguments.isEmpty }

    #expect(others.count > 5)
}

@Test func liveSourceReportsPlausibleResourceNumbers() {
    let processes = LiveProcessSource().processes()
    let me = processes.first { $0.pid == getpid() }

    #expect(me!.residentBytes > 1_048_576)          // a running test process holds at least a MB
    #expect(me!.cpuTimeNanos > 0)
    #expect(me!.ppid > 0)
}

/// The call the source makes, made here: the two cannot drift apart.
private func kernelCharge(of pid: Int32) -> UInt64? {
    var usage = rusage_info_current()
    let read = withUnsafeMutablePointer(to: &usage) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
        }
    }
    return read == 0 ? usage.ri_phys_footprint : nil
}

@Test func liveSourceReadsWhatTheKernelChargesTheTestProcess() {
    let me = LiveProcessSource().processes().first { $0.pid == getpid() }!
    guard let charged = kernelCharge(of: getpid()) else { return }

    #expect(me.footprintBytes > 1_048_576)
    // Read a moment apart, by a process that is still allocating.
    #expect(abs(Int64(me.footprintBytes) - Int64(charged)) < 8 * 1_048_576)
}

@Test func aProcessTheKernelWillNotSpeakForKeepsItsResidentSize() {
    // Another user's process — WindowServer is one — is in the table with its
    // resident size and without its charge, which is not this process's to
    // read. A zero there would have made it the smallest thing on the Mac.
    // Another user's only: one of ours that exits between the sweep and this
    // reads as refused too, and short-lived processes are everywhere.
    let silent = LiveProcessSource().processes().filter {
        $0.uid != getuid() && $0.residentBytes > 0 && kernelCharge(of: $0.pid) == nil
    }
    guard let process = silent.first else {
        return   // this kernel gives every charge out: nothing here to prove
    }

    #expect(process.footprintBytes == process.residentBytes)
}

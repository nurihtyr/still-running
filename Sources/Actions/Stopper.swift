import Foundation

public enum StopOutcome: Sendable, Equatable {
    case stopped
    /// Signalled, but still alive after the grace period. The UI offers force quit.
    case stillRunning
    case refused(reason: String)
    case failed(String)
}

public enum StopError: Error, Equatable, CustomStringConvertible {
    case signalFailed(pid: Int32, code: Int32)
    case noDockerDaemon

    /// A sentence for the panel, where an error gets one line. Interpolated
    /// plainly, this read `Could not stop: signalFailed(pid: 5019, code: 1)`.
    public var description: String {
        switch self {
        case .signalFailed(let pid, let code):
            "could not signal pid \(pid): \(String(cString: strerror(code)))"
        case .noDockerDaemon:
            "no container engine is running"
        }
    }
}

public protocol ProcessSignalling: Sendable {
    func send(_ signal: Int32, to pid: Int32) throws
    func isAlive(_ pid: Int32) -> Bool
}

public protocol ContainerStopping: Sendable {
    func stop(id: String) async throws
}

public protocol SimulatorStopping: Sendable {
    func shutdown(udid: String) async throws
}

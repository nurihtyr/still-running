import Testing
import Foundation
import Darwin
@testable import StillRunningCore
import Actions
import Detectors
import DockerClient
import ProcessKit
import SimulatorSource

// The Docker path, run against an engine.
//
// Nothing in it was ever exercised without a daemon installed: the HTTP over
// the socket, finding the socket, the stop request. The live test needs Docker
// and is skipped everywhere there is none, which is CI, and most Macs. This is
// enough of an engine to run all of it anywhere.

/// A container engine over a real unix socket, holding one container.
private final class FakeEngine: @unchecked Sendable {
    enum Manner { case answers, hangs, isCutOff }
    enum Failure: Error { case couldNotListen(Int32) }

    private let path: String
    private let id: String
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var peers: [Int32] = []
    private var logged: [String] = []
    private var accepted = 0
    private var manner: Manner = .answers

    init(name: String = "d.sock", container id: String = "abc123") {
        // Short names inside the temporary directory. A unix socket's address
        // is 104 bytes, and the path to that directory spends half of them.
        let short = String(UUID().uuidString.prefix(8))
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("sr-e\(short)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        path = directory.appendingPathComponent(name).path
        self.id = id
    }

    var socketPath: String { path }
    /// "GET /v1.43/containers/json", in the order they arrived.
    var requests: [String] { lock.withLock { logged } }
    /// Connections taken, including ones that were never answered.
    var connectionsTaken: Int { lock.withLock { accepted } }

    func start(manner: Manner = .answers) throws {
        lock.lock()
        defer { lock.unlock() }
        guard listener < 0 else { return }
        self.manner = manner

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.couldNotListen(errno) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            throw Failure.couldNotListen(0)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            for (index, byte) in bytes.enumerated() { buffer[index] = byte }
        }
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            throw Failure.couldNotListen(code)
        }

        listener = fd
        // On a thread of its own, not on one of the system's queues: this loop
        // blocks for as long as the engine lives, and a queue has a fixed
        // number of threads for everything that runs on it — which includes
        // the network stack's callbacks, the very thing a request waits on.
        Thread.detachNewThread { self.serve() }
    }

    /// Stops answering, and takes the socket file with it — the way an engine
    /// that was quit does.
    func stop() { closeUp(keepingTheSocket: false) }

    /// Stops answering and leaves the socket file behind — the way an engine
    /// that crashed does. The file is there; nothing is behind it.
    func crash() { closeUp(keepingTheSocket: true) }

    private func closeUp(keepingTheSocket: Bool) {
        lock.lock()
        let open = peers + (listener >= 0 ? [listener] : [])
        peers = []
        listener = -1
        lock.unlock()

        for fd in open {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
        if !keepingTheSocket {
            unlink(path)
            // The folder it lived in was this test's to make.
            try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent)
        }
    }

    private func serve() {
        while true {
            lock.lock()
            let listening = listener
            lock.unlock()
            guard listening >= 0 else { return }
            let peer = accept(listening, nil, nil)
            guard peer >= 0 else {
                // A connection the client gave up on before it was taken, a
                // signal, a moment without a descriptor to spare: none of them
                // is the end of the engine, and taking any of them for it left
                // every connection after that waiting in the backlog for the
                // whole timeout. A stopped listener is the end, and the loop
                // reads that on its way round.
                usleep(1_000)
                continue
            }
            lock.lock()
            peers.append(peer)
            accepted += 1
            lock.unlock()
            Thread.detachNewThread { self.answer(peer) }
        }
    }

    private func answer(_ peer: Int32) {
        guard let request = readRequest(peer) else { return hangUp(peer) }
        lock.lock()
        logged.append(request)
        let how = manner
        lock.unlock()
        // Hangs: the connection is held and nothing is ever said, until `stop`.
        // An engine on its way up, or one that is stuck — the case a timeout is
        // for. (Closing the connection instead would be a fast failure, which
        // is a different thing being tested.)
        guard how != .hangs else { return }
        let (status, body) = response(to: request)
        let announced = how == .isCutOff ? body.utf8.count + 50 : body.utf8.count
        let sent = how == .isCutOff ? String(body.prefix(5)) : body
        write("HTTP/1.1 \(status)\r\n"
              + "Content-Type: application/json\r\n"
              + "Content-Length: \(announced)\r\n"
              + "Connection: close\r\n\r\n" + sent, to: peer)
        hangUp(peer)
    }

    /// Closes a connection, and only the first time round. `closeUp` takes the
    /// connections it finds and closes them itself; one it has already taken
    /// is left alone here, because by now its number may be something else's —
    /// a connection another test is waiting on, closed from under it.
    private func hangUp(_ peer: Int32) {
        lock.lock()
        let mine = peers.contains { $0 == peer }
        peers.removeAll { $0 == peer }
        lock.unlock()
        guard mine else { return }
        close(peer)
    }

    private func readRequest(_ peer: Int32) -> String? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let end = Data("\r\n\r\n".utf8)
        while data.range(of: end) == nil {
            let count = recv(peer, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            data.append(buffer, count: count)
        }
        // "POST /v1.43/containers/abc123/stop?t=10": the verb and the path,
        // which is everything a test has an opinion about.
        let line = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        let fields = line.split(separator: " ").map(String.init)
        return fields.prefix(2).joined(separator: " ")
    }

    private func write(_ text: String, to fd: Int32) {
        var remaining = Array(text.utf8)
        while !remaining.isEmpty {
            let sent = send(fd, remaining, remaining.count, 0)
            guard sent > 0 else { return }
            remaining.removeFirst(sent)
        }
    }

    private func response(to request: String) -> (status: String, body: String) {
        let fields = request.split(separator: " ").map(String.init)
        let route = fields.count >= 2 ? fields[1] : ""
        switch route {
        case "/v1.43/containers/json":
            return ("200 OK",
                    #"[{"Id":"\#(id)","Names":["/web"],"Image":"nginx:latest","Created":1785000000,"State":"running","Status":"Up 2 hours"}]"#)
        case "/v1.43/containers/\(id)/json":
            return ("200 OK",
                    #"{"Id":"\#(id)","State":{"Status":"running","StartedAt":"2026-07-26T20:55:13.045630505Z"}}"#)
        case "/v1.43/containers/\(id)/stop?t=10", "/v1.43/containers/\(id)/start":
            return ("204 No Content", "")
        default:
            return ("404 Not Found", #"{"message":"No such container"}"#)
        }
    }
}

private struct NoSimulators: SimulatorControl {
    func booted() async throws -> [BootedSimulator] { [] }
    func shutdown(udid: String) async throws {}
    func boot(udid: String) async throws {}
}

private func source(watching engine: FakeEngine, timeout: TimeInterval = 5,
                    cooldown: TimeInterval = 30) -> LiveSnapshotSource {
    LiveSnapshotSource(docker: DockerDiscovery(candidates: { [engine.socketPath] }, cooldown: cooldown),
                       simulators: NoSimulators(), containerTimeout: timeout)
}

/// The app is a login item, so on most days it is running before any engine
/// is. It used to look for one once, at launch, and never again — so a Mac
/// where OrbStack or Docker Desktop was opened an hour after the menu bar came
/// up showed no containers until the app itself was restarted.
@Test func anEngineStartedAfterTheAppIsFoundOnTheNextLook() async throws {
    let engine = FakeEngine()
    let source = source(watching: engine)

    let before = await source.sample()
    #expect(before.containers.isEmpty)

    try engine.start()
    defer { engine.stop() }
    let listed = await source.sample().containers

    #expect(listed.map(\.name) == ["web"])
    // From inspect rather than from the list's `Created`: a container that was
    // made weeks ago and restarted this morning is this morning's.
    #expect(listed.first?.startedAt == ISO8601DateFormatter().date(from: "2026-07-26T20:55:13Z"))
}

/// An engine that takes the connection and says nothing is what a timeout is
/// for. It must cost one slow sample, not every slow sample: while the panel
/// is open a sample runs every five seconds, and a ten-second wait each time
/// is a panel that says "Checking…" for as long as the engine stays stuck.
@Test func anEngineThatNeverAnswersCostsOneSampleAndIsThenLeftAlone() async throws {
    let engine = FakeEngine()
    try engine.start(manner: .hangs)
    defer { engine.stop() }
    let source = source(watching: engine, timeout: 0.3, cooldown: 60)

    let started = Date()
    let first = await source.sample()
    let stalled = Date().timeIntervalSince(started)
    let second = await source.sample()
    let third = await source.sample()

    #expect(first.containers.isEmpty && second.containers.isEmpty && third.containers.isEmpty)
    #expect(stalled >= 0.3)
    // Asked once. The two samples after it did not so much as connect.
    #expect(engine.connectionsTaken == 1)
}

@Test func anEngineQuitWhileTheAppRunsIsReplacedWithoutAWait() async throws {
    let quit = FakeEngine(name: "a.sock", container: "old123")
    let replacement = FakeEngine(name: "b.sock", container: "new456")
    try quit.start()
    let docker = DockerDiscovery(candidates: { [quit.socketPath, replacement.socketPath] })
    let source = LiveSnapshotSource(docker: docker, simulators: NoSimulators(), containerTimeout: 30)

    let before = await source.sample()
    if before.containers.isEmpty {
        // Which side sat still is the whole question when this fails, and the
        // log said nothing the one time it has: on a shared runner, with every
        // other test against an engine passing around it.
        let direct = try? await DockerClient(socketPath: quit.socketPath).containers(timeout: 2)
        let afterwards = direct?.isEmpty == false ? "answered" : "did not answer"
        var said = "the first sample came back empty. The engine had taken "
        said += "\(quit.connectionsTaken) connection(s) and read \(quit.requests). "
        said += "Asked straight afterwards, it \(afterwards)."
        Issue.record("\(said)")
    }
    #expect(before.containers.map(\.id) == ["old123"])

    quit.stop()
    try replacement.start()
    defer { replacement.stop() }

    // The look that finds the old socket gone must not sit out a timeout to
    // learn it, which it used to: the state a refused connection sits in was
    // not one anybody was listening for. The timeout is long and the line is
    // well under it, so that a machine under load is not mistaken for a
    // client that waits: sitting it out would take the whole thirty.
    let started = Date()
    let between = await source.sample()
    let took = Date().timeIntervalSince(started)

    #expect(between.containers.isEmpty)
    #expect(took < 20)

    // And no cooldown follows. A socket that is still there belongs to an
    // engine that is stuck; this one was quit, and another took its place.
    let after = await source.sample()

    #expect(after.containers.map(\.id) == ["new456"])
}

@Test func aSocketLeftBehindByACrashedEngineIsNotWaitedFor() async throws {
    let engine = FakeEngine()
    try engine.start()
    engine.crash()
    defer { engine.stop() }
    let source = source(watching: engine, timeout: 30)

    let started = Date()
    let snapshot = await source.sample()
    let took = Date().timeIntervalSince(started)

    #expect(snapshot.containers.isEmpty)
    #expect(took < 20)   // not the timeout sat out, which here would be thirty seconds
    #expect(engine.connectionsTaken == 0)
}

@Test func stoppingReachesTheEngineThatIsRunningNow() async throws {
    let engine = FakeEngine()
    try engine.start()
    defer { engine.stop() }
    // The engine was not running when this was made, which used to matter.
    let stopper = ContainerStopper(docker: DockerDiscovery(candidates: { [engine.socketPath] }))

    try await stopper.stop(id: "abc123")

    #expect(engine.requests.contains("POST /v1.43/containers/abc123/stop?t=10"))
}

@Test func startingItAgainReachesTheEngineToo() async throws {
    let engine = FakeEngine()
    try engine.start()
    defer { engine.stop() }
    let restarter = RestartCoordinator(
        containers: ContainerStarter(docker: DockerDiscovery(candidates: { [engine.socketPath] })))
    let stopped = Finding(identity: "container:web", kind: .container, title: "web", detail: "nginx",
                          cpuPercent: 0, memoryBytes: 0, age: 7_200,
                          target: .container("abc123"), severity: .notable)

    #expect(await restarter.restart(stopped))

    #expect(engine.requests.contains("POST /v1.43/containers/abc123/start"))
}

/// What the panel ends up saying, in full: "Could not stop: " and then this.
@Test func anUnknownContainerIsNamedByTheEngineInWords() async throws {
    let engine = FakeEngine()
    try engine.start()
    defer { engine.stop() }
    let stopper = ContainerStopper(docker: DockerDiscovery(candidates: { [engine.socketPath] }))

    await #expect(throws: HTTPError.status(404, #"{"message":"No such container"}"#)) {
        try await stopper.stop(id: "nope")
    }
    #expect(HTTPError.status(404, #"{"message":"No such container"}"#).description
        == "the engine answered 404: No such container")
}

/// The socket client's own race, which no daemon was ever needed to hit. The
/// network stack reports an engine hanging up as a change of state as well as
/// as the end of what is being read, and the state used to fail the request
/// whenever it was dealt with first. Against an engine that answers at once —
/// three runs of forty — seventeen, twenty-four and twenty-nine requests in
/// each failed with "Network is down" while the whole of every response sat
/// waiting to be read.
@Test func fortyAnswersInARowAreAllReadInFull() async throws {
    let engine = FakeEngine()
    try engine.start()
    defer { engine.stop() }
    let client = DockerClient(socketPath: engine.socketPath)

    var failures: [String] = []
    for _ in 0..<40 {
        do {
            _ = try await client.containers()
        } catch {
            failures.append("\(error)")
        }
    }

    #expect(failures.isEmpty)
}

/// A response that stopped part-way is not a short response. It is handed on
/// from the socket as far as it came, and this is where it is found out.
@Test func anAnswerCutShortIsRefusedAndNotDecoded() async throws {
    let engine = FakeEngine()
    try engine.start(manner: .isCutOff)
    defer { engine.stop() }

    await #expect(throws: HTTPError.malformedResponse) {
        try await DockerClient(socketPath: engine.socketPath).containers()
    }
}

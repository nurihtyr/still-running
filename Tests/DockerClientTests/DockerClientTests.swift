import Testing
import Foundation
@testable import DockerClient

@Test func parsesStatusAndBody() throws {
    let raw = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nConnection: close\r\n\r\n[{\"Id\":\"abc\"}]"
    let response = try HTTPResponse(raw: Data(raw.utf8))

    #expect(response.status == 200)
    #expect(String(decoding: response.body, as: UTF8.self) == "[{\"Id\":\"abc\"}]")
}

@Test func parsesAnEmptyBody() throws {
    let response = try HTTPResponse(raw: Data("HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n".utf8))

    #expect(response.status == 204)
    #expect(response.body.isEmpty)
}

@Test func rejectsAResponseWithoutAHeaderTerminator() {
    #expect(throws: HTTPError.self) {
        _ = try HTTPResponse(raw: Data("HTTP/1.1 200 OK\r\nContent-Type: x".utf8))
    }
}

@Test func rejectsAMalformedStatusLine() {
    #expect(throws: HTTPError.self) {
        _ = try HTTPResponse(raw: Data("GARBAGE\r\n\r\n".utf8))
    }
}

@Test func undoesChunkedFraming() throws {
    // What the daemon actually sends, even with Connection: close.
    let raw = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
        + "5\r\n[{\"a\"\r\n4\r\n:1}]\r\n0\r\n\r\n"
    let response = try HTTPResponse(raw: Data(raw.utf8))

    #expect(response.status == 200)
    #expect(String(decoding: response.body, as: UTF8.self) == "[{\"a\":1}]")
}

@Test func leavesUnchunkedBodiesAlone() throws {
    let raw = "HTTP/1.1 200 OK\r\nContent-Length: 3\r\n\r\nabc"
    let response = try HTTPResponse(raw: Data(raw.utf8))

    #expect(String(decoding: response.body, as: UTF8.self) == "abc")
}

@Test func rejectsABodyShorterThanTheLengthItAnnounced() {
    // An engine that dies mid-answer. Decoding what did arrive would be hoping.
    let raw = "HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\n[{\"a\""

    #expect(throws: HTTPError.malformedResponse) { _ = try HTTPResponse(raw: Data(raw.utf8)) }
}

@Test func rejectsAChunkHeaderThatIsNotHexadecimal() {
    let raw = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\nzz\r\nbody\r\n0\r\n\r\n"

    #expect(throws: HTTPError.self) { _ = try HTTPResponse(raw: Data(raw.utf8)) }
}

@Test func decodesTheContainerListPayload() throws {
    let payload = """
    [{"Id":"09ac719c3957","Names":["/selene-web"],"Image":"selene-backend-web",
      "Created":1785000000,"State":"running","Status":"Up 20 hours"}]
    """
    let containers = try DockerClient.decodeContainers(Data(payload.utf8))

    #expect(containers.count == 1)
    #expect(containers[0].id == "09ac719c3957")
    #expect(containers[0].displayName == "selene-web")   // leading slash stripped
    #expect(containers[0].state == "running")
    #expect(containers[0].created == Date(timeIntervalSince1970: 1_785_000_000))
}

@Test func readsTheStartTimeOfTheCurrentRunFromInspect() throws {
    // A container created weeks ago but restarted yesterday must report
    // yesterday. The list endpoint alone would report the creation date.
    let payload = """
    {"Id":"abc","State":{"Status":"running","StartedAt":"2026-07-26T20:55:13.045630605Z"}}
    """
    let started = try DockerClient.decodeStartedAt(Data(payload.utf8))

    #expect(started == ISO8601DateFormatter().date(from: "2026-07-26T20:55:13Z"))
}

@Test func toleratesTimestampsWithoutAFractionalPart() {
    #expect(DockerClient.parseDockerTimestamp("2026-07-26T20:55:13Z")
            == ISO8601DateFormatter().date(from: "2026-07-26T20:55:13Z"))
}

@Test func rejectsAnUnparsableTimestamp() {
    #expect(DockerClient.parseDockerTimestamp("not a date") == nil)
}

@Test func containerFallsBackToCreationTimeWithoutAStartTime() throws {
    let payload = """
    [{"Id":"abc","Names":["/x"],"Image":"i","Created":1785000000,"State":"running"}]
    """
    let container = try DockerClient.decodeContainers(Data(payload.utf8))[0]

    #expect(container.started == nil)
    #expect(container.runningSince == Date(timeIntervalSince1970: 1_785_000_000))
}

@Test func prefersTheOrbStackSocketWhenSeveralExist() {
    let candidates = DockerClient.socketCandidates(home: "/Users/x")

    #expect(candidates.first == "/Users/x/.orbstack/run/docker.sock")
    #expect(candidates.contains("/var/run/docker.sock"))
}

@Test func everyColimaProfileAndLimaMachineIsLookedAt() {
    // Only Colima's `default` profile used to be, so a second one — the same
    // program, started with `--profile work` — was invisible.
    let candidates = DockerClient.socketCandidates(home: "/Users/x", contents: { folder in
        folder.hasSuffix(".colima") ? ["work", "_lima", "default"]
            : folder.hasSuffix(".lima") ? ["docker"] : []
    })

    #expect(candidates.contains("/Users/x/.colima/default/docker.sock"))
    #expect(candidates.contains("/Users/x/.colima/work/docker.sock"))
    #expect(candidates.contains("/Users/x/.lima/docker/sock/docker.sock"))
    // OrbStack is still asked first, and the symlink most engines leave in
    // /var/run is still last to be believed.
    #expect(candidates.first == "/Users/x/.orbstack/run/docker.sock")
    #expect(candidates.last == "/Users/x/.lima/docker/sock/docker.sock")
}

private let noon = Date(timeIntervalSince1970: 1_785_000_000)
private let orbstack = "/Users/x/.orbstack/run/docker.sock"
private let desktop = "/Users/x/.docker/run/docker.sock"

/// What is on disk, as a test changes it, read from inside `@Sendable` closures.
private final class OnDisk: @unchecked Sendable {
    var sockets: Set<String> = []
    /// Times the candidates were asked for.
    var looks = 0
}

private func makeDiscovery(_ disk: OnDisk, candidates: [String],
                           cooldown: TimeInterval = 30) -> DockerDiscovery {
    DockerDiscovery(
        candidates: { disk.looks += 1; return candidates },
        socketExists: { disk.sockets.contains($0) },
        cooldown: cooldown)
}

@Test func anEngineThatIsNotRunningYetIsFoundOnceItIs() {
    let disk = OnDisk()
    let discovery = makeDiscovery(disk, candidates: [orbstack])

    #expect(discovery.client(now: noon) == nil)

    disk.sockets.insert(orbstack)

    #expect(discovery.client(now: noon)?.socketPath == orbstack)
}

@Test func theEngineIsNotLookedForAgainWhileItKeepsAnswering() {
    let disk = OnDisk()
    disk.sockets = [orbstack]
    let discovery = makeDiscovery(disk, candidates: [orbstack])

    _ = discovery.client(now: noon)
    _ = discovery.client(now: noon)

    #expect(disk.looks == 1)
}

@Test func anEngineThatStoppedAnsweringIsLeftAloneForAWhile() {
    let disk = OnDisk()
    disk.sockets = [orbstack]
    let discovery = makeDiscovery(disk, candidates: [orbstack], cooldown: 30)

    #expect(discovery.client(now: noon) != nil)
    discovery.engineDidNotAnswer(now: noon)

    #expect(discovery.client(now: noon.addingTimeInterval(29)) == nil)
    #expect(disk.looks == 1)   // not even looked for
    #expect(discovery.client(now: noon.addingTimeInterval(31)) != nil)
    #expect(disk.looks == 2)
}

@Test func anEngineThatWasQuitIsReplacedWithoutAWait() {
    // Docker Desktop quit and OrbStack started, which is two sockets.
    let disk = OnDisk()
    disk.sockets = [desktop]
    let discovery = makeDiscovery(disk, candidates: [orbstack, desktop], cooldown: 30)

    #expect(discovery.client(now: noon)?.socketPath == desktop)

    disk.sockets = [orbstack]
    discovery.engineDidNotAnswer(now: noon)

    // No cooldown in between. A socket that is still there belongs to an
    // engine that is stuck; this one is simply gone.
    #expect(discovery.client(now: noon)?.socketPath == orbstack)
    #expect(disk.looks == 2)
}

@Test func errorsAreSaidInWords() {
    // What "Could not stop: " is followed by, on one line of the panel.
    #expect(HTTPError.status(404, #"{"message":"No such container: web"}"#).description
        == "the engine answered 404: No such container: web")
    #expect(HTTPError.status(500, "something went wrong").description == "the engine answered 500.")
    #expect(HTTPError.transport("timed out after 5s").description
        == "could not reach the engine (timed out after 5s)")
    #expect(HTTPError.socketUnavailable.description == "the engine's socket is not there")
}

@Test func liveDaemonListsContainersWhenASocketIsPresent() async throws {
    guard let client = DockerClient.discover() else { return }   // no daemon: nothing to assert
    let containers = try await client.containers()

    #expect(containers.allSatisfy { !$0.id.isEmpty })
    #expect(containers.allSatisfy { !$0.displayName.hasPrefix("/") })
}

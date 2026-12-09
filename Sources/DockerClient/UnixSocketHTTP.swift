import Foundation
import Network

public enum HTTPError: Error, Equatable, CustomStringConvertible {
    case malformedResponse
    case socketUnavailable
    case transport(String)
    case status(Int, String)

    /// A sentence for the panel, where an error gets one line. Without this
    /// the row read `Could not stop: status(404, "{\"message\":…`) — the
    /// answer was on screen and nobody could read it.
    public var description: String {
        switch self {
        case .malformedResponse:
            return "the engine answered in a way that was not understood"
        case .socketUnavailable:
            return "the engine's socket is not there"
        case .transport(let detail):
            return "could not reach the engine (\(detail))"
        case .status(let code, let body):
            // The engine's own words when it sent any: "No such container: web".
            struct Payload: Decodable { let message: String }
            let message = (try? JSONDecoder().decode(Payload.self, from: Data(body.utf8)))?.message
            return message.map { "the engine answered \(code): \($0)" }
                ?? "the engine answered \(code)."
        }
    }
}

public struct HTTPResponse: Sendable {
    public let status: Int
    public let body: Data

    public init(raw: Data) throws {
        let terminator = Data("\r\n\r\n".utf8)
        guard let range = raw.range(of: terminator) else { throw HTTPError.malformedResponse }
        let head = String(decoding: raw[..<range.lowerBound], as: UTF8.self)
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let statusLine = lines.first,
              statusLine.hasPrefix("HTTP/"),
              let code = Int(statusLine.split(separator: " ").dropFirst().first.map(String.init) ?? "")
        else { throw HTTPError.malformedResponse }

        self.status = code

        let headers = lines.dropFirst().map { $0.lowercased().replacingOccurrences(of: " ", with: "") }

        // The Docker daemon chunks its responses even when asked to close the
        // connection, so the framing has to be undone before the body is JSON.
        let isChunked = headers.contains { $0 == "transfer-encoding:chunked" }
        let payload = Data(raw[range.upperBound...])
        let body = isChunked ? try HTTPResponse.dechunk(payload) : payload

        // What arrived is what was announced. An engine that dies mid-answer
        // leaves a short body, and a short body is not an answer to anything —
        // least of all one to hand to a decoder and hope.
        let announced = headers.first { $0.hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst("content-length:".count)) }
        if let announced, body.count != announced { throw HTTPError.malformedResponse }
        self.body = body
    }

    /// Undoes `<hex length>\r\n<bytes>\r\n` framing, ending at a zero-length chunk.
    static func dechunk(_ data: Data) throws -> Data {
        var result = Data()
        var cursor = data.startIndex
        let separator = Data("\r\n".utf8)

        while cursor < data.endIndex {
            guard let lineEnd = data[cursor...].range(of: separator) else { throw HTTPError.malformedResponse }
            // A chunk header may carry extensions after a semicolon; the size is the first field.
            let header = String(decoding: data[cursor..<lineEnd.lowerBound], as: UTF8.self)
            let sizeField = header.split(separator: ";").first.map(String.init) ?? header
            guard let size = Int(sizeField.trimmingCharacters(in: .whitespaces), radix: 16) else {
                throw HTTPError.malformedResponse
            }
            if size == 0 { break }

            let chunkStart = lineEnd.upperBound
            guard let chunkEnd = data.index(chunkStart, offsetBy: size, limitedBy: data.endIndex) else {
                throw HTTPError.malformedResponse
            }
            result.append(data[chunkStart..<chunkEnd])
            // Skip the CRLF that terminates the chunk body.
            cursor = data.index(chunkEnd, offsetBy: 2, limitedBy: data.endIndex) ?? data.endIndex
        }
        return result
    }
}

/// Minimal HTTP/1.1 over a unix domain socket. One request per connection,
/// always with `Connection: close`, so the body is simply everything received
/// before the peer hangs up.
public struct UnixSocketHTTP: Sendable {
    public let socketPath: String

    public init(socketPath: String) { self.socketPath = socketPath }

    public func send(method: String, path: String, timeout: TimeInterval = 10) async throws -> HTTPResponse {
        let request = """
        \(method) \(path) HTTP/1.1\r
        Host: localhost\r
        Accept: application/json\r
        Connection: close\r
        \r

        """
        let raw = try await exchange(Data(request.utf8), timeout: timeout)
        return try HTTPResponse(raw: raw)
    }

    private func exchange(_ request: Data, timeout: TimeInterval) async throws -> Data {
        let connection = NWConnection(to: .unix(path: socketPath), using: .tcp)
        let collector = ResponseCollector()

        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { continuation in
                    let resumed = ResumeGate()
                    connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            resumed.markReady()
                            connection.send(content: request, completion: .contentProcessed { error in
                                if let error, resumed.claim() {
                                    continuation.resume(throwing: HTTPError.transport("\(error)"))
                                }
                            })
                            Self.receive(on: connection, into: collector,
                                         gate: resumed, continuation: continuation)
                        case .failed(let error), .waiting(let error):
                            // Before the connection is made, waiting and failing
                            // say the same thing: nobody is listening. A unix
                            // socket has an engine behind it or it does not — no
                            // route changes and no interface comes up — so there
                            // is nothing to wait for. This is the state a
                            // connection sits in when the socket file was left
                            // behind by an engine that crashed, or the engine
                            // was quit between two samples, and it used to be
                            // ignored until the timeout answered instead: ten
                            // seconds of every sample.
                            guard !resumed.wasReady else { return }
                            if resumed.claim() {
                                continuation.resume(throwing: HTTPError.transport(Self.complaint(error)))
                            }
                        case .cancelled:
                            if resumed.claim() { continuation.resume(throwing: HTTPError.transport("cancelled")) }
                        default:
                            break
                        }
                    }
                    connection.start(queue: .global(qos: .userInitiated))
                }
            }
            group.addTask {
                try await Task.sleep(for: .seconds(timeout))
                throw HTTPError.transport("timed out after \(Int(timeout))s")
            }
            defer { group.cancelAll(); connection.cancel() }
            guard let first = try await group.next() else { throw HTTPError.transport("no result") }
            return first
        }
    }

    /// Everything until the engine hangs up, which is how every answer here
    /// ends.
    ///
    /// Once the connection is made, the network stack reports the hang-up
    /// twice: as a change of state, and as this — the end of what is being
    /// read. Which of the two is dealt with first is not settled, so only this
    /// one settles anything. The state used to be able to as well, and against
    /// an engine that answers at once it lost a race it should never have run:
    /// three runs of forty requests, and seventeen, twenty-four and twenty-nine
    /// of them failed with "Network is down" while the whole of each response
    /// sat waiting to be read.
    private static func receive(on connection: NWConnection, into collector: ResponseCollector,
                                gate: ResumeGate, continuation: CheckedContinuation<Data, Error>) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { chunk, _, isComplete, error in
            if let chunk { collector.append(chunk) }
            if let error {
                // After the engine has said its piece, the hang-up can arrive
                // as a failure. What was said is handed on, and whether it is
                // whole is checked when it is read. Nothing having been said,
                // it is a failure and nothing else.
                if gate.claim() {
                    let collected = collector.data
                    if collected.isEmpty {
                        continuation.resume(throwing: HTTPError.transport(Self.complaint(error)))
                    } else {
                        continuation.resume(returning: collected)
                    }
                }
                return
            }
            if isComplete {
                if gate.claim() { continuation.resume(returning: collector.data) }
                return
            }
            receive(on: connection, into: collector, gate: gate, continuation: continuation)
        }
    }

    /// What went wrong with a connection, in words: "Connection refused"
    /// rather than `POSIXErrorCode(rawValue: 61)`.
    private static func complaint(_ error: NWError) -> String {
        if case .posix(let code) = error { return String(cString: strerror(code.rawValue)) }
        return "\(error)"
    }
}

/// A continuation may only be resumed once; Network.framework can report a
/// failure and a completion for the same connection.
private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    private var ready = false
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if used { return false }
        used = true
        return true
    }

    /// The connection was made.
    func markReady() {
        lock.lock(); ready = true; lock.unlock()
    }

    var wasReady: Bool {
        lock.lock(); defer { lock.unlock() }
        return ready
    }
}

private final class ResponseCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()
    var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
    func append(_ chunk: Data) { lock.lock(); buffer.append(chunk); lock.unlock() }
}

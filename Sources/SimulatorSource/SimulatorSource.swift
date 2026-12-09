import Foundation

public struct BootedSimulator: Sendable, Equatable {
    public let udid: String
    public let name: String
    public let runtime: String

    public init(udid: String, name: String, runtime: String) {
        self.udid = udid
        self.name = name
        self.runtime = runtime
    }
}

public enum SimulatorError: Error, Equatable, CustomStringConvertible {
    /// There is no simctl to run. It comes with Xcode, not with the Command
    /// Line Tools.
    case simctlMissing
    /// It ran, and it said no.
    case simctlFailed(status: Int32, message: String?)

    public var description: String {
        switch self {
        case .simctlMissing:
            return "simctl is not on this Mac. It comes with Xcode, which is not installed."
        case .simctlFailed(let status, let message):
            // Its own words first: "Unable to shutdown device in current state"
            // says more than any status number.
            if let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return "simctl said: \(message)"
            }
            if status > 128 && status < 160 { return "simctl was killed by signal \(status - 128)." }
            return "simctl exited with status \(status)."
        }
    }
}

public protocol SimulatorControl: Sendable {
    func booted() async throws -> [BootedSimulator]
    func shutdown(udid: String) async throws
    func boot(udid: String) async throws
}

/// Where `simctl` is, which is not always where `xcrun` looks.
///
/// `simctl` ships with Xcode and not with the Command Line Tools, and `xcrun`
/// searches only whichever of the two is selected. On a Mac with Xcode installed
/// and the Command Line Tools selected, `xcrun simctl` stops with "unable to
/// find utility" — and every simulator on the machine is invisible to this app,
/// which is what happened on the Mac this is written on, for as long as it was
/// in that state. So the tool is looked for directly.
public enum SimctlLocator {
    public struct Located: Sendable, Equatable {
        public let executable: String
        public let developerDirectory: String

        public init(executable: String, developerDirectory: String) {
            self.executable = executable
            self.developerDirectory = developerDirectory
        }
    }

    /// The first directory that has the tool: the one the environment names,
    /// then the selected one, then the newest Xcode installed.
    public static func locate(environment: [String: String], selected: String?,
                              xcodes: [String], isExecutable: (String) -> Bool) -> Located? {
        var directories: [String] = []
        if let named = environment["DEVELOPER_DIR"], !named.isEmpty { directories.append(named) }
        if let selected, !selected.isEmpty { directories.append(selected) }
        directories.append(contentsOf: xcodes.map { "\($0)/Contents/Developer" })

        return directories.uniqued().first { isExecutable("\($0)/usr/bin/simctl") }
            .map { Located(executable: "\($0)/usr/bin/simctl", developerDirectory: $0) }
    }

    /// Asks the machine.
    public static func live(fileManager: FileManager = .default) -> Located? {
        locate(environment: ProcessInfo.processInfo.environment,
               selected: selectedDeveloperDirectory(),
               xcodes: installedXcodes(fileManager: fileManager),
               isExecutable: { fileManager.isExecutableFile(atPath: $0) })
    }

    /// What `xcode-select` points at, which says nothing about whether it holds
    /// the tool.
    static func selectedDeveloperDirectory() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        process.arguments = ["-p"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let path = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
    }

    /// Every Xcode in either Applications folder, newest first.
    static func installedXcodes(fileManager: FileManager = .default,
                                home: String = NSHomeDirectory()) -> [String] {
        let installed = ["/Applications", "\(home)/Applications"].flatMap { folder -> [String] in
            let entries = (try? fileManager.contentsOfDirectory(atPath: folder)) ?? []
            return entries.filter { $0.hasPrefix("Xcode") && $0.hasSuffix(".app") }
                .map { "\(folder)/\($0)" }
        }
        return newestFirst(installed) { version(ofXcode: $0, fileManager: fileManager) }
    }

    /// With two installed it is the newer one that has the newer runtimes, and
    /// versions sort as versions: 27.10 is newer than 27.2.
    static func newestFirst(_ apps: [String], version: (String) -> [Int]) -> [String] {
        var ranked: [(app: String, version: [Int])] = []
        for app in apps { ranked.append((app: app, version: version(app))) }
        ranked.sort { lhs, rhs in
            if lhs.version != rhs.version {
                return rhs.version.lexicographicallyPrecedes(lhs.version)
            }
            return lhs.app < rhs.app
        }
        return ranked.map(\.app)
    }

    /// "27.10" as [27, 10], to be compared as numbers and not as text.
    static func version(ofXcode app: String, fileManager: FileManager = .default) -> [Int] {
        let plist = "\(app)/Contents/Info.plist"
        guard fileManager.fileExists(atPath: plist),
              let data = fileManager.contents(atPath: plist),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = info["CFBundleShortVersionString"] as? String
        else { return [] }
        return version.split(separator: ".").map { Int($0) ?? 0 }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}

/// simctl is the only supported interface to CoreSimulator, so this is the one
/// place the app shells out.
public struct SimctlSource: SimulatorControl {
    private let locate: @Sendable () -> SimctlLocator.Located?

    /// `simctl` wherever it turns out to live.
    public init() {
        self.locate = { SimctlLocator.live() }
    }

    /// For tests, which know exactly where theirs is.
    public init(locating: @escaping @Sendable () -> SimctlLocator.Located?) {
        self.locate = locating
    }

    public func booted() async throws -> [BootedSimulator] {
        do {
            return try Self.decodeBooted(try run(["list", "devices", "booted", "-j"]))
        } catch SimulatorError.simctlMissing {
            return []   // no Xcode on the machine: nothing to ask
        }
    }

    public func shutdown(udid: String) async throws {
        _ = try run(["shutdown", udid])
    }

    /// Boots a device again, so shutting one down can be taken back.
    public func boot(udid: String) async throws {
        _ = try run(["boot", udid])
    }

    static func decodeBooted(_ data: Data) throws -> [BootedSimulator] {
        struct Payload: Decodable {
            struct Device: Decodable { let udid: String; let name: String; let state: String }
            let devices: [String: [Device]]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        return payload.devices.flatMap { runtime, devices in
            devices
                .filter { $0.state == "Booted" }
                .map { BootedSimulator(udid: $0.udid, name: $0.name,
                                       runtime: Self.friendlyRuntime(runtime)) }
        }
    }

    /// "com.apple.CoreSimulator.SimRuntime.iOS-26-5" -> "iOS 26.5"
    ///
    /// A runtime built for one kind of device carries the hardware after the
    /// version, as "iOS-27-2-iPhone19-4" — which simctl itself lists as
    /// "iOS 27.2" — so the name ends with the last number of the version.
    static func friendlyRuntime(_ identifier: String) -> String {
        let tail = identifier.split(separator: ".").last.map(String.init) ?? identifier
        let parts = tail.split(separator: "-").map(String.init)
        guard parts.count >= 2 else { return tail }
        let version = parts.dropFirst().prefix { UInt64($0) != nil }
        guard !version.isEmpty else { return parts[0] }
        return parts[0] + " " + version.joined(separator: ".")
    }

    /// Runs the tool and insists that it worked. Its exit status used to be
    /// ignored, which made a failing shutdown indistinguishable from a
    /// successful one — the row went away and the simulator stayed up.
    private func run(_ arguments: [String]) throws -> Data {
        guard let located = locate() else { throw SimulatorError.simctlMissing }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: located.executable)
        process.arguments = arguments
        // Told which developer directory it came from, the way `xcrun` would
        // have told it, in case it goes looking for anything next door.
        var environment = ProcessInfo.processInfo.environment
        environment["DEVELOPER_DIR"] = located.developerDirectory
        process.environment = environment
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let complaint = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw SimulatorError.simctlFailed(
                status: process.terminationStatus,
                message: String(decoding: complaint, as: UTF8.self)
                    .split(separator: "\n").first.map(String.init))
        }
        return data
    }
}

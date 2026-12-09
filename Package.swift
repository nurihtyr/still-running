// swift-tools-version: 6.0
import Foundation
import PackageDescription

/// The version of the macOS SDK being built with, as `xcrun` reports it.
///
/// It goes where the linker records which SDK a binary was built with, which
/// is what macOS reads to decide whether an app was built for its current
/// design. Left alone, the record says 14.0: SwiftPM links an executable with
/// its deployment target in the SDK's place, however new the toolchain is. On
/// macOS 27.2 that made an app built with the 27.2 SDK one the system kept in
/// the look of macOS 14, switches, menus and window bars included.
///
/// The system's own xcrun, by path: Homebrew puts a shim of the same name
/// first on PATH, and the shim throws DEVELOPER_DIR away.
func sdkVersion() -> String? {
    let ask = Process()
    ask.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    ask.arguments = ["--sdk", "macosx", "--show-sdk-version"]
    let answer = Pipe()
    ask.standardOutput = answer
    ask.standardError = FileHandle.nullDevice
    do { try ask.run() } catch { return nil }
    let said = answer.fileHandleForReading.readDataToEndOfFile()
    ask.waitUntilExit()
    guard let version = String(data: said, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
    // A toolchain that would not say is not argued with. The build goes on,
    // and the app keeps the look it had; scripts/linked-sdk.sh is what says so
    // rather than this being noticed by nobody.
    guard ask.terminationStatus == 0, version.first?.isNumber == true else { return nil }
    return version
}

/// The lowest macOS this package runs on, as a linker writes it. It is the
/// same number as in `platforms` below, written twice because a platform
/// version is not a number the manifest can read back.
private let deploymentTarget = "14.0"

var linking: [LinkerSetting] = []
if let sdk = sdkVersion() {
    // Unsafe by name only: it is unsafe for a package other packages depend
    // on, and nothing depends on an app.
    linking.append(.unsafeFlags(["-Xlinker", "-platform_version",
                                 "-Xlinker", "macos", "-Xlinker", deploymentTarget, "-Xlinker", sdk]))
}

let package = Package(
    name: "StillRunning",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "StillRunning", targets: ["StillRunning"])
    ],
    targets: [
        .target(name: "ProcessKit"),
        .target(name: "DockerClient"),
        .target(name: "SimulatorSource"),
        .target(name: "Detectors", dependencies: ["ProcessKit"]),
        .target(name: "Actions", dependencies: ["Detectors", "DockerClient", "SimulatorSource"]),
        .target(name: "StillRunningCore", dependencies: ["Actions", "ProcessKit", "DockerClient", "SimulatorSource"]),
        // Info.plist and the icon are consumed by scripts/bundle.sh, not by
        // SwiftPM: they belong to the .app, and SwiftPM does not build one.
        .executableTarget(name: "StillRunning", dependencies: ["StillRunningCore"],
                          exclude: ["Info.plist", "AppIcon.icns"],
                          linkerSettings: linking),
        .testTarget(name: "ProcessKitTests", dependencies: ["ProcessKit"]),
        .testTarget(name: "DockerClientTests", dependencies: ["DockerClient"]),
        .testTarget(name: "SimulatorSourceTests", dependencies: ["SimulatorSource"]),
        .testTarget(name: "DetectorsTests", dependencies: ["Detectors"]),
        .testTarget(name: "ActionsTests", dependencies: ["Actions"]),
        .testTarget(name: "StillRunningCoreTests", dependencies: ["StillRunningCore"]),
    ]
)

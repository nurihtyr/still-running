import Testing
import Foundation
@testable import SimulatorSource

@Test func parsesBootedDevicesFromSimctlJSON() throws {
    let payload = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-26-5":[
        {"udid":"A1B2","name":"iPhone 17 Pro","state":"Booted","isAvailable":true}],
      "com.apple.CoreSimulator.SimRuntime.iOS-18-0":[]
    }}
    """
    let devices = try SimctlSource.decodeBooted(Data(payload.utf8))

    #expect(devices.count == 1)
    #expect(devices[0].udid == "A1B2")
    #expect(devices[0].name == "iPhone 17 Pro")
    #expect(devices[0].runtime == "iOS 26.5")
}

@Test func namesARuntimeBuiltForOneKindOfDeviceByItsVersion() throws {
    // What Xcode 27.2 reports for a booted iPhone Duo: the identifier carries
    // the hardware and the name does not. The row read "iOS 27.2.iPhone19.4".
    let payload = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4":[
      {"udid":"A1B2","name":"iPhone Duo","state":"Booted","isAvailable":true}]}}
    """
    #expect(try SimctlSource.decodeBooted(Data(payload.utf8))[0].runtime == "iOS 27.2")

    #expect(SimctlSource.friendlyRuntime("com.apple.CoreSimulator.SimRuntime.watchOS-27-2") == "watchOS 27.2")
    #expect(SimctlSource.friendlyRuntime("com.apple.CoreSimulator.SimRuntime.iOS-18-0") == "iOS 18.0")
}

@Test func ignoresDevicesThatAreNotBooted() throws {
    let payload = """
    {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[
      {"udid":"A1B2","name":"iPhone 17 Pro","state":"Shutdown","isAvailable":true}]}}
    """

    #expect(try SimctlSource.decodeBooted(Data(payload.utf8)).isEmpty)
}

// MARK: Where simctl is

private let commandLineTools = "/Library/Developer/CommandLineTools"
private let xcode = "/Applications/Xcode.app/Contents/Developer"
private func hasSimctl(in directories: String...) -> (String) -> Bool {
    let withTheTool = Set(directories.map { "\($0)/usr/bin/simctl" })
    return { withTheTool.contains($0) }
}

/// The state the Mac this is written on was in: Xcode installed, the Command
/// Line Tools selected. `xcrun simctl` stops with "unable to find utility"
/// there, and through `xcrun` alone a booted simulator never appeared.
@Test func simctlIsFoundInXcodeWhileTheCommandLineToolsAreSelected() {
    let located = SimctlLocator.locate(
        environment: [:], selected: commandLineTools, xcodes: ["/Applications/Xcode.app"],
        isExecutable: hasSimctl(in: xcode))

    #expect(located == SimctlLocator.Located(
        executable: "\(xcode)/usr/bin/simctl", developerDirectory: xcode))
}

@Test func theDirectoryTheEnvironmentNamesIsAskedFirst() {
    let named = "/Volumes/External/Xcode.app/Contents/Developer"
    let located = SimctlLocator.locate(
        environment: ["DEVELOPER_DIR": named], selected: commandLineTools,
        xcodes: ["/Applications/Xcode.app"],
        isExecutable: hasSimctl(in: named, xcode))

    #expect(located?.developerDirectory == named)
}

@Test func anXcodeThatIsSelectedIsTheOneUsed() {
    // Not a newer one that happens to be installed beside it.
    let selected = "/Applications/Xcode-26.app/Contents/Developer"
    let located = SimctlLocator.locate(
        environment: [:], selected: selected,
        xcodes: ["/Applications/Xcode-27.app", "/Applications/Xcode-26.app"],
        isExecutable: hasSimctl(in: selected, "/Applications/Xcode-27.app/Contents/Developer"))

    #expect(located?.developerDirectory == selected)
}

@Test func nothingIsLocatedWhenNoDirectoryHasTheTool() {
    let located = SimctlLocator.locate(
        environment: ["DEVELOPER_DIR": ""], selected: commandLineTools, xcodes: [],
        isExecutable: hasSimctl(in: xcode))

    #expect(located == nil)
}

@Test func theNewestXcodeIsAskedFirst() {
    let versions = ["/Applications/Xcode-16.app": [16, 0],
                    "/Applications/Xcode.app": [27, 2],
                    "/Applications/Xcode-beta.app": [27, 10],
                    "/Applications/Xcode-broken.app": []]

    #expect(SimctlLocator.newestFirst(Array(versions.keys), version: { versions[$0] ?? [] })
        == ["/Applications/Xcode-beta.app", "/Applications/Xcode.app",
            "/Applications/Xcode-16.app", "/Applications/Xcode-broken.app"])
}

@Test func aRealXcodeVersionIsReadFromItsPlist() {
    // Lives on the machine rather than in a fixture: the format is Apple's,
    // and the point is reading theirs. Nowhere to prove it without an Xcode.
    guard SimctlLocator.installedXcodes().contains("/Applications/Xcode.app") else { return }

    #expect(SimctlLocator.version(ofXcode: "/Applications/Xcode.app").count >= 2)
}

// MARK: Running it

/// A stand-in for simctl: a shell script that answers however a test needs.
private func fakeSimctl(_ body: String) throws -> SimctlLocator.Located {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("still-running-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let executable = directory.appendingPathComponent("simctl")
    try "#!/bin/sh\n\(body)\n".write(to: executable, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
    return SimctlLocator.Located(executable: executable.path, developerDirectory: directory.path)
}

@Test func aMachineWithoutTheToolHasNoDevicesToList() async throws {
    let source = SimctlSource(locating: { nil })

    #expect(try await source.booted().isEmpty)
}

@Test func aMachineWithoutTheToolCannotShutOneDownEither() async {
    let source = SimctlSource(locating: { nil })

    await #expect(throws: SimulatorError.simctlMissing) {
        try await source.shutdown(udid: "A1B2")
    }
}

/// The exit status used to go unread. A shutdown that failed was reported as
/// one that worked: the row went away, and the simulator stayed up.
@Test func aToolThatRefusesIsAnErrorAndNotASuccess() async throws {
    let located = try fakeSimctl(
        #"echo "Unable to shutdown device in current state: Booted" >&2; exit 149"#)
    let source = SimctlSource(locating: { located })
    defer { try? FileManager.default.removeItem(atPath: located.developerDirectory) }

    await #expect(throws: SimulatorError.simctlFailed(
        status: 149, message: "Unable to shutdown device in current state: Booted")) {
        try await source.shutdown(udid: "A1B2")
    }
}

@Test func theToolIsToldWhereItCameFrom() async throws {
    // `xcrun` sets this for what it runs. The tool is being run directly
    // instead, so it is said here — and this is the proof it arrives.
    let located = try fakeSimctl(#"""
        printf '{"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-5":[{"udid":"%s","name":"iPhone 17 Pro","state":"Booted"}]}}' "$DEVELOPER_DIR"
        """#)
    let source = SimctlSource(locating: { located })
    defer { try? FileManager.default.removeItem(atPath: located.developerDirectory) }

    #expect(try await source.booted().map(\.udid) == [located.developerDirectory])
}

@Test func failuresAreSaidInWords() {
    #expect(SimulatorError.simctlMissing.description.contains("Xcode"))
    #expect(SimulatorError.simctlFailed(status: 1, message: "No devices are booted.").description
        == "simctl said: No devices are booted.")
    #expect(SimulatorError.simctlFailed(status: 143, message: nil).description
        == "simctl was killed by signal 15.")
    #expect(SimulatorError.simctlFailed(status: 2, message: "\n").description
        == "simctl exited with status 2.")
}

@Test func liveSimctlIsFoundOnThisMachineHoweverXcodeIsSelected() async throws {
    // On the Mac this is written on the Command Line Tools are selected, which
    // is the whole reason the locator exists.
    guard SimctlLocator.live() != nil else { return }   // no Xcode: nothing to prove
    let devices = try await SimctlSource().booted()

    #expect(devices.allSatisfy { !$0.udid.isEmpty })
}

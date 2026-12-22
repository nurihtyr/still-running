import SwiftUI
import AppKit
import Detectors
import StillRunningCore

struct PanelView: View {
    @Bindable var store: Store
    @State private var confirmingStopAll = false
    @State private var stopAllResetTask: Task<Void, Never>?

    private var grouped: [(section: String, findings: [Finding])] {
        Dictionary(grouping: store.findings) { Theme.section(for: $0.kind) }
            .sorted { a, b in
                let order = Theme.sectionOrder
                return (order.firstIndex(of: a.key) ?? 99) < (order.firstIndex(of: b.key) ?? 99)
            }
            .map { ($0.key, $0.value.sorted { $0.age > $1.age }) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            if store.findings.isEmpty {
                emptyState
            } else {
                content
                // One row carries its own button. "Stop all 1" underneath it
                // was a second, larger way to do the same thing.
                if store.findings.count > 1 { stopAll }
            }

            undoStrip
            AwakeSection(holders: store.keepingAwake)
            AlsoHotSection(processes: store.alsoHot)
            updateStrip

            Divider()
            footer
        }
        .frame(width: Theme.panelWidth)
        .onAppear { store.setPanelOpen(true) }
        .onDisappear {
            stopAllResetTask?.cancel()
            stopAllResetTask = nil
            confirmingStopAll = false
            store.setPanelOpen(false)
        }
        .animation(.smooth(duration: 0.25), value: store.findings.map(\.identity))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(headline)
                    .font(.system(size: 15, weight: .semibold))
                Text(subhead)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            thermalBadge
        }
        .padding(.horizontal, 14)
        .padding(.top, 13)
        .padding(.bottom, 11)
    }

    /// macOS reports how hard it is being pushed rather than a temperature in
    /// degrees; this is the reading it acts on when it spins the fans.
    @ViewBuilder private var thermalBadge: some View {
        if store.thermal.isWorthShowing {
            HStack(spacing: 4) {
                Image(systemName: store.thermal.symbol)
                Text(store.thermal.label)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(thermalColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(thermalColor.opacity(0.14), in: Capsule())
            .help("How hard macOS says the machine is being pushed right now.")
        }
    }

    private var thermalColor: Color {
        switch store.thermal {
        case .nominal: .secondary
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }

    private var headline: String {
        store.findings.isEmpty ? "Nothing left over" : "\(store.findings.count) still running"
    }

    private var subhead: String {
        if store.findings.isEmpty {
            // Someone who opened this because the machine never slept should be
            // answered in the first line they read, not the last.
            if !store.keepingAwake.isEmpty {
                return store.keepingAwake.count == 1
                    ? "\(store.keepingAwake[0].name) is keeping this Mac awake."
                    : "\(store.keepingAwake.count) things are keeping this Mac awake."
            }
            return "Everything alive was started recently or is doing work."
        }
        let memory = store.findings.reduce(UInt64(0)) { $0 + $1.memoryBytes }
        // "Up to", because it is a ceiling: a row's figure is what its
        // processes are charged, and memory two of them share is charged to
        // both. A booted simulator runs two hundred processes.
        let held = memory > 0 ? "up to \(Formatting.memory(memory)) held · " : ""
        return held + "stopping is reversible, nothing is deleted"
    }

    private var emptyState: some View {
        EmptyView()
    }

    /// Up to six rows are laid out plainly. Beyond that they scroll at a fixed
    /// height: a menu bar window sizes itself to its content and a ScrollView
    /// has no intrinsic height, so an unbounded one collapses to nothing.
    private static let rowsBeforeScrolling = 6
    private static let scrollHeight: CGFloat = 420

    @ViewBuilder private var content: some View {
        if store.findings.count <= Self.rowsBeforeScrolling {
            sections
        } else {
            ScrollView { sections }
                .frame(height: Self.scrollHeight)
        }
    }

    private var sections: some View {
        CardStack {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(grouped, id: \.section) { group in
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Text(group.section.uppercased())
                                .font(.eyebrow)
                                .tracking(0.8)
                            Text("\(group.findings.count)")
                                .font(.eyebrow)
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)

                        VStack(spacing: 0) {
                            ForEach(group.findings) { finding in
                                FindingRow(finding: finding, store: store)
                                if finding.identity != group.findings.last?.identity {
                                    Divider().padding(.leading, 46)
                                }
                            }
                        }
                        .card()
                        .padding(.horizontal, 8)
                    }
                }
            }
        }
        .padding(.bottom, 4)
    }

    /// Bulk stopping asks first, and asks in place. A confirmation dialog
    /// presented from a menu bar window dies with the window the moment focus
    /// moves, so the button becomes the question and waits for a second press.
    private var stopAll: some View {
        VStack(spacing: 6) {
            Button {
                if confirmingStopAll {
                    stopAllResetTask?.cancel()
                    stopAllResetTask = nil
                    confirmingStopAll = false
                    Task { await store.stopAll() }
                } else {
                    stopAllResetTask?.cancel()
                    confirmingStopAll = true
                    stopAllResetTask = Task {
                        try? await Task.sleep(for: .seconds(5))
                        guard !Task.isCancelled else { return }
                        confirmingStopAll = false
                    }
                }
            } label: {
                Text(stopAllLabel).frame(maxWidth: .infinity)
            }
            .prominentButton()
            .controlSize(.large)
            .tint(confirmingStopAll ? .orange : .accentColor)
            .disabled(!store.inFlight.isEmpty)

            if confirmingStopAll {
                Text(stopAllConsequence)
                    .font(.rowDetail)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 4)
    }

    private var stopAllLabel: String {
        if !store.inFlight.isEmpty { return "Stopping \(store.inFlight.count)…" }
        return confirmingStopAll
            ? "Yes, stop all \(store.findings.count)"
            : "Stop all \(store.findings.count)"
    }

    private var stopAllConsequence: String {
        let counts = Dictionary(grouping: store.findings, by: \.kind).mapValues(\.count)
        let parts = counts
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { kind, count in "\(count) \(kind.label.lowercased())\(count == 1 ? "" : "s")" }
        return parts.joined(separator: ", ") + " will be stopped."
    }

    /// Stopped containers and simulators linger here for a moment so a wrong
    /// click can be taken back. Processes never appear: they cannot be started
    /// again as the same thing, so they get a countdown before the signal.
    @ViewBuilder private var undoStrip: some View {
        if !store.undoable.isEmpty {
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("JUST STOPPED")
                    .font(.eyebrow)
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                ForEach(store.undoable) { stopped in
                    HStack(spacing: 8) {
                        Image(systemName: Theme.icon(for: stopped.finding.kind))
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.tint(for: stopped.finding.kind))
                        Text(stopped.finding.title)
                            .font(.rowDetail)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Start again") { Task { await store.undo(stopped) } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button {
                            store.dismissUndo(stopped)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.tertiary)
                        .help("Dismiss")
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    /// Only ever appears when there is genuinely a newer release. An update
    /// runs the same pull and installer the README documents, in a Terminal
    /// window you can watch.
    @ViewBuilder private var updateStrip: some View {
        if case .available(let found) = store.update {
            Divider()
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Version \(found.version.description) is out")
                        .font(.system(size: 12, weight: .medium))
                    Text("Opens a Terminal window and builds it")
                        .font(.rowDetail)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Update") { store.installUpdate() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let error = store.lastError {
                Text(error)
                    .font(.rowDetail)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else {
                // The time of the last check, not a second hand. A number that
                // climbs forever draws the eye to the one thing on the panel
                // that never means anything.
                Text(checkedLabel)
                    .font(.rowDetail)
                    .foregroundStyle(checkedTint)
            }
            Spacer(minLength: 0)
            // Fixed frames, and no spinning: a sample takes about a tenth of a
            // second, so an animation only ever got interrupted — leaving the
            // glyph at a random angle and nudging its neighbours as its bounding
            // box changed. The footer text already says "Checking…".
            // A symbol alone is named after its shape — the gear was read as
            // "Gear Shape" — so each of the three says what it does.
            HStack(spacing: 6) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 16, height: 16)
                        .opacity(store.isRefreshing ? 0.4 : 1)
                }
                .disabled(store.isRefreshing)
                .help("Check again")
                .accessibilityLabel("Check again")
                Button {
                    // This panel has done its job once Settings is up, and it no
                    // longer gets out of the way by itself: it used to close when
                    // opening Settings activated the app, and Settings deliberately
                    // no longer does that. So it is dismissed here, after its
                    // position has been noted — that is where Settings goes.
                    let menuBar = WindowBehaviour.menuBarPanel(
                        among: NSApp.windows, excluding: WindowBehaviour.settingsIdentifier)
                    let anchor = menuBar?.frame
                    menuBar?.orderOut(nil)
                    SettingsPanel.shared.show(store: store, anchor: anchor)
                } label: {
                    Image(systemName: "gearshape")
                        .frame(width: 16, height: 16)
                }
                .help("Settings")
                .accessibilityLabel("Settings")
                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .frame(width: 16, height: 16)
                }
                .help("Quit Still Running")
                .accessibilityLabel("Quit Still Running")
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .footerControls()
        }
        .buttonStyle(.borderless)
        .font(.system(size: 12))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    /// The version, not a second hand. A number that climbs forever draws the
    /// eye to the one thing on the panel that never means anything; which
    /// version you are on is worth the same space.
    private var checkedLabel: String {
        if store.isRefreshing { return "Checking…" }
        switch store.update {
        case .available(let found): return "Version \(found.version) is ready to install"
        case .upToDate: return "Up to date · \(Store.version)"
        case .unknown:
            guard let checked = store.lastSampledAt else { return "Checking…" }
            return "Checked at " + checked.formatted(date: .omitted, time: .shortened)
        }
    }

    private var checkedTint: AnyShapeStyle {
        if case .available = store.update, !store.isRefreshing { return AnyShapeStyle(.blue) }
        return AnyShapeStyle(.tertiary)
    }
}

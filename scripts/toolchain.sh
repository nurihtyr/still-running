#!/usr/bin/env bash
# Finds a developer directory that can build this app.
#
# Since the macOS 27 SDK, SwiftUI's `@State` is a macro, and the plugin that
# implements it ships with Xcode and not with the Command Line Tools. So a
# machine can have a Swift toolchain that builds almost everything and not
# this. The selection is left alone — `xcode-select` belongs to the machine,
# not to one build — and DEVELOPER_DIR is pointed at a directory that works
# for the length of the build instead.
#
# Two ways in, because there are two callers. Sourced, by bundle.sh and
# install.sh, it provides `sr_developer_dir`, which sets SR_DEVELOPER_DIR and
# returns 1 when there is none. Run directly, by the Homebrew formula, it
# prints the path itself — and says why on stderr when there is not one.

# The smallest program that separates the two toolchains: one `@State`.
SR_PROBE='import SwiftUI
struct Probe: View {
    @State private var count = 0
    var body: some View { Text("\(count)") }
}'

# Why the last directory that was asked said no: first line of its errors.
SR_PROBE_FAILURE=""

# Extra flags for the compiler in the probe. Whatever sets these has to pass
# the same ones to the build that follows, so that the probe asks the compiler
# the question the build will. Homebrew is the one that needs it: its sandbox
# is already around the build, and the compiler puts a sandbox of its own
# around the macro plugins it runs — which macOS allows once per process, not
# twice. In there, `-disable-sandbox` on both.
SR_SWIFTC_FLAGS="${SR_SWIFTC_FLAGS:-}"

# True when the Swift under a directory can type-check the probe. Nothing is
# inferred from the directory's name or its version number: it is asked, and
# taken at its word, so a Command Line Tools release that starts shipping the
# plugin is picked up without anyone editing this file.
sr_developer_dir_builds() {
    local dir="$1" work code=0
    [ -d "$dir" ] || return 1
    work="$(mktemp -d "${TMPDIR:-/tmp}/still-running-probe.XXXXXX")" || return 1
    printf '%s\n' "$SR_PROBE" > "$work/probe.swift"
    # The deployment target the package builds for. The system's own xcrun by
    # path: Homebrew puts a shim of the same name first on PATH, and the shim
    # throws DEVELOPER_DIR away.
    # shellcheck disable=SC2086
    DEVELOPER_DIR="$dir" /usr/bin/xcrun --sdk macosx swiftc -typecheck \
        -target "$(uname -m)-apple-macos14.0" $SR_SWIFTC_FLAGS \
        "$work/probe.swift" > "$work/log" 2>&1 || code=$?
    SR_PROBE_FAILURE="$(grep -m1 'error:' "$work/log" || true)"
    rm -rf "$work"
    return "$code"
}

# Every Xcode in either Applications folder, newest first: with two installed
# it is the newer one that carries the newer SDK.
sr_installed_xcodes() {
    local app version
    for app in /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app; do
        [ -d "$app" ] || continue
        version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
                   "$app/Contents/Info.plist" 2>/dev/null || echo 0)"
        printf '%s %s\n' "$version" "$app/Contents/Developer"
    done | sort -t . -k1,1nr -k2,2nr -k3,3nr | cut -d' ' -f2-
}

# The first directory that can build this: the selected one when it can, and
# otherwise the newest Xcode installed. Sets SR_DEVELOPER_DIR; returns 1 when
# nothing can, having left the reason in SR_PROBE_FAILURE.
sr_developer_dir() {
    local selected="${DEVELOPER_DIR:-$(/usr/bin/xcode-select -p 2>/dev/null || true)}"
    local candidate seen=" "
    SR_DEVELOPER_DIR=""
    while IFS= read -r candidate; do
        [ -n "$candidate" ] || continue
        case "$seen" in *" $candidate "*) continue ;; esac
        seen="$seen$candidate "
        if sr_developer_dir_builds "$candidate"; then
            SR_DEVELOPER_DIR="$candidate"
            return 0
        fi
    done <<< "$selected"$'\n'"$(sr_installed_xcodes)"
    return 1
}

sr_explain_no_toolchain() {
    local selected="${DEVELOPER_DIR:-$(/usr/bin/xcode-select -p 2>/dev/null || true)}"
    {
        echo "No Swift toolchain on this Mac can build Still Running."
        [ -n "$selected" ] && echo "  Selected: $selected"
        [ -n "$SR_PROBE_FAILURE" ] && echo "  It said: $SR_PROBE_FAILURE"
        echo
        echo "On macOS 27, building this needs Xcode. Since that SDK, SwiftUI's @State is a"
        echo "macro whose implementation ships with Xcode and not with the Command Line"
        echo "Tools. Install Xcode from the App Store and run this again. Nothing else has"
        echo "to change: the build uses Xcode whether or not it is the selected one."
    } >&2
    return 0
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    if sr_developer_dir; then
        echo "$SR_DEVELOPER_DIR"
    else
        sr_explain_no_toolchain
        exit 1
    fi
fi

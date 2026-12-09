#!/usr/bin/env bash
# Says which SDK a binary was built with, and refuses to pass on one that says
# something older than the toolchain that built it.
#
# macOS reads that record to decide whether an app was built for its current
# design. SwiftPM writes the deployment target where it goes, so Package.swift
# hands the linker the SDK's own number instead. Were that to stop working — a
# toolchain that will not say, a flag no longer taken — the app would still
# build, run and pass every test, in the look of macOS 14, and nothing would
# say so.
set -euo pipefail

binary="${1:?the binary to read}"
sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
said="$(/usr/bin/otool -l "$binary" | awk '/LC_BUILD_VERSION/ { seen = 1 } seen && $1 == "sdk" { print $2; exit }')"

[ -n "$said" ] || { echo "$binary says nothing about which SDK it was built with." >&2; exit 1; }

if [[ "$sdk" =~ ^[0-9]+ && "$said" =~ ^[0-9]+ ]] && [ "${said%%.*}" -lt "${sdk%%.*}" ]; then
    echo "$binary was built with the $sdk SDK and says it was built with $said." >&2
    echo "macOS would keep it in the look of an older system. See sdkVersion() in Package.swift." >&2
    exit 1
fi

echo "Built with the $said SDK."

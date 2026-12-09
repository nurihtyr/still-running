class StillRunning < Formula
  desc "Menu bar app that finds the containers, simulators and processes you forgot"
  homepage "https://github.com/selinihtyr/still-running"
  url "https://github.com/selinihtyr/still-running/archive/refs/tags/v0.7.0.tar.gz"
  sha256 "186919ec158126cd6cc21a8f3037b94dde822913286e7335e2f501a29a414ec1"
  license "MIT"
  head "https://github.com/selinihtyr/still-running.git", branch: "main"

  depends_on macos: :sonoma

  # Built from source on the machine it runs on, so Gatekeeper never has an
  # opinion about it and there is no notarised download to pay for.
  def install
    # Since the macOS 27 SDK the Command Line Tools cannot compile SwiftUI —
    # @State became a macro whose implementation ships with Xcode alone — and
    # Homebrew builds with whichever directory `xcode-select` names. So the
    # build is pointed at one that works for its length alone; the selection,
    # and the machine, are left as they are. Without this the build stops at
    # "plugin for module 'SwiftUIMacros' not found" on every Mac that has
    # Xcode installed and the Command Line Tools selected.
    #
    # And the compiler is asked not to sandbox its own subprocesses. It runs
    # macro plugins under a sandbox of its own, and macOS allows a process
    # one sandbox rather than two: inside Homebrew's the plugin server cannot
    # start, and every @State reads "could not be found". The build is still
    # in Homebrew's sandbox, and the only plugins it loads are Apple's own.
    sandbox_flags = ["-disable-sandbox"]
    ENV["SR_SWIFTC_FLAGS"] = sandbox_flags.join(" ")
    ENV["DEVELOPER_DIR"] = Utils.safe_popen_read("/bin/bash", "scripts/toolchain.sh").strip
    compiler_flags = sandbox_flags.flat_map { |flag| ["-Xswiftc", flag] }
    system "swift", "build", "-c", "release", "--disable-sandbox", *compiler_flags
    bin_path = Utils.safe_popen_read(
      "swift", "build", "-c", "release", "--disable-sandbox", *compiler_flags, "--show-bin-path"
    ).strip
    # The build is inside Homebrew's sandbox and that is where it is read too.
    system "scripts/linked-sdk.sh", "#{bin_path}/StillRunning"

    app = buildpath/"Still Running.app"
    (app/"Contents/MacOS").mkpath
    (app/"Contents/Resources").mkpath
    cp "#{bin_path}/StillRunning", app/"Contents/MacOS/StillRunning"
    cp "Sources/StillRunning/Info.plist", app/"Contents/Info.plist"

    # Not conditional on purpose. Info.plist names this icon, and a missing
    # file should stop the build rather than quietly produce the blank app that
    # every release before 0.6.1 shipped.
    cp "Sources/StillRunning/AppIcon.icns", app/"Contents/Resources/AppIcon.icns"

    # Deliberately no SRSourceRoot: the checkout this was built from is a
    # Homebrew temp directory that will not exist tomorrow. Without the key the
    # app's own Update button falls back to the releases page, which is the
    # honest answer here — the real update path is `brew upgrade`.

    system "/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none", app
    prefix.install app

    # macOS only lets an app register as a login item from /Applications or
    # ~/Applications, and a Homebrew formula is sandboxed out of both — writing
    # there from `post_install` fails with EPERM, by design. So the formula
    # installs a command, and the command does the placing. It runs as you,
    # outside the sandbox, which is the only thing here allowed to.
    (bin/"still-running").write launcher
  end

  def launcher
    <<~SH
      #!/bin/bash
      # Puts "Still Running.app" where macOS will let it start at login, then
      # opens it. Safe to run again: it only replaces the bundle when Homebrew
      # has a newer one.
      set -euo pipefail

      SOURCE="#{opt_prefix}/Still Running.app"
      NAME="Still Running.app"

      if [ -d "/Applications/${NAME}" ]; then
          DEST="/Applications"
      else
          DEST="${HOME}/Applications"
      fi

      # Braces on every expansion below are not decoration. Bash 3.2, which is
      # what /bin/bash still is on macOS, will swallow the bytes of a following
      # multibyte character into the variable name, and under `set -u` that is
      # an unbound-variable abort rather than a typo you can see.
      case "${1:-}" in
        --where) echo "${DEST}/${NAME}"; exit 0 ;;
        --uninstall)
          osascript -e 'quit app id "social.selin.stillrunning"' 2>/dev/null || true
          sleep 1
          rm -rf "${DEST}/${NAME}"
          echo "Removed ${DEST}/${NAME}. Run 'brew uninstall still-running' to remove the rest."
          exit 0 ;;
      esac

      mkdir -p "${DEST}"

      if [ ! -d "${DEST}/${NAME}" ] || \\
         [ "${SOURCE}/Contents/MacOS/StillRunning" -nt "${DEST}/${NAME}/Contents/MacOS/StillRunning" ]; then

          # Replacing the bundle of a running copy pulls its executable out
          # from under it: macOS pages the binary in lazily, so the next page
          # it needs is gone and the process takes a bus error. Quit it first.
          if pgrep -x StillRunning >/dev/null 2>&1; then
              echo "Quitting the running copy first, so replacing it cannot kill it mid-page."
              osascript -e 'quit app id "social.selin.stillrunning"' >/dev/null 2>&1 || \\
                  pkill -x StillRunning || true
              for _ in 1 2 3 4 5 6 7 8 9 10; do
                  pgrep -x StillRunning >/dev/null 2>&1 || break
                  sleep 0.3
              done
          fi

          echo "Installing to ${DEST}"
          rm -rf "${DEST}/${NAME}"
          cp -R "${SOURCE}" "${DEST}/${NAME}"
      fi

      open "${DEST}/${NAME}"
      echo "Look for the ring in your menu bar. No Dock icon, no window — that ring is the whole app."
    SH
  end

  def caveats
    <<~EOS
      One more step, and it is a command rather than a drag:

        still-running

      That puts the app in ~/Applications (or updates the copy already in
      /Applications) and opens it. macOS only lets an app register as a login
      item from one of those two folders, and Homebrew is not allowed to write
      to either — so the command does it as you.

      It has no Dock icon and no window. Look for the ring in your menu bar.

        still-running --where       print where the app is
        brew upgrade still-running  build the new version, then run still-running
        still-running --uninstall   remove the app bundle
    EOS
  end

  test do
    assert_predicate prefix/"Still Running.app/Contents/MacOS/StillRunning", :executable?

    plist = prefix/"Still Running.app/Contents/Info.plist"
    assert_path_exists plist

    bundle_id = Utils.safe_popen_read(
      "/usr/libexec/PlistBuddy", "-c", "Print :CFBundleIdentifier", plist
    ).strip
    assert_equal "social.selin.stillrunning", bundle_id

    # A menu bar app with a Dock icon would be a different app than the one
    # described, so this is worth holding to.
    agent = Utils.safe_popen_read(
      "/usr/libexec/PlistBuddy", "-c", "Print :LSUIElement", plist
    ).strip
    assert_equal "true", agent

    # The launcher has to be able to say where it would put things without
    # putting anything anywhere.
    assert_match "Still Running.app", shell_output("#{bin}/still-running --where")
  end
end

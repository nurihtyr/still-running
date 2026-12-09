# Security

Still Running sends signals to processes and stops containers, so it is worth
being precise about what it can and cannot do.

## What it has access to

- **Reads** the process table (`sysctl`, `libproc`), the table of power
  assertions, the list of jobs launchd manages (`launchctl list`), the local
  Docker socket, and `simctl` output. It also looks in the Applications folders
  for an Xcode, because `simctl` lives there and nowhere else. All of this is
  readable by any process running as you.
- **Writes** nothing to disk except its own preferences.
- **Sends** `SIGTERM`, and `SIGKILL` only after an explicit second action by
  the user.
- **Talks** to one network service: GitHub's public releases API, once a day
  while **Check for updates** is on, asking for a version number. Nothing about
  you goes with it. With that switched off the app makes no request on its own;
  the only way it touches the network is your clicking **Check now**. The only
  socket it opens otherwise is the local one belonging to your container
  engine.

It runs unsandboxed, because reading other processes requires it. It needs no
root, no Accessibility, and no Full Disk Access.

It registers itself as a login item, once, so that it survives a restart — an
app that notices things left running for hours is worthless if a restart is the
end of it. **Settings › Start at login** turns it off. It installs no helper
daemon.

**Update** writes a short script to the temporary directory and opens it in
Terminal: `git pull`, then `./scripts/install.sh`, in the checkout the app was
built from. Nothing runs unless that path still holds an installer; otherwise
it opens the release page.

## What it refuses to touch

Enforced in `Sources/Actions/SafetyGuard.swift`, on every path that could send
a signal:

- any process below pid 100
- any process owned by another user
- a hard-coded list of session-critical processes (`WindowServer`, `launchd`,
  `loginwindow`, `Finder`, and others)
- itself
- a browser running on its normal profile — only isolated and automation
  profiles are ever offered

The guard runs after detection and repeats checks the detectors already make,
deliberately: a bug in a detector must not be able to end your session. There
are tests that assert every one of these, including one that targets the real
browser on a live machine and asserts it is refused and still alive afterwards.

## Reporting a vulnerability

Open an issue at
https://github.com/selinihtyr/still-running/issues, or if you would rather not
discuss it in public, use GitHub's private reporting under the Security tab.

Please include the macOS version and, if it involves detection, the output of

```bash
swift test --filter detectsSomethingSensibleOnTheRealMachine
```

which prints what the app sees on your machine without changing anything.

## Verifying what you run

There is no notarised download to trust. You clone the repository and build it,
so what runs on your machine is what you can read in the repository:

```bash
git clone https://github.com/selinihtyr/still-running
cd still-running && swift test && ./scripts/install.sh
```

Building needs Xcode; see the README for why, and for what it does not need
you to change.

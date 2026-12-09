# Changelog

What changed, in the words of someone using it rather than someone writing it.

## [0.7.1] — 2026-12-09

The same app, in the look of the Mac it runs on. On macOS 26 and newer that
look is Liquid Glass, and until now there was none of it here.

### It takes the system's design

macOS gives an app its current design only when the app says it was built with
a current SDK. 0.7.0 said it was built with the macOS 14 SDK: SwiftPM writes
the lowest macOS an app runs on where that record goes, whatever built it. So
on a Mac running macOS 27.2 the switches, the menus, the buttons and the bar
above Settings were all in the look of macOS 14.

The build now writes the SDK it was really built with. The two scripts that
put the app in a bundle — `scripts/bundle.sh` and the Homebrew formula —
refuse one that says anything older, because the other way this shows is by
nobody noticing.

### Glass where the app draws for itself

The system draws the switches, the menus and the buttons. The panel's cards
and the three buttons at its foot are the app's own, and on macOS 26 and newer
they are glass now: each group of rows is one piece of it, and check-again,
Settings and quit share one at the foot of the panel.

**"Yes, stop all 5" is orange.** The button turns orange when it asks for the
second click. Under the new design the button style of macOS 14 took that
orange and made it pale, with white lettering on top — in the panel, on this
Mac, while the same style came out orange in Settings. It is asked for as
glass now, and it is orange.

On macOS 14 and 15 nothing looks different from 0.7.0, and a compiler older
than Swift 6.2 still builds it.

### The panel hangs from the menu bar again

A menu bar panel sizes its window to what is in it, and it was not making
the window smaller while the panel was closed. Once the list had been
longer, the window stayed that tall, and the next opening put a shorter
list in the middle of it. On this Mac that was a 457-point list floating 88
points under the menu bar, in a window 633 points tall, with as much empty
window again under it.

It was the old design doing it. The same panel, opened tall, closed, made
shorter behind the closed panel and opened again: built the way 0.7.0 was,
the window stays 737 points; built as it is now, it has come down to 561
by the time it opens. After a real click it opens 35 points from the top of
the screen, which is the bottom of the menu bar.

### Also

The three buttons at the foot of the panel are named for what they do when
VoiceOver reads them, rather than after the shape of their symbols: the gear
was "Gear Shape". A row's ellipsis says which thing it is for, and the icon at
the head of a row says what kind of thing the row is about.

## [0.7.0] — 2026-12-09

Four months without a release, in which macOS 27 arrived. Most of this version
is what that did. The app could not be built, it could not see a simulator, and
on a Mac whose container engine was started after the app was, it never saw a
container.

**Xcode is required to build this on macOS 27.** It does not have to be the
selected developer directory, and nothing about the machine has to change.

### It builds on macOS 27

Since the macOS 27 SDK, SwiftUI's `@State` is a macro, and the plugin that
implements it ships with Xcode and not with the Command Line Tools. On a Mac
with Xcode installed and the Command Line Tools selected — which is what
Homebrew builds with — every way of installing this stopped at:

    error: external macro implementation type 'SwiftUIMacros.StateMacro'
    could not be found for macro 'State()'

The build now asks each developer directory whether it can compile one `@State`
and uses the first that can, for the length of the build alone. What
`xcode-select` says is left as it was.

Homebrew needed one thing more. It builds inside a sandbox of its own, and the
compiler puts another around the macro plugins it runs — and macOS allows a
process one sandbox, not two. Inside Homebrew's, the compiler's plugin server
could not start and every `@State` still read "could not be found". So there
the compiler is asked not to add its own. The build stays in Homebrew's
sandbox, and the only plugins it loads are Apple's.

0.6.1 went out saying the Command Line Tools were enough. On macOS 26 they
were. CI only ever built with Xcode selected, which is why nobody found out
until a Mac updated itself; it now builds once more the way such a Mac does.

### Simulators show up however Xcode is selected

`simctl` comes with Xcode and not with the Command Line Tools, and `xcrun`
searches only whichever of the two is selected. With the Command Line Tools
selected, `xcrun simctl` answers `unable to find utility "simctl"` and exits
with 72 — which this app read as "no simulators are booted", every time, for as
long as the Mac stayed that way. A booted simulator was never on the list.

`simctl` is looked for directly now: where the environment says, then the
selected directory, then the newest Xcode in either Applications folder.

The tool's exit status went unread as well, so a shutdown that failed would
have been reported as one that worked. It is an error now, in the tool's own
words.

Tried on that Mac, with an iPhone booted and the Command Line Tools selected:
0.6.1 saw no device. This version listed it, shut it down through the same code
the panel uses, and booted it again.

`simctl` is not asked on every sample either. It takes ninety milliseconds to
start and has nothing new to say while the same devices are up: with a
simulator booted, a sample was 221 ms on a busy machine, and most of it was
that. It is asked when the booted devices change. A sample is 40 ms now.

### Containers appear when the engine does

This app starts at login, so it is easily running before OrbStack or Docker
Desktop is. It looked for an engine once, when it launched, and never again: on
a Mac where the engine was started afterwards, no container was ever listed,
until the app itself was restarted. On the Mac this is written on the app had
been running for twenty-eight days straight when this was found.

The engine is looked for again on every sample, and stopping one and starting
it again look too. Colima's other profiles and Lima's machines are looked at as
well; only Colima's `default` profile used to be.

Tried on that Mac, with OrbStack started after both versions were: 0.6.1 never
listed the container, and its Stop answered `noDockerDaemon` while the
container went on running. This version had it in its first sample after the
engine started it, stopped it, and started it again.

### An engine hanging up no longer fails the request

Every request to the engine ends with the engine closing the connection — that
is what asking for `Connection: close` means. The network stack can report that
twice: as a change of state, and as the end of what is being read. The socket
client let either one finish the request, and whichever arrived first won. When
the state arrived first, a request whose whole answer had already been sent
failed with "Network is down".

Measured against an engine that answers at once: three runs of forty requests,
of which seventeen, twenty-four and twenty-nine failed. The same three runs
with the fix: none.

Whether a real engine is ever reported both ways was measured afterwards, on
OrbStack: forty requests, and the hang-up came as the end of the read every
time, with no change of state behind it — and eight hundred requests with the
old code, of which not one failed. So this is not something anyone has watched
happen on a real engine. It is fixed because the old code depended on which of
two reports came first and nothing on the socket says which that will be; the
tests have an engine that can be made to answer forty times in a row.

### An engine that is not there is not waited for

A socket file left behind by an engine that crashed, or an engine quit between
two samples: the connection cannot be made, and the network stack parks it in
a state nobody was listening for. Every request then waited out its whole
timeout — ten seconds — and learned nothing. With a sample every five seconds
while the panel is open, that is a panel saying "Checking…" for as long as the
file stayed there. It is refused at once now.

An engine that takes the connection and says nothing is a different thing, and
is what the timeout is for. It costs one slow sample and is then left alone for
thirty seconds, instead of a slow sample every time. And asking it for the list
gives up after five seconds rather than ten; a click on Stop still gets its
ten.

### A simulator says what it is holding

An Android emulator has always been able to. An iOS simulator showed nothing
under its age, while the device's daemons — all of them in this Mac's process
table — can be the largest thing running on it. The header's "held" figure took
the row's word and left them out too. A simulator now counts everything beneath
its `launchd_sim`, and the row and the header both say so.

The first figure it showed was three times too large. It added up what each of
the device's processes had in RAM, which on a 16 GB Mac came to between 15 and
23 GB for one iPhone: the runtime's code is in every one of those processes,
and resident size counts it for each. So every memory figure in the app is now
what the kernel charges a process — the figure `top` prints as MEM — which for
the same device was 10 GB. Even that is more than the device costs: shutting it
down gave the machine back five, because its processes share a good deal among
themselves as well. So the figure is said as a ceiling — "up to 10.2 GB across
217 processes" — and the header's total is "up to" too.

The row also says how many processes the device is running, which is a count
and not an estimate.

A runtime built for one kind of device is named by its version. The one Xcode
27.2 has for iPhone Duo carries the hardware in its identifier, and the row
read `iOS 27.2.iPhone19.4`; it reads `iOS 27.2` now, as `simctl` names it.

### Errors are said in words

A container that would not stop read
`Could not stop: status(404, "{\"message\":\"No such container: web\"}")`. It
reads `Could not stop: the engine answered 404: No such container: web` now,
and every other failure is a sentence too.

### Also

- The build is free of warnings under the macOS 27 SDK. It carried five: a
  deprecated `String(cString:)`, and a window lookup that read the main
  thread's state without saying it ran there.
- The process table is read with room to spare, and read again if a process is
  born between the kernel being asked how big it is and the table being read.
  The kernel keeps the whole answer when that happens (ENOMEM, measured), and
  an empty table in the history emptied every rate that crossed it.
- A pid that has been reused is no longer treated as the process that had it.
- SECURITY.md said there was no update check and no login item. There have been
  both since 0.4.0; it says so now.
- The test suite runs the Docker path against an engine of its own, over a real
  socket: finding it, listing, stopping, starting again, hanging, crashing.
  Nothing did, without a daemon installed.
- One row does not get a "Stop all 1" button under it. It has its own.
- A setting that matches none of its menu's choices — written by hand, or left
  by a version with other choices — reads "Custom" in the menu, where it used
  to leave the menu blank.

## [0.6.1] — 2026-08-12

### It has an icon now

There was not one before — no icon file, nothing in the bundle, nothing in
the repository. An app with no Dock icon looks like the one case where that
would not matter, and it is the opposite: the blank sheet of paper was what
showed up in Login Items, in Force Quit, in Spotlight, and on this app's own
notification when a new version came out. Every place it was ever seen was a
place it was blank.

The mark is the one the menu bar already uses for the state you open the app
in: a ring, mostly quiet, one arc still going. Amber means here what it means
everywhere else in the app — this one is still burning.

It is drawn by `scripts/makeicon.swift` rather than exported from somewhere,
so it is a file you can read and change.

### Homebrew

```bash
brew tap selinihtyr/still-running https://github.com/selinihtyr/still-running
brew trust --tap selinihtyr/still-running
brew install still-running
still-running
```

It builds from source on your machine, the same as the install script does, so
there is still nothing for Gatekeeper to have an opinion about.

That last command is not ceremony. macOS only lets an app register as a login
item from `/Applications` or `~/Applications`, and Homebrew is sandboxed out of
both — so Homebrew installs the command, and the command puts the app where
macOS needs it. Run it again whenever; it only replaces the bundle when there
is a newer one, and it quits the running copy before it does.

### Building it needs less than the README claimed

It said Xcode was required. It is not: the Command Line Tools carry a Swift 6
toolchain, and the app compiles against a macOS 14 deployment target with no
availability guards anywhere. Xcode is only needed to run the tests, because
swift-testing ships with it — which is where `no such module 'Testing'` comes
from, if you have hit it.

## [0.6.0] — 2026-07-30

### Settings really does stay on the desktop you are on

0.5.3 said this was fixed. It was not. Opening Settings from a full-screen
window still slid the whole screen somewhere else, and the reason the last
attempt failed is worth writing down: AppKit does not put the ban back at some
moment you can wait out and undo. It puts it back as part of showing the
window. Measured on the machine — 131330 the instant before, 131586 the instant
after, whichever point the flag was cleared at. A fixed-size SwiftUI window
cannot be talked out of it.

So Settings is no longer one. It is a panel this app makes itself, allowed on
every Space, kept out of the window restoration that remembers which desktop it
was last on, and shown without the app taking over the foreground. Nothing is
being wrestled with any more: the window is told what it is once and keeps it.

It also no longer opens in the middle of the screen. It appears where the menu
bar panel was hanging, under the icon you clicked, and that panel now closes as
Settings opens instead of the two sitting on top of each other.

### A settings window worth reading

The window has been rebuilt around three questions, in the order you would ask
them: what counts as forgotten, how the app tells you, and the app itself. Each
is a card with its own heading, controls sit on the right where they line up
with each other, and the sentence explaining a setting sits under it in grey
rather than in a paragraph you have to work through first.

The threshold picker now reads back what it is doing while you move it — "4
things are listed right now" — so choosing a number is a decision you can see
the result of rather than a guess. The one orange line in the window is still
reserved for notifications being switched on with nowhere to arrive.

The window is dark whichever way the system is set, title bar included, because
that is what it was designed against.

## [0.5.3] — 2026-07-29

### Settings stops throwing you onto another desktop

Opening Settings from a full-screen window slid the whole screen to a different
desktop. A menu bar app is reached from the menu bar, which is on every Space;
its window is not, and being an app with no Dock icon there was nothing to click
your way back from.

The cause took three wrong attempts to find, and none of the first two were the
flag they looked like. A fixed-size SwiftUI window is born carrying
`fullScreenNone` — banned outright from full-screen Spaces. `moveToActiveSpace`
was being set correctly the whole time and could do nothing with it: the Space
you are on is precisely the one the window may not enter, so macOS moved you to
where it could live instead. AppKit re-imposes the ban as it puts the window on
screen, quietly stripping the opposing flag back off, which is why setting this
while the view was being attached looked right and changed nothing. It is now
lifted after the window is shown, which is the only moment it holds — and on the
path that a second opening actually takes.

### It stops believing it told you about a release

A version is announced once, ever, which is the right promise as long as the one
chance buys something. It was being spent before the notification was handed
over, and never checked against whether macOS would show anything — so on a Mac
where notification permission had never been granted, 0.5.1 and 0.5.2 were both
recorded as announced to someone who was never told either. Granting permission
afterwards would not have helped: as far as the app was concerned, it had
already spoken.

The chance is now spent only when macOS says something will actually arrive.
Anything undelivered is still owed, and turns up on the next check once
notifications are allowed.

### It notices when notifications are switched on and going nowhere

macOS is asked for permission on the first launch, and a prompt dismissed that
once is never shown again. That left the picker reading "notify me after 8
hours" while nothing could ever arrive — off, while claiming to be on. The app
now checks at each launch, asks again when there is something to ask about, and
says so in Settings when the answer is no.

## [0.5.2] — 2026-07-29

### It stops waiting eight hours to mention a runaway

A laptop was hot enough to be worth complaining about. The panel already knew
why: a headless browser left behind by an automation script, seventy processes,
about 9.8 GB, holding 88% of the CPU for two hours and eighteen minutes. The
detector had caught it, the panel had ranked it first, and stopping it dropped
the machine from 15 GB of memory in use to 11 GB and the load average from 5.0
to 3.6.

None of which was any use, because nobody looked at the panel. Notifications
were set to eight hours, 2h18m is not eight hours, and so the app sat on the
answer and said nothing. Eight hours is a sensible wait for something dozing.
It is the wrong wait for something with half your machine in its teeth — by the
time the timer agrees, it has been cooking the laptop for most of a working
day.

The wait you choose is still the wait you get, with one exception: anything
using half the CPU or more is mentioned as soon as it is old enough to count as
forgotten. That is a deliberately high bar. A dev server ticking over at 30%
still waits, because being busy is not the same as running away with the
machine, and a notification you learn to dismiss is worse than none.

If macOS does report the Mac as hot, the bar drops to the ordinary sustained
one — 30% is worth saying when the fans are already up. It is only ever a
bonus, though, never the trigger. `thermalState` is the reading that makes fans
spin, but it is conservative, and on the machine this was written on it was
never once seen above nominal — including while the laptop was hot enough to
start this whole thing. A feature that waited for it might simply never have
fired.

The Settings window now says all of this next to the picker, so the one time
the app does not honour your number is not left to be discovered as a broken
promise.

## [0.5.1] — 2026-07-29

There is no 0.5.0 to download: it was built, driven, and found wanting before
it went anywhere. Everything it was going to say is here.

### It stops disappearing from the menu bar

The login item could end up pointing at a copy in a `build` folder rather than
the one in Applications — a built copy is a bundle like any other, so the first
one to run registered itself, and registration happens once so that switching
it off in Settings sticks. The copy you installed could then never take it
back.

On its own that is untidy. What made it a disappearing act is that both scripts
begin by deleting the bundle they are about to write, and macOS pages an
executable in as it goes: delete it while it runs and the next page the process
needs is gone, so it dies with a bus error. An app quietly vanishing from the
menu bar was the outside view of that.

The login item is now only ever offered to a copy in `/Applications` or
`~/Applications`, a copy anywhere else hands back one it should never have been
given, and both scripts quit a running copy before replacing it. If you are
already in this state, running the built copy once puts it right.

### It says what is keeping this Mac awake

The battery is flat by morning, the fans ran inside a closed bag, and macOS
will not tell you why. The answer is always a process holding a promise that
the machine will not sleep — a `caffeinate` a script never released, a tab
still playing audio, a video wake lock nobody took back — and the only place
it is written down is a table of assertions nobody reads.

They are named now, with the holder's own words for why: "Playing audio",
"Video Wake Lock", "caffeinate command-line tool", and how long it has been
going on. If everything else is quiet, the first line of the panel says it
outright.

**Only some of it is offered up.** A `caffeinate` nobody released is exactly a
thing to stop, so it gets a row with a button. An app is named and left alone:
quitting your browser because it is playing audio would be a worse bug than the
one this exists to fix. Neither is anything launchd manages, because a button
that stops something launchd starts again is a button that does nothing twice.

Apple's own apps are named like anyone else's. Music, TV and Podcasts live
inside `/System`, which the rule for "this is macOS talking to itself" was
skipping wholesale — so music left playing overnight, one of the most ordinary
ways there is to meet a flat battery, was the single case that could never be
named. The rest of `/System` is still macOS talking to itself.

Things that release themselves are never mentioned. Tools wrap commands in
`caffeinate -t 300` by the dozen and not one of them is something anyone
forgot. Nor is macOS talking to itself: `sharingd` holds one for Handoff and
`powerd` holds one whenever the display is on, forever, and neither can be
stopped by anyone.

### It tells you a new version is out

Until now the only place a release was mentioned was a strip in the panel —
which reaches exactly the people who open the panel. This app has no window and
no Dock icon, so months can pass without anyone opening anything, and the whole
point of noticing a release is reaching the people who are not looking. There
is now one notification per version, ever. Asking for the check yourself in
Settings does not produce one, because the answer is already on the screen; it
still counts as said, so nothing turns up later about the same version. The
switch that governs it is the one for checking at all.

### A shell burning a core is no longer filed under "core binaries"

Driving this on a real machine is what found the version of it that did not
work: the rule asked for sustained load over the same three-minute window every
other rule uses, and that answer is nil until a process has existed for the
whole of it — one interval reaching back past its birth voids the query. A
runaway was therefore hidden for its first few minutes, which is when somebody
is sitting in front of a hot laptop wondering what is going on. It asks over
half a minute now, the same as the list below it.


`/bin` and `/usr/bin` were skipped when looking for orphans, and rightly: they
hold Apple's own tools, and the shell a closed terminal leaves behind is
reparented to launchd, where nobody wants to be told about it. But they also
hold your own tools. Two `/bin/sh -c 'while :; do :; done'`, orphaned by an
interrupted test run, pinned a core each on this machine for eight minutes, and
the app that exists to notice exactly that said nothing at all.

Those directories are still skipped while what is in them is quiet. They are
not skipped when something there has been burning a core for minutes. macOS's
own helpers stay out either way, so Spotlight indexing does not become an
alarm.

### The panel stopped doing its thinking on the main thread

Working out what is running is about twenty milliseconds of matching across
every process on the machine, and it was happening on the thread drawing the
window, every five seconds the panel was open. It now happens off it. Along the
way a snapshot learned to find a process by pid without searching the whole
table, which is most of the cost of every rate the app calculates.

### Fixed

- Two processes started the same way — this machine had two `caffeinate`s at
  once — could produce two rows carrying one identity, which is a list that
  cannot be keyed and an exclusion that matches the wrong thing. They are one
  row now, and stopping it stops both.
- Dismissing a row with **Never list this again** could move it to the
  informational list below instead of taking it away.
- A refresh that took longer than the one after it could land its older answer
  on top of the newer one. Stopping something starts its own refresh, so two
  really are in flight whenever anyone clicks.

## [0.4.2] — 2026-07-29

### A night's sleep is not eight quiet hours

A percentage measured across a sleeping laptop is not a percentage. Rates were
divided by time on the wall, and this machine spent four of its last eleven
hours asleep — so anything left running overnight had its CPU divided by the
nap and read as a few percent by morning. Worse, the rule that decides
something has been busy for a while looks for the quietest stretch it can find,
and the nap was always the quietest: on the one night it mattered, the app had
nothing to say. Which is the whole job.

Sleep counted as idle time, too. Shut the lid for eight hours and every large
process woke up looking abandoned — a false alarm delivered at exactly the
moment you are deciding whether to trust any of this.

Rates, and the windows they are measured over, now run on the time the machine
was actually awake. An age still runs on the wall clock, because you did start
it five hours ago.

### Opening the panel no longer catches a process mid-blink

Opening the panel takes a sample straight away, and that one can land a
fraction of a second after the sample the timer just took. Whatever a process
happened to be doing in that fraction became the percentage on the row — and a
browser, whose helpers are counted as one thing, reads in the hundreds that
way. Measured here: a busy loop read 98% across a six-hundred-millisecond gap
and 10% measured properly. A gap too short to mean anything is now widened
until it means something.

## [0.4.1] — 2026-07-28

### The footer says something worth reading

It used to count seconds since the last check, forever. A number that climbs
and never means anything, in the one line of the panel that could be telling
you something. It now says which version you are on and whether that is the
newest one — and turns blue when a newer release is waiting.

The answer is also remembered between launches, so quitting and reopening no
longer forgets that an update exists until the next day's check comes round.

### Fixed

- `node -e "…"` was titled with its own source code, so a one-line server read
  as `node · require('http').createServer((q,s)=>s.end('ok')).listen(4599);`.
  There is no script file to name in that case, so it is just `node` now.
- The live test suite failed rather than skipped when no container runtime was
  running. A red test for a daemon you have chosen not to run reads as a broken
  app.

## [0.4.0] — 2026-07-28

### It survives a restart

Until now, restarting your Mac was the end of it. You would reboot, the menu bar
would come back without the ring, and nothing would be watching — which is a
strange failure for an app whose entire job is noticing things you left running
for hours. Reported by the first person to restart their machine.

It now registers itself as a login item, once, and **Settings › Start at login**
turns it off. If macOS is blocking it, the switch says so and points at the
System Settings pane that can let it back in.

### It tells you when there is a new version

The panel shows a strip when a newer release exists, and **Update** opens a
Terminal window that runs the same two commands the README has always given you:
`git pull` and `./scripts/install.sh`. In a Terminal rather than silently in the
background, because a build takes a minute and you should be able to watch it —
and see it fail.

If the checkout it was built from has moved or gone, it opens the release page
instead of running an installer from a path that may no longer hold one.

This is the only thing that leaves your machine: one request a day to GitHub's
public releases API, asking for a version number. Nothing about you is sent, and
**Settings › Check for updates** turns it off entirely — with it off, the app
never touches the network at all.

### Settings survive an upgrade

Adding a setting used to throw away every choice you had made. A settings file
written by an older version has no key for a setting that did not exist yet, and
the decoder treated that as a corrupt file and started over from the defaults.
Each field now falls back to its own default, so this one is the last release
that could have done it to you.

## [0.3.0] — 2026-07-28

### It runs on macOS 14 instead of macOS 26

The floor was macOS 26 for one reason: a single `Mutex` from the Synchronization
framework, which needs macOS 15. Swapping it for a lock and a box moved the
requirement down two whole releases — from a version released weeks ago to one
from 2023. Building it now needs Xcode 16 rather than Xcode 26 as well.

Nothing else in the app needed anything newer. It was excluding almost everyone
by accident.

It is developed and used daily on macOS 26, and it builds with its tests passing
for macOS 14, but nobody has run it there yet. If something looks wrong on an
older version, please open an issue.

## [0.2.0] — 2026-07-28

### Rows explain themselves

Click a row and it opens. It says what the thing is in plain words, shows the
command that started it, and links to where it lives on disk. A profile path
like `/tmp/claude-cdp-prof` is an identifier, not an explanation, and it took
someone saying *I don't understand what this is* for that to be obvious.

Where the profile path or the command line names a tool it recognises — Claude
Code, Playwright, Puppeteer, Selenium, Cypress, ChromeDriver, Lighthouse — it
says which one started the browser. When it cannot tell, it says nothing rather
than guessing.

### It finds more

- **Android emulators**, named after the device (`Pixel 7 API 34`) and grouped
  with their helper processes. They hold more memory than almost anything else
  people leave running, and Android Studio never mentions one that has been up
  since yesterday.
- **Tunnels** — cloudflared, ngrok and the rest — with what they are publishing.
  Listed on age alone, and always urgent: everything else here wastes a core,
  but a forgotten tunnel is still exposing a port on your machine to the
  internet.
- **Containers from Colima, Podman and Rancher**, alongside Docker and OrbStack.
  They all speak the same API from different sockets.

### It nags less

- A dev server that has done real work in the last ten minutes is no longer
  listed. Age alone was flagging the server you are typing against.
- "Busy, but yours" now shows only processes you own, never the insides of a
  simulator that is already one row, and only load that has held for half a
  minute. It was listing a macOS diagnostics daemon and four simulator
  internals, then dropping them again a moment later.
- Still Running no longer reports itself.

### Fixed

- **CPU percentages were about forty times too small.** `proc_taskinfo` reports
  Mach absolute time units rather than nanoseconds, so a process pinning a core
  read as 2%. Everything built on CPU quietly did nothing: the sustained-load
  threshold never fired and nothing was ever marked urgent.
- The footer icons drifted, because a spinning refresh glyph changed its
  bounding box and a hundred-millisecond sample always interrupted the
  animation, leaving it at whatever angle it had reached.
- The panel opened with a header, a button and no rows at all when there were
  more than six findings.
- Opening the panel now looks straight away instead of waiting out the
  minute-long sleep it started while closed.
- Stopping something no longer leaves the row sitting there for the ten seconds
  Docker spends on a container's grace period.

### Also

- The menu bar icon stays monochrome, the way menu bar icons do. It carries the
  size of the waste through its glyph — a ring, a dotted ring, a flame — and
  the number beside it becomes a percentage once that is the more useful figure.
- The panel reports how hard macOS says the machine is being pushed, and says
  nothing while it is comfortable.
- Settings gained shorter thresholds and a button that sends a test
  notification, then tells you exactly what macOS allows — including whether
  sound is switched off for the app, which macOS keeps as a separate switch.

## [0.1.0] — 2026-07-27

First release.

Finds the containers, simulators, dev servers, automation browsers and orphaned
processes you forgot were running, and stops them from the menu bar.

- Nothing is ever deleted. Stopping a container or simulator can be undone for
  two minutes; stopping a process waits out a three second countdown you can
  cancel, because a signal cannot be recalled.
- Your own browser's tabs are never offered. That is refused in two separate
  places, and a test targets the real browser on a live machine and asserts it
  survives.
- No root, no Accessibility, no Full Disk Access, no login item, no network.
- Installed by building it: there is no notarised download, so Gatekeeper never
  gets an opinion.

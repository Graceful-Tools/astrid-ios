# Xcode Setup

The Xcode project is checked in — there is **no manual project creation**. Just
clone and open.

## Prerequisites

- macOS with **Xcode 26.0+**
- Deployment target: **iOS 18.6+**

## Open the project

```bash
git clone https://github.com/Graceful-Tools/astrid-ios.git
cd astrid-ios
open "Astrid App.xcodeproj"
```

There are no package dependencies; the app uses system frameworks only.

## Configuration

- API base URL and other endpoints live in `Astrid App/Utilities/Constants.swift`
  (`Constants.API.baseURL`). No hardcoded URLs elsewhere.
- Local release tooling reads `.env.local` (the App Store Connect key; see
  `.claude/skills/appstore-release/SKILL.md`). The task workflow talks to Astrid through
  the `astrid` MCP server, which reads `astrid-web/.env.local` (see `.claude/commands/fixall.md`).

## Build & test

```bash
npm run predeploy        # the standard gate; steps listed in CLAUDE.md §Quality Gates
npm run build            # build only
```

### Mac UI tests and the weekly monkey

Mac UI tests (`npm run test:mac:ui`, `npm run monkey:mac`, the weekly monkey) run unattended only
after two one-time grants on the machine that runs them. Both need an admin password once:

```bash
sudo DevToolsSecurity -enable                                   # developer mode
sudo automationmodetool enable-automationmode-without-authentication
```

Without developer mode the runner cannot attach (`monkey-test.sh` stops with a `RESULT: FAILED`
naming the fix). Without the second, every run waits on an automation-mode dialog nobody answers
and fails with "Timed out while enabling automation mode". `automationmodetool` with no arguments
should say it **DOES NOT REQUIRE** user authentication. An OS update can revert either grant.
If a launcher still gets a permission prompt, allow it once in
**System Settings → Privacy & Security → Accessibility** for whatever starts `xcodebuild`
(Terminal, the LaunchAgent's shell).

Run `npm run monkey:mac -- --actions 2` by hand before installing the weekly job
(`./scripts/launchd/install.sh cc.astrid.monkey.weekly`). After that the weekly script keeps each
platform's last successful run in `build/monkey/last-success-<platform>.txt`, so a lapsed grant
shows up as "Mac monkey has not run successfully since …" in its output, digest, board post and a
macOS notification, rather than as one more failed week.

The root `CLAUDE.md` owns the quality-gate commands and the deploy workflow (work lands on
`main`; pushing `iosdev` / `macdev` makes a TestFlight build; App Store submissions are manual).

## Targets

- **Astrid App** — the main app.
- **Astrid** — the Share Extension (built from `Astrid/`).
- **Astrid Mac** — the macOS app; shares `Astrid App/Core` (ASTRID.md §9).
- **Astrid AppTests / AppUITests / MacTests / MacUITests** — unit and UI tests per platform.

## Architecture

See the root `ASTRID.md` (rules and control points), [`LOCAL_FIRST_PATTERN.md`](./LOCAL_FIRST_PATTERN.md)
(Outbox and caching) and [`SYNC_ARCHITECTURE.md`](./SYNC_ARCHITECTURE.md) (external sync).

## Pointing a Debug build at your own dev server

By default a Debug build talks to:

| where it runs | server |
|---|---|
| iOS Simulator | `http://localhost:3000` — the simulator shares the Mac's loopback |
| physical iOS device | **production** |
| Mac app | **production** |

A physical device cannot reach `localhost`, so it needs a routable address for
your machine. That address used to be hardcoded in `Constants.swift`, which
meant the repository named one developer's home LAN IP: everybody else's device
build pointed at an unreachable host, with nothing on screen saying why
(AITD-351). It is now a build setting you supply.

**Set `ASTRID_DEV_SERVER_URL`.** The recommended way is an untracked
`Debug.xcconfig` next to the project:

```
// Debug.xcconfig — DO NOT COMMIT
ASTRID_DEV_SERVER_URL = http://192.168.1.42:3000
```

then set it as the Debug configuration file for the **Astrid App** target
(Project → Info → Configurations → Debug). A User-Defined build setting on the
target works just as well if you prefer not to add a file.

`Info-Debug.plist` passes it through as `AstridDevServerURL`, and
`Constants.API.devServerURL` reads it. When it is unset — a fresh clone, CI —
it expands to an empty string, reads as "no dev server", and the device build
falls back to production. Nothing to configure if you do not need it.

Two consequences of setting it:

- On-device Debug builds use it instead of production.
- A **Dev Server (Device)** row appears in Settings → Connection. That row is
  hidden when no dev server is configured, since an option that silently meant
  "production" would be worse than no option at all.

You can still override any of this at runtime from Settings → Connection, which
writes the `debug_server_url` preference and beats everything above.

Plain HTTP to a LAN address is permitted in Debug by `NSAllowsLocalNetworking`
in `Info-Debug.plist` — no per-address ATS exception needed, and please do not
add one: the old exception named a *different* IP from the one the app actually
used, so it sat there covering nothing.

Release builds are unaffected. `Constants.API.environment` is `.production`
outside `DEBUG`, and `Info-Debug.plist` is referenced only by the iOS Debug
configuration.

`DevServerConfigurationTests` fails the build if a private-network address
(RFC 1918: `10.x`, `192.168.x`, `172.16–31.x`) reappears in tracked Swift or
plist files. For fixtures that need an address, use `192.0.2.x` — TEST-NET-1,
reserved for documentation and guaranteed to belong to nobody.

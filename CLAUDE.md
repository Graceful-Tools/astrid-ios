# Claude Code — Astrid iOS Operational Adapter

*Local Claude Code CLI workflow for the Astrid iOS app.*

**Repository:** https://github.com/Graceful-Tools/astrid-ios
**Web app (separate repo):** https://github.com/Graceful-Tools/astrid-web

---

## ⚠️ Read ASTRID.md before writing code

**[ASTRID.md](./ASTRID.md) is the single source of truth for all architecture** —
the service layer / Canonical Control Points, the Unified Outbox, Repeating Tasks,
external sync, chat, and cross-platform contracts. This file (CLAUDE.md) holds only
commands and workflow. **Open ASTRID.md before changing any code that touches tasks,
completion, repeating tasks, the Outbox, sync, chat, list members, or an API call.**

### Critical rules (full detail in ASTRID.md §0)

1. **Backend writes go through the service layer** — never call `AstridAPIClient`
   directly from a view, timer, notification handler, or sync worker. Add the method
   to the service first.
2. **Complete a task ONLY via `TaskService.completeTask(...)`** — never
   `updateTask(completed: true)` (that skips repeat rollover).
3. **Completing from an editable view?** Copy edited fields (`dueDateTime`, `isAllDay`,
   `repeating`, `repeatingData`, `repeatFrom`) into the `task:` argument first.
4. **Next-occurrence math lives ONLY in astrid-core** (reached via `RepeatingTaskCalculator`) —
   never inline it; a change goes to `astrid-web/types/repeating.ts`, then astrid-core.
5. **API paths are `/api/v1/...` only** (passkeys' `/api/auth/webauthn/*` excepted) — `/api/user/...` and `/api/chat/...` are dead.
6. **Preserve Outbox / offline behavior.** For breaking API changes, add a new version.
7. **Bug fixes are TDD:** RED regression test (name the task id) → green → `npm run predeploy`.
8. **Reuse before you write.** Never inline permission checks or hardcode user-facing
   copy — use the shared filtering/permission helpers in `Astrid App/Core/` and
   `Localizable.strings` keys. Permission decisions and shared strings are a
   cross-platform contract with Web: see
   [astrid-web `docs/PRODUCT_CONTRACT.md`](https://github.com/Graceful-Tools/astrid-web/blob/main/docs/PRODUCT_CONTRACT.md)
   for the permission matrix both platforms must honor and the Web-i18n ⇄
   iOS-`Localizable.strings` key registry. Diverging from it is a bug on whichever
   platform moved. **Fix the pattern, not the place** (ASTRID.md §1): name the pattern and
   every surface that shows it. Fix it in core if the product owns the answer. Otherwise fix the
   one shared view. A fix to one surface names the others in the PR. `scripts/twin-views.json`
   lists the iOS ⇄ Mac twins that `check:contracts` holds together.
9. **astrid-core is worked from here, never waited on Windows for.** Core tasks whose first
   consumer is the Apple apps go on the iOS board. When an Apple task needs a core change, do the
   core half yourself: a core worktree, then a PR, then the pin bump here. See
   `.claude/commands/fixall.md` §astrid-core.

---

## Quick Start

```bash
open "Astrid App.xcodeproj"   # Open in Xcode
npm run predeploy             # Run standard checks before pushing
```

---

## Quality Gates

| Command | What it runs |
|---------|--------------|
| `npm run predeploy:quick` | Version check + localizations + source contracts + brand literals + design budgets + build (no tests) |
| `npm run predeploy` | Quick + partner-brand audit + unit tests (with the per-directory coverage table, failing below `scripts/coverage-floor.json`) + script self-tests + `test:core` — **the standard gate before pushing** |
| `npm run predeploy:full` | Standard + iOS UI tests (mints a per-run test account) + Mac unit tests + Mac UI tests |
| `npm run check:version` | Refuse a `MARKETING_VERSION` the App Store has already released, iOS and Mac (skips offline) |
| `npm run test:scripts` | Self-tests for the shell scripts (`check-version.sh`, `check-app-version-table.sh`, `fixall-loop.sh`, `core/worktree.sh`, `update-web-tooling.sh`, `land-main.sh`, `make-brand-variant.sh` and the brand-variant smoke's checks, `monkey-test.sh`'s verdict, the source-contract rules) |
| `npm run land` | Land local `main` through a PR (main takes no direct push), wait for the required checks, merge, push `iosdev`/`macdev`; `-- --no-build` for main only |
| `npm run heavy -- "<label>" <command…>` | Runs any other heavy command in turn (a raw `xcodebuild`, a web build). See **One heavy step at a time** below; `npm run heavy:status` says who has the turn and who waits |
| `npm run fixall:sign-in` | Save the year-long Claude Code sign-in the scheduled loop uses (make one with `claude setup-token`; it is asked for at a hidden prompt, tried, then kept outside the repo, readable by its owner only). `-- status` says how long is left, `-- remove` goes back to the Mac's own sign-in (ADEV-1719) |
| `npm run fixall:status` | Read-only answer to "status?": the tree lock and unpushed commits, the iOS queue, each Doing task and whether a VALID build carries it, the latest Xcode Cloud runs, how stale the astrid-web tooling checkout is, the loop's last results |
| `npm run test` | Unit tests |
| `npm run test:ui` | UI tests only: the suite, which says what failed, then the monkey, which gates nothing. `-- --only <Class>/<test>` for one, `-- --no-monkey` for the suite alone, `-- --monkey` for the monkey alone (CI runs each as its own step, ADEV-1577). The measuring tools (`UIKitMotionMeasurementUITests`, `ParityTourUITests`) and the 27-minute `LiveConnectionReturnUITests` (live updates after time away) run only by name |
| `npm run test:mac` | Mac unit tests (`Astrid MacTests`), unsandboxed and with coverage against the same floor; never alongside `predeploy`, whose brand audit rewrites the Info.plists |
| `npm run test:mac:ui` | Mac UI tests (`Astrid MacUITests`, monkey excepted), signed in with a per-run test account and checked against the server, run as a re-identified copy (`…Astrid-App.uitest`) so it never touches the installed app's settings (AITD-529); needs developer mode and an unlocked screen |
| `npm run test:core` | The `Packages/AstridCore` Swift tests and a `cargo check` of astrid-core's `crates/astrid-uniffi` at the pin (a missing toolchain is a visible skip) |
| `npm run test:all` | Unit + UI tests |
| `npm run check:localizations` | Validate translations (12 languages) |
| `npm run check:contracts` | Source contracts the compiler cannot check — no `URLSession.shared`, no network client in a view, every key in every language, the Mac entitlement allowlist… (`scripts/check-source-contracts.mjs --list`); a new tree-wide rule goes here, not into a unit test that greps source |
| `npm run check:design` | The design ratchet (AITD-608, ADEV-167): hand-written colours (shorthand `.green` included), font sizes (`.macFont` included), radii, padding, spacing, opacity, line widths, frame sizes, literals equal to a token, shadows, durations, fixed theme picks and hardcoded copy, counted per target against `scripts/design-metrics.budget.json`; fails when a count rises, here and in CI (`ios-tests.yml`). `npm run design:metrics` prints them; `-- --update` lowers the budgets after a reduction (it never raises them) |
| `npm run keyboard:check` | The **web** app's inputs (list quick add, board column add bar, comment and message composers, task title) against a real software keyboard on an iPad and an iPhone simulator (ADEV-984): mints a per-run account, loads the web in the app's Debug-only `WKWebView` with its session cookie, runs `WebKeyboardCheckUITests` — tap, type, field above the keyboard, same list/column showing — and keeps a screenshot per input. `-- --url <server>` for a preview or local build (default production); one `RESULT:` line. **Not a CI gate** and needs a Mac with simulators: run it before handing off web changes to inputs, composers, snap scrollers, the viewport meta or fixed footers |
| `npm run parity:check` | The native app beside the web at the same size and state (ADEV-1018): mints a per-run account, captures each screen in the app, then as the web in the Debug-only web view (full bleed), on an iPhone and an iPad simulator and in the Mac app's window (desktop web), and writes app \| web \| difference with a match score to `test-results/parity-<stamp>/` (`summary.md`, which also lists the differences astrid-core's `design/EXCEPTIONS.md` already agrees to; a new register row is placed in `scripts/parity-exceptions.json`). Screens so far: list, task details and the project board, plus an empty list (all three), and settings, its Agents & Connections page (`agents`), the open sidebar, quick add (typed into, keyboard up), its options sheet, and the assignee, due date, time, repeat and list pickers opened from task details, and My Tasks, on the iPhone and iPad, each in the ocean and dark themes, and in landscape on the iPad, plus the list with its sidebar hidden (`collapsed`) in landscape only (each side is handed the theme; neither follows the system appearance). Two interactions on the iPhone and iPad are filmed: opening a task (`opendetails`) and opening the sidebar (`opensidebar`), written as frames, app above web, with how long each side took to come to rest from the finger lifting (ADEV-1219) and no match score. The Mac part takes over the screen and needs it unlocked. `-- --url <server>`, `-- --only iphone\|ipad\|mac`, `-- --variants dark,dark-landscape`, `-- --screens list,details,board,settings,agents,sidebar,quickadd,options,assignee,due,time,repeat,lists,empty,mytasks,collapsed,opendetails,opensidebar`; one `RESULT:` line. It makes and uses its own "Astrid Parity …" simulators, because CI jobs use "iPhone 17" on the same Mac, and the Mac part waits up to 30 minutes for a running CI job. A screen that fails is captured once more after the others (ADEV-1321). A low score is a finding, not a failure. **Not a CI gate**; needs a Mac with simulators |
| `npm run parity:nightly` | `parity:check` against production, judged and filed (ADEV-1018). The Mac loop runs it once a night, on its first free tick from 02:00 to 06:00. A screen whose match falls 3 points or more below its last accepted score gets one web-board task with the pictures; the lower score is then the accepted one. Screens a device could no longer capture get one task between them (ADEV-1321). The app side is built from `main`. Scores live in `~/Library/Application Support/Astrid/parity-nightly/state.json`. `-- --dry-run` files nothing, `-- --from <test-results/parity-…>` judges a finished run |
| `npm run smoke:brand-variant` | Build a client's brand variant (own identity, non-astrid.cc host) for the simulator in a temporary worktree, check the built app, and launch it (ADEV-109; `--no-launch` to skip the simulator). CI runs it on every push to `main` |
| `npm run build` | Build app (quiet) |
| `npm run build:verbose` | Build app (verbose — for debugging build failures) |

**One heavy step at a time (ADEV-1142).** This Mac runs CI and every agent. Predeploy, the test
suites, builds, the parity and keyboard checks, the core gate and each self-hosted CI job queue for
one turn, first come first served, across every checkout (`scripts/heavy-step.mjs`). A step that has
to wait prints who it is waiting for: that is a queue, not a hang, so leave it running. A turn ends
with its process, even a killed one. The simulators booted during a turn are shut down when it ends,
so one you open by hand meanwhile closes too. A new script that builds or tests calls `heavy_step`
from `scripts/lib/heavy-step.sh`; `scripts/test-heavy-step.mjs` lists them.

For an isolated worktree, set `ASTRID_WEB_DIR` to the paired web checkout for the partner-brand,
keyboard-parity and released-version checks. The audit restores its plist and entitlement changes
when the files still match its output;
if it detects another edit, it fails and keeps the original snapshot for recovery. Run it in an
isolated worktree: edits racing the file checks and writes cannot be protected.
Set `ASTRID_PRESERVE_TEST_RESULTS=1` to skip automatic result-bundle pruning and
`ASTRID_UNIT_TEST_LOG_DIR` to use a private unit-test log directory. For isolated script fixtures,
`ASTRID_KEEP_TEST_FIXTURES=1` retains them under `TMPDIR` for explicit cleanup.

### Test locations

| Type | Path |
|------|------|
| Unit tests | `Astrid AppTests/Tests/UnitTests/` |
| Integration tests | `Astrid AppTests/Tests/IntegrationTests/` |
| Fixtures (`TestHelpers`) | `Astrid AppTests/Tests/Mocks/` |
| Shared test support (`RepositoryLocator`, base classes; both test targets) | `TestSupport/` |
| UI tests | `Astrid AppUITests/` |
| Mac tests | `Astrid MacTests/`, `Astrid MacUITests/` |

### Raw xcodebuild (alternative)

```bash
xcodebuild build -scheme "Astrid App" -destination "platform=iOS Simulator,name=iPhone 17" -quiet
xcodebuild test  -scheme "Astrid App" -destination "platform=iOS Simulator,name=iPhone 17" -only-testing:"Astrid AppTests"   -quiet
xcodebuild test  -scheme "Astrid App" -destination "platform=iOS Simulator,name=iPhone 17" -only-testing:"Astrid AppUITests" -quiet
```

---

## Deployment

**Work lands on `main`. Pushing `iosdev` / `macdev` is what makes a TestFlight build —
and finished work gets pushed without being asked for** (Jon, 2026-09-06).

| Branch | Xcode Cloud workflow | Scheme | Goes to |
|--------|---------------------|--------|---------|
| `main` | *none — no automatic trigger* | — | where work lands |
| `iosdev` | iOS Internal testers | `Astrid App` | TestFlight (internal) |
| `macdev` | Mac app internal testers | `Astrid Mac` | TestFlight (internal) |
| `main` (manual) | iOS Release + Mac Release | both | **App Store submission** |
| `ios-prod` / `mac-prod` | *none — never commit to them* | — | what the App Store is serving |

`ios-prod` / `mac-prod` point at the commit each platform's READY_FOR_SALE build came from, tagged
`ios-v<version>` / `mac-v<version>`. `git log origin/ios-prod..main` is what the next release adds.
Only automation moves them: `scripts/sync-prod-branches.sh` (`npm run prod:sync`) runs on every
`/fixall` tick.

```bash
npm run predeploy                    # 1. Verify (must pass)
git add -A && git commit             # 2. Commit (message includes task id if applicable)
npm run land                         # 3+4. PR → required check → merge → iosdev + macdev
```

**`main` takes no direct push** (ruleset `socket_gate`, 2026-11-27): the required check
`socket / socket-package-gate` runs on pull requests only, so `git push origin main` fails with
GH013. `npm run land` (`scripts/land-main.sh`) pushes main to a branch, opens the PR, waits for
the required checks only, merges with a merge commit (the shas in `**Awaiting build:**` lines stay
real), then pushes `iosdev` and `macdev`. `npm run land -- --no-build` lands main alone.

**Step 4 is not a question.** Jon, 2026-09-06: *"I want to look at work when you are
done. I don't want to tell you to push it so I can look at it and then wait."* A build
he has to ask for is a build he waits for twice — once for the ask to be answered, once
for the run. So finishing ends with the push, and the report says a build is on the way
rather than offering one. Push both dev branches together — they share the `Core/` tree
and drift is hard to see.

**But push ONCE per session, not once per task.** This is the constraint the old
ask-first rule was really protecting: a push used to start four Xcode Cloud runs, and
shipping several fixes an hour apart exhausted the monthly allotment on 2026-08-18,
after which every run was created and cancelled before it started. Batching a session's
work into one push is what keeps that from coming back — so one build carries several
tasks, and the completion reports have to carry the per-task detail instead.

**The two Release workflows are manual-only** (changed 2026-08-27). They no longer
trigger on `main`: an App Store build is started deliberately, from App Store
Connect or via `POST /v1/ciBuildRuns`. Before that change, one push to `main`
started four runs — two TestFlight and two App Store — which is what exhausted
the monthly compute allotment on 2026-08-18 and left every run cancelled for days.

**No `CURRENT_PROJECT_VERSION` bump per push.** It does not name the TestFlight build:
measured 2026-08-18, TestFlight's numbers are the Xcode Cloud RUN numbers (877, 878,
882…) while the repo said 254. Tell Jon the run number or the commit, not the bump.
A version bump belongs to an App Store submission, which is a deliberate act anyway.
Check build status in App Store Connect.

### Local build → App Store Connect (no Xcode Cloud)

When Xcode Cloud can't run — most often its monthly compute allotment is spent and every run is
created then immediately `CANCELED` — build and upload from this machine instead:

```bash
export ASC_ENV_FILE=/path/to/private/credentials.env  # outside this repository
npm run release:ios          # build + sign only, nothing sent to Apple
npm run release:ios:upload   # gate, archive, upload, wait for the build to read VALID
npm run release:mac
npm run release:mac:upload
```

Each run ends with a single `RESULT: OK` / `RESULT: FAILED` line saying what happened. Signing and
the build number are automatic (the external App Store Connect key stands in for the Xcode
account). The credentials file and temporary key must stay outside the repository. **Ask before
an `:upload`** — it cannot be undone. Full procedure:
`.claude/skills/appstore-release/SKILL.md`.

---

## Approvals

**Always ask the user before:** an App Store **submission** — the manual iOS Release /
Mac Release workflows, or a local `:upload` — significant architecture/API changes, or
deleting files. Those reach real users or are hard to undo.

**Autonomous (no approval needed):** code analysis, local builds/tests, implementation,
local commits, documentation updates, and **pushing `main`, `iosdev` and `macdev`**.

**A TestFlight build is how Jon looks at the work, so it is part of finishing, not a
separate request** (2026-09-06). The line is not "how much compute does this spend" but
"does anyone outside see it": an internal build is for looking at, an App Store
submission goes to real users. Spend is handled by batching — one push per session (see
Deployment) — not by waiting to be told.

---

## "Let's fix stuff" (`/fixstuff`) and `/fixall`

When the user says "let's fix stuff" / "just fix stuff" / similar, follow
`.claude/commands/fixall.md` §Interactive mode: pull the iOS queue through the `astrid` MCP
server, present the tasks, ask which to work on, then implement. That file owns the tool
table, the never-the-database rule, the connection troubleshooting, the OAuth-script
exceptions (claim / status / assign), and the per-task process (strategy comment → RED-GREEN
TDD with a task-id-linked test → gates → completion report → mark complete).

**`/fixall` also runs unattended on a schedule.** The `cc.astrid.fixall` LaunchAgent
(`scripts/launchd/cc.astrid.fixall.plist.template`, rendered and installed by
`scripts/launchd/install.sh` — no path in git names a machine) fires one pass
every five minutes except `:15`/`:45`, the Copilot GitHub workflow's minutes, and chains the next run at once after one that did work — through
`scripts/fixall-loop.sh`, which skips the tick when the working-tree lock is held, someone is
working this Mac (a live session in either repo, or `npm run fixall:pause` in astrid-web), the tree is
dirty, or the queue is empty — that last one checked with a single HTTP request before any
session starts, so a quiet tick costs nothing. A run is bounded by both a wall-clock watchdog
and `--max-budget-usd`. Three skips in a row on a dirty tree or the wrong branch posts once to
the iOS list chat, and a run that hands back a dirty tree is `RESULT: FAILED`, not `OK` —
a correct one-tick skip used to become an invisible 12-hour stall (AITD-426). About every 25 minutes, session or not, the tick also runs `scripts/close-built-tasks.mjs`, which completes Doing tasks once a VALID TestFlight build carries the commit named in their `**Awaiting build:**` comment. Before this, tasks sat in Doing whenever the queue was quiet. It also runs `scripts/wake-unblocked-tasks.mjs`, which moves a Waiting task back to Ready once everything it waits on is done (the server's settle job is a dry run). `npm run fixall:loop` runs one pass by hand; the log is
`~/Library/Logs/astrid-fixall.log`. The existing launcher belongs on the dedicated Apple
device, not the coordinating Mac. Its durable run journal retries interrupted bookkeeping
before checking for new work, and the node shim forwards stop signals through workload
cleanup. Tooling-path configuration, ordinary-comment handback/resume prerequisites, recovery
details and on-device rollout checks live in `.claude/commands/fixall.md`.

**The scheduled loop works in its own worktree, `../astrid-ios-loop`** (ADEV-681), never in
`~/mycode/astrid-ios`. An interactive session that ended on a feature branch with uncommitted
edits stalled the loop for a night. In that tree, *main* means the branch `fixall-loop`, and the
loop exports it as `ASTRID_FIXALL_MAIN_BRANCH`. Git checks a branch out in one tree only, and the
interactive checkout usually holds `main`. So a scheduled run:

- branches from `$ASTRID_FIXALL_MAIN_BRANCH` and merges task branches into it, never `git checkout main`;
- lands with `npm run land`, which lands that branch through the same PR to `origin/main`;
- returns with `cd ../astrid-ios-loop` after each `cd ../astrid-web && …` helper, not `cd ../astrid-ios`.

`FIXALL_LOOP_TREE=` (empty) runs the loop in place. The first build in a fresh loop tree is slow,
and it can hit the SwiftPM artifact lock that fresh worktrees hit.

**Run summaries go to the iOS list's Astrid chat, not to chat here** — per-task detail stays in
each task's completion comment, and the terminal gets one `RESULT:` line. See
`.claude/commands/fixall.md` §Reporting.

## Documentation map

| File | Purpose |
|------|---------|
| **[ASTRID.md](./ASTRID.md)** | **Architecture + all AI-agent contracts (read first)** |
| [README.md](./README.md) | Project overview and setup |
| [CONTRIBUTING.md](./CONTRIBUTING.md) | Contribution guidelines |
| `docs/API_ENDPOINTS.md` | Every API path the app calls (test-gated) |
| `docs/API_CONTRACT.md` | Wire shapes, SSE events, errors, versioning policy |
| `docs/LOCAL_FIRST_PATTERN.md` | Outbox mechanism + cache invalidation |
| `docs/SYNC_ARCHITECTURE.md` | External sync providers |
| `docs/CORE_MIGRATION.md` | Moving the Apple apps onto astrid-core: state, findings, what's left |
| `docs/MAC_SIGNING.md`, `docs/MAC_DISTRIBUTION.md` | Mac signing / passkeys; release channels |
| `docs/BRAND_VARIANT.md` | Building a brand as its own app: `make-brand-variant.sh`, the profile's `ios` block |
| `docs/NETWORK_POLICY.md` | What the app connects to — the policy a partner running the stock app on their own server reviews; enforced by `check:contracts` (`talks-only-to-its-server`) |
| `docs/MANAGED_CONFIG.md` | Device management keys (`serverURL`, `serverLocked`) that preset and lock the server |
| `docs/archive/` | Point-in-time reviews and the original Mac plan; history only |
| [`../astrid-web/docs/WEEKLY_DEEP_REVIEW.md`](../astrid-web/docs/WEEKLY_DEEP_REVIEW.md) | Weekly cross-repo deep review — driven from this board by a repeating Astrid task (`/weekly-deep-review`) |
| `docs/GOOGLE_OAUTH_SETUP.md`, `docs/SHARE_EXTENSION_SETUP.md`, `docs/XCODE_SETUP.md` | Setup guides |

Each fact has one home: gate commands, test locations, branches and approvals live here;
architecture in ASTRID.md; API paths in API_ENDPOINTS.md; the queue workflow in
`.claude/commands/fixall.md`. Other files point, they do not repeat.

---

*This file is for every CLI agent; [AGENTS.md](./AGENTS.md) points Codex here.
All architecture lives in [ASTRID.md](./ASTRID.md) — do not duplicate it here.*

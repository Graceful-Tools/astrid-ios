# Astrid iOS — Single Source of Truth for AI Agents

*Read by **every** AI agent (Claude Code, Codex, and others) working in this repo.*

This file owns **all** architecture, control points, and cross-platform contracts.
[CLAUDE.md](./CLAUDE.md) (Claude Code) and [AGENTS.md](./AGENTS.md) (Codex) are thin
operational adapters — they hold commands and workflow, and they point here for
everything else. **When architecture changes, change it HERE and nowhere else.**
Duplicating architecture into the adapters is how this repo drifted before.

**Read this file before you touch code that involves:** tasks, task completion,
repeating tasks, the Outbox, external sync, chat, list members, or any API call.

---

## 0. Non-negotiable rules

Violating any of these has caused a shipped regression. If you read nothing else, read this.

1. **All backend writes go through the service layer.** Never call `AstridAPIClient`
   directly from a view, timer, notification handler, or sync worker. If a service
   lacks the method you need, add it to the service first. (See §2.)
2. **Complete a task ONLY via `TaskService.completeTask(...)`.** Never
   `updateTask(completed: true)` — that path skips repeat rollover. (See §4.)
3. **When completing from a view that lets the user edit fields first**, copy the
   edited fields (`dueDateTime`, `isAllDay`, `repeating`, `repeatingData`, `repeatFrom`)
   into the `task:` argument before calling `completeTask`, so rollover anchors on
   what the user sees, not stale cache. (See §2, §4.)
4. **Next-occurrence math lives ONLY in astrid-core** (`repeating`), reached through
   `RepeatingTaskCalculator` / `CoreRules`. Never inline pattern math. A change goes to
   `astrid-web/types/repeating.ts` first, then astrid-core, then the pinned core. (See §4.)
5. **Preserve offline behavior.** Every write journals through astrid-core's Outbox (via the
   services); local-first caching and dedup must keep working. Don't bypass it. (See §3.)
6. **All API paths are versioned `/api/v1/...`** (sole exception: passkeys'
   `/api/auth/webauthn/*`, which has no v1 route). There are no `/api/user/...` or
   `/api/chat/...` paths in this app — those are dead. (See §7 for the list.)
7. **TDD for bug fixes:** write a RED regression test naming the task id, watch it
   fail, then make it green. Run `npm run predeploy` before declaring a task done.
8. **For breaking API changes, add a new app/API version** — keep the existing
   version working. Never break the deployed contract.
9. **`AstridAPIClient` is the HTTP client. New endpoints go there, always.** It is the
   only one: the legacy `APIClient` + `APIEndpoint` pair was deleted in AITD-504. Do not
   bring a second client back. (Decided by Jon 2026-08-15, task `b1a05e99`. See §2a.)

---

## 1. Agent Working Agreements

Distilled from recurring friction. Applies to every agent.

- **TDD, minimal change.** RED test first, then implement to green. Prefer the
  smallest behavior-preserving change; over-eager "clean" rewrites have broken
  existing tests. All tests pass before a task is complete.
- **Fix the pattern, not the place** (Jon, 2026-12-18; canonical in astrid-web
  `docs/FIXALL_WORKFLOW.md` → *Fix the pattern, not the place*). Before a fix or a feature,
  name the pattern: quick add, a task row, a board card or column, a field picker, a surface
  header, an empty state, a detail row. List every surface that shows it: list, board,
  project, task details, iOS, Mac, the share extension. Then fix it in the first home that fits:
  1. **astrid-core**, when the answer is the product's (what shows, in what order, the default,
     who may, the words, the size or colour). If core already answers it, call core and delete
     the Swift copy.
  2. **The one shared view** every surface on this platform uses. If each surface has its own,
     that is the bug: make the one view first, then fix it once.
  3. **This surface alone**, only when the difference belongs to the platform. Then the PR
     names the other surfaces and says why they stay as they are.

  `scripts/twin-views.json` lists the iOS and Mac views that still draw one pattern twice.
  `check:contracts` (`twins-change-together`) fails a change to one side of a twin unless the
  other side changes too, or the twin's `platform` list gains a line that says why the
  difference belongs to the platform. The twin budget only goes down: merge a twin into one view,
  delete its entry and lower the budget.

  **A list and a project are two sources for one settings pattern** (Jon, 2027-01-01). Write a
  settings section once, for a `SettingsSubject`, and say whom it serves in `settingsViews` in
  the same file (`settings-views-say-whom-they-serve`).
- **Task tooling:** when filing/updating Astrid tasks via the `astrid-web` scripts,
  use the **`listIds`** array field (not `listId`), and confirm **list ID vs task ID**
  before closing a task — the wrong field orphans tasks and causes `400`s on comment
  posts. The iOS To-do list id is `aa41c1a3-bd63-4c6d-9b87-42c6e0aafa36`.
- **Communication:** lead with the outcome, then detail. Keep turns short during
  long builds/multi-file work — overlong turns have truncated sessions.
- **Per-task process** (canonical, cross-repo): post a strategy comment → RED-GREEN-refactor
  TDD with a task-id-linked regression test → run quality gates → post a completion
  report → then mark complete. Full flow: `astrid-web/docs/FIXALL_WORKFLOW.md`.

---

## 2. Canonical Control Points (the service layer)

Every write to a backend-backed resource flows through a service. For tasks, lists, comments
and chat the service is a face over astrid-core (`AppCore.shared.session`,
`docs/CORE_MIGRATION.md`): the core holds the cache, the Outbox journal, sync, the live stream
and the dedup; the service keeps the `@Published` state the views bind to and reads it back when
the core says something moved. That shared core is how iOS, Mac and Windows stay aligned with
the web's logic contract.

**Rule of thumb:** if a service lacks the method you need, add it there first. A one-off
direct `AstridAPIClient` call from a view is exactly how we shipped the weekly-M/W/F
completion regression, the on-device-AI-skips-rollover bug, and the offline-member-mutation
loss bug.

| Domain | Canonical service | Entry point(s) | Notes |
|--------|-------------------|----------------|-------|
| Tasks (CRUD) | `TaskService` | `createTask`, `updateTask`, `deleteTask`, `copyTask` | astrid-core: cache, journal, sync. Every write posts `LocalMutation` (nudges Google/GitHub). |
| Task completion (incl. repeat rollover) | `TaskService.completeTask` | See §4 for all entry points. | MUST go through this — never `updateTask(completed: true)`. |
| Lists | `ListService` | `createList`, `updateList`, `deleteList`, `toggleFavorite`, `fetchLists` | astrid-core; every list edit is journaled. |
| List members (add / role / remove) | `ListMemberService` | `addMember`, `updateMemberRole`, `removeMember`, `cancelInvitation` | astrid-core; sent at once so a refusal shows, queued only when the network fails (D31). |
| Comments | `CommentService` | `createComment`, `updateComment`, `deleteComment` | astrid-core; a picture's upload and its comment are one journaled chain. |
| Chat | `ChatService` | `sendMessage`, `deleteMessage`, `getAIAssistantSettings`, `postAgentResponse` | astrid-core for channels, messages, sends and paging; AI-assistant helpers cached (60s TTL). |
| Attachments | `AttachmentService` | `saveLocallyAndUploadAsync`, … | |
| User smart-task settings | `UserSettingsService` ↔ `AstridAPIClient.getSmartTaskSettings` / `updateSmartTaskSettings` | `/api/v1/users/me/settings` | UserDefaults-first, 300ms debounce to server. |
| My Tasks preferences | `MyTasksPreferencesService` → core `refreshMyTasks` / `setMyTasksFilters` | `/api/v1/users/me/my-tasks-preferences` | UserDefaults-first, 300ms debounce; deliberately not queued offline. |
| Reminder settings | `ReminderSettings.save` → core `updateReminderSettings` | `/api/v1/users/me/settings` | UserDefaults-first, journaled; quiet hours off are sent as `null`. |
| Reminder/notification completion | `ReminderPresenter` → `TaskService.completeTask(task:)` | Pass `task:` so rollover doesn't depend on cache state. |
| Apple Reminders sync | `AppleRemindersService` → `TaskService.completeTask(task:)` | |
| On-device AI complete action | `AppleFoundationModelService` → `TaskService.completeTask` | Must NOT use `updateTask(completed: true)`. |

`TaskService.completeTask` signature:
`completeTask(id:completed:task:timerDuration:lastTimerValue:source:completedAt:)`.

**Detail-view-style callers** (any view where the user edits fields before confirming
completion/submit/save): propagate ALL edited fields — at minimum `dueDateTime`,
`isAllDay`, `repeating`, `repeatingData`, `repeatFrom` — into the `task:` argument
before calling `completeTask` / `updateTask`. Otherwise rollover anchors on stale values.

**Alignment with web:** the service layer is the boundary that keeps iOS aligned with
the reference implementation in `astrid-web`. When you add a field to a request/response
on one platform, mirror it on the other. `CanonicalControlPointsTests` locks down the
JSON wire shape of shared types (`MyTasksPreferences`, `UserSettings`) so silent drift
fails a unit test instead of shipping.

---

## 2a. Which HTTP client (decided, task `b1a05e99`)

**`AstridAPIClient` is the one.** Every new endpoint goes there. `APIClient` and its
`APIEndpoint` enum were the legacy second client; they are gone (AITD-504, 2026-10-16).

Two clients were live at once, so "where does a new endpoint go" had two answers and the
real answer was whichever the neighbouring code happened to use. The tie was not broken
on versioning — **both are entirely on `/api/v1`**; the `/api/user/...` migration finished
long ago — but on weight: `AstridAPIClient` carries every current path, against eight
paths for the legacy client, used by four services (`AuthManager`, `AccountService`,
`AttachmentService`, `ProfileCache`). The 28 `APIEndpoint` cases nothing constructed were
deleted on 2026-09-13; what remains is exactly what the legacy client still sends.

**The cost of this choice, stated plainly:** `APIEndpoint` was the more readable shape —
one enum listing every endpoint with its method and body type, checkable against the API
contract at a glance. `AstridAPIClient` spends its paths as inline string literals across
1,500+ lines, so "which endpoints exist" is something you learn by reading. That is a real
loss, and pretending otherwise is how it stays lost.

**What replaces it:** `docs/API_ENDPOINTS.md` lists every path the app calls, generated
from the source and guarded by `APIEndpointInventoryTests` so it cannot silently rot. Web
can read that file; it could never read a Swift enum.

**Done** (AITD-504; `2023c90f` had been closed with no commit): the last legacy calls —
Apple / Google sign-in, sign-up, session, sign-out, profile, account and upload — moved to
`AstridAPIClient` (`+Auth`, `+Account`), and both files were deleted. The one behaviour that
moved with them is `SessionCookieCapture`: sign-in calls pass `capturesSession: true`, because
the server returns the session as Set-Cookie and nothing else stores it.
`LegacyAPIClientRetiredTests` keeps the second client from coming back.

Still open: Jon's follow-up — a shape with better readability than inline strings. File it
when wanted.

---

## 3. The Outbox (the only write path)

All backend writes for **tasks, lists, comments, chat sends, attachment uploads, members,
blockers and settings** journal
through astrid-core's Outbox (`outbox::journal` / `runner` / `handlers` in
https://github.com/Graceful-Tools/astrid-core), reached through the services. The Swift runner
is gone; `Core/Outbox/` keeps only the reader `CoreUpgrade` uses to move a pre-core
`outbox.json` into the core's journal on first launch.

- Entries carry a `clientRequestId` (server-side idempotency), retry with backoff, and
  dead-letter on permanent errors (surfaced in Settings → Outbox, with a retry). No network and
  no session (401) are neither: the write waits, attempts untouched, until
  `AppCore.networkRestored()` — which the app calls on network return, sign-in and wake.
- A write waits for an older entry that has still to produce a temporary id it names (a photo
  comment for its upload, a comment for its offline-created task).
- The core's SQLite cache is the reconcile store for everything it journals; Core Data remains
  only as the one-time upgrade seed.
- Sign-out closes the core's session first (in-flight passes finish or are cut off), then wipes
  the cache, the journal and the attachment cache, and drops the live stream.

Details: `docs/LOCAL_FIRST_PATTERN.md`.

---

## 4. Repeating Tasks

**Single source of truth for next-occurrence math:** astrid-core's `repeating` module,
fixture-locked against `astrid-web/types/repeating.ts` + `astrid-web/lib/repeating-task-handler.ts`.
`RepeatingTaskCalculator` (`Astrid App/Utilities/RepeatingTaskHandler.swift`) is a thin Swift
facade over `CoreRules` and holds no pattern logic of its own.

**Production entry point:** `TaskService.completeTask(...)` → the core's `completeTask` command
(rule `repeating::completion`). Swift holds no rollover entry of its own — do NOT add one
(AITD-532 deleted `TaskService.calculateNextOccurrence`, an uncalled second copy). A prior inline
version ignored `weekdays`, `monthRepeatType`, `monthWeekday`, and yearly `month`/`day`, breaking
weekly M/W/F rollover.

**A board whose series spawns is the one exception to "rolls forward"** (AITD-491, astrid-core
CONTRACTS D51). Where `list.supports.repeatMode` is `spawn` — a GitHub Projects board — the core
sends a plain completion and leaves the task completed; the server makes the next occurrence as a
new task carrying `previousOccurrenceId`, and it arrives like any other. No caller chooses this:
it is the same `completeTask`, and `TaskList.spawnsNextOccurrence` is only for a view that needs
to say so. Task details link the chain both ways through `TaskOccurrences.links` (Core) — the server
only names the previous occurrence, so "next" is the loaded task that points back.

**Every completion entry point in the app** (keep this list in sync when you add one):

| Caller | File |
|--------|------|
| Task list checkbox | `Views/Tasks/TaskListView.swift` |
| Task detail checkbox | `Views/Tasks/TaskDetailViewNew.swift` (`toggleCompletion`) |
| Timer finished | `Views/Tasks/TaskTimerView.swift` |
| Reminder popup "Done" | `Core/Notifications/ReminderPresenter.swift` |
| Subtask checkbox | `Views/Tasks/SubtasksSectionView.swift` |
| Board card checkbox | `Views/Board/BoardTaskCardView.swift` |
| Apple Reminders two-way sync | `Core/Services/AppleRemindersService.swift` |
| On-device AI "complete" AND "update→completed" actions | `Core/Services/AppleFoundationModelService.swift` (`executeCompleteAction` and `executeUpdateAction`'s `completed` case — never `updateTask(completed:)`) |
| Google Tasks inbound (pull / drift / backfill) | astrid-core's `syncExternal` pass (AITD-463), scheduled by `Core/Sync/GoogleTasksSyncService.swift` |
| GitHub Issues inbound (pull / drift / backfill) | `Core/Sync/GitHubSyncService.swift` |

**When changing pattern logic:**
1. Change `astrid-web/types/repeating.ts` first (web is canonical).
2. Regenerate astrid-core's fixtures and port the change there, test-first.
3. Bump the pinned core (`core/Cargo.toml`) and rebuild the XCFramework
   (`docs/CORE_MIGRATION.md` §Commands).
4. Add tests at BOTH levels:
   - `RepeatingTaskCalculatorTests` / `CustomRepeatingPatternTests` — calculator in isolation.
   - `testTaskService_*` cases in `CustomRepeatingPatternTests` — the production completion
     path, so isolation-only tests don't mask a broken wire-up.
5. Multi-step progression tests (walk 6+ completions) surface bugs single-step tests miss.

**Key files:**

| File | Purpose |
|------|---------|
| astrid-core `crates/astrid-core/src/repeating/` | The math (canonical on Apple, Windows) |
| `Astrid App/Utilities/RepeatingTaskHandler.swift` | `RepeatingTaskCalculator` — facade over `CoreRules` |
| `Astrid App/Core/Services/TaskService.swift` (`completeTask`) | Production entry point — sends the core's `completeTask` |
| `Astrid App/Models/Task.swift` (`CustomRepeatingPattern`) | Pattern model; `nonisolated` so Codable round-trips through `CDTask` |
| `Astrid AppTests/Tests/UnitTests/RepeatingTaskCalculatorTests.swift` | Calculator unit tests |
| `Astrid AppTests/Tests/UnitTests/CustomRepeatingPatternTests.swift` | Round-trip + multi-step tests |
| `Astrid AppTests/Tests/UnitTests/CompleteTaskRolloverTests.swift` | `completeTask` rolls a repeating task (the production path) |

---

## 5. Completion metadata & subtasks

- Tasks carry `completedAt` (real completion time, backdatable by sync) and
  `completedSource` (`astrid|google|github|apple`). The recently-completed window
  prefers `completedAt`; task detail shows "Completed via …" for non-Astrid completions.
- **Subtasks:** `parentTaskId` self-relation (SetNull on parent delete), inherit the
  parent's lists, complete via `TaskService.completeTask` per subtask, display per the
  synced `subtaskDisplay` setting with depth-capped indentation. Map to Google Tasks
  `parent` and GitHub sub-issues 1:1.
- Inbound completion from any provider ALWAYS routes through
  `TaskService.completeTask(task:source:completedAt:)`.

---

## 6. External sync providers

`Astrid App/Core/Sync/` mirrors content two-way with **Apple Reminders, Google Tasks,
and GitHub Issues** (client-side passes; server stores links/tokens and proxies via
`astrid-web /api/v1/sync/*`; GitHub webhook → SSE `external_sync_refresh` nudge).
**Google's pass is astrid-core's** (`syncExternal`, AITD-463), with its deletion ledger:
`GoogleTasksSyncService` only owns the connection, links and mode and decides when a pass
runs. GitHub and Apple Reminders are still Swift workers.

All decision logic lives in pure, unit-tested planners (the list is in
`docs/SYNC_ARCHITECTURE.md` §Pure, tested planners). Sign-out resets all provider state
(`SyncStateReset`, tested); any new persisted sync key must be added there.

Details: `docs/SYNC_ARCHITECTURE.md`.

---

## 7. Chat & Agent Features

Every list (including My Tasks) has a chat channel via the header chat toggle. Chat
supports @mentions (`@[Name](id)`), #list / !task refs (`#[Name](id)`, `![Name](id)`),
file attachments (offline-queued), AI agent responses (@mention Astrid or a configured
agent; server-side `processAstridMessage`), and real-time updates (astrid-core's live stream; `ChatPollingPolicy` polls a panel only while the stream is down, not while it is paused because nobody is using the app).

**Key files:**

| File | Purpose |
|------|---------|
| `Views/Chat/ChatPanelView.swift` | Container with channel resolution |
| `Views/Chat/ChatInputView.swift` | Rich input with @/#/! autocomplete + attachments |
| `Views/Chat/ChatMessageBubble.swift` | Message rendering with agent indicators |
| `Views/Chat/ChatMessageListView.swift` | Scrollable list with pagination |
| `Views/Chat/ChatToggleView.swift` | Header toggle (tasks ↔ chat) |
| `Core/Services/ChatService.swift` | Face over astrid-core: channels, messages, sends, paging, typing |
| `Models/ChatMessage.swift` | ChatChannel + ChatMessage domain models |
| `Models/DTOs/ChatDTOs.swift` | API request/response types |

**Who answers Messages (ADEV-1286):** the person picks "Astrid runs it" or "I run it" in Agents &
Connections (`MessagesRunnerSection`, offered only when the server sends `modes.astrid`). With
"I run it" their own computer answers, so `OnDeviceAstrid.Device.current` never answers here; the
question still goes to the server, which calls no provider. The line under a conversation is
`ChatService.statusLine(channelId:)`, drawn by `ChatStatusLineView` on every platform: set when a
message is sent, then the server's saved state (`chatComputer`), then typing events.

**Whether a message is hers is decided once, by the core, as it is sent (ADEV-1562):** a mention,
My Tasks, a list with one person in it, or the message right after a question of hers.
`ChatService.sendMessage(askAstrid:)` returns that decision (`Sent.astridReply`), and
`OnDeviceAstrid.answerIfChosen` acts on it. Never ask the `astridReply` rule from Swift: it needs
accounts only the core holds, and a second answer that differs is two replies, or none.

**API endpoints** (all `/api/v1/…`):

| Endpoint | Method | Purpose |
|----------|--------|---------|
| `/api/v1/chat/computer` | GET | The person's own computer and their open messages (through astrid-core) |
| `/api/v1/chat/channels` | POST | Get or create channel for list/virtual key |
| `/api/v1/chat/channels/{id}/messages` | GET | Paginated messages (cursor-based) |
| `/api/v1/chat/channels/{id}/messages` | POST | Send message (optional fileId + attachment fields) |
| `/api/v1/users/me/available-agents` | GET | AI agents for @mention |
| `/api/v1/users/me/ai-preferences` | GET/PATCH | Default agent preferences |

**Attachment upload flow:**
1. User picks photo/document → `AttachmentService.saveLocallyAndUploadAsync(context:)`
   stages it locally under a temp id (its thumbnail is drawn under that id at once).
2. `ChatService.sendMessage(fileId:)` hands the staged file to the core's `sendChatMessage`,
   which copies it, journals the upload (context `{"listId"}` for a list channel,
   `{"channelId"}` for a virtual one) and the message after it; the message waits for the
   upload and goes with the real file id.
3. The server's copy replaces the optimistic message by `clientRequestId`, whichever path
   brings it first (live stream, page, delivery).

**Offline support:** the core's cache and journal — a message sent offline is in the transcript
at once and keeps its place; paging prunes only within a page's time window (AITD-354). Delete is
local-only (chat has no server delete) and withdraws a message not yet sent.

---

## 8. Cross-platform contracts to preserve

| Contract | Canonical (web) | iOS mirror | Test |
|---|---|---|---|
| Repeating task rollover | `astrid-web/types/repeating.ts` | astrid-core `repeating`, via `RepeatingTaskCalculator` / `CoreRules` (facade) | `CustomRepeatingPatternTests`, `RepeatingTaskCalculatorTests` |
| All-day task date handling (UTC midnight, Google Calendar / RFC 5545) | `astrid-web/lib/date-comparison.ts`, `date-filter-utils.ts` | `Task.isDueToday` / `Task.isOverdue` in `BadgeManager.swift`; a list's due-date filter is astrid-core's `rowsForList`, asked through `ListRowsModel` (AITD-460) | `AllDayTimezoneTests` |
| List role / permission (listMembers is source of truth — legacy `admins[]`/`members[]` arrays are NOT populated by the endpoints iOS consumes and must NOT be branched on) | `astrid-web/lib/list-permissions.ts` (`getUserRoleInList`) | `TaskList.role(for:)`, `TaskList.isMember(userId:)`, `TaskList.canUserSaveServerSettings()`, `ListPermissions` | `ListPermissionsContractTests` |
| Empty list / project message (one `empty.*` key per kind of list, no completed-task threshold; iOS, Mac and the project view) | astrid-core `emptyState` rule (`crates/astrid-rules/src/empty_state.rs`, ADEV-945) | `EmptyListCopy` (`Core/Lists/EmptyListCopy.swift`) says what the surface is, `CoreRules.emptyState` decides (ADEV-958) | `SurfaceRulesTests` (core fixtures), `EmptyListCopyTests` |
| Surface header order (list, project, Mac title bar: viewSwitch, funnel, gear; iOS wins on which controls show, divergences listed in the file) | astrid-core `surfaceHeader` rule (`crates/astrid-rules/src/surface_header.rs`, ADEV-945) | `SurfaceHeaderPlan` (`Core/Lists/SurfaceHeaderPlan.swift`) maps each core id onto the platform's own control; `TaskListView`, `ProjectTasksView`, `MacListChrome.titleBarGroups` draw in its order (ADEV-958) | `SurfaceHeaderPlanTests`, `MacSurfaceHeaderTests` |
| Preferences + settings wire shape (`/api/v1/users/me/my-tasks-preferences`, `/api/v1/users/me/settings`) | web endpoints under `app/api/` | `MyTasksPreferences`, `UserSettings` structs | `CanonicalControlPointsTests` |
| Keyboard shortcuts (bare-key scheme + input/modal guard) | `astrid-web/hooks/useKeyboardShortcuts.ts` (`KEYBOARD_SHORTCUTS`) | `Astrid Mac/Keyboard/KeyboardShortcuts.swift` (`KeyboardShortcuts`/`KeyboardShortcutHandler`) | `KeyboardShortcutsParityTests`, `KeyboardShortcutHandlerTests` |
| The "Filtered" line under the header (list, project and My Tasks, in list and board view): which filters are on, and Clear, which keeps the sort (ADEV-1708). The header's filter and settings buttons look and read the same with filters on (ADEV-1165, ADEV-1556) | core `filteredLine` / `clearFilters` (`docs/CONTRACTS.md`, ADEV-1706; D76: the board follows the list's filters, minus completion) | `FilteredLineRule`, drawn by `FilteredLineBar` on iOS and Mac; Hide is `FilteredLineVisibility`, per list, project or My Tasks on this device, until the core's `filteredLineHidden` says a filter was added or changed (ADEV-1754), and a refresh shows the line for a moment (ADEV-1740); a list clears through `ListService.clearFilters`, a project through `ProjectBoardRowsService.clearFilters`, My Tasks through `MyTasksPreferencesService.clearFilters`, and the Sort & Filters forms' Clear is the same | package `FilteredLineTests`, `FilteredLineRuleTests`, `FilteredLineVisibilityTests`, `FilteredLineUITests` |

**Cross-repo change order:** make the web API change first, deploy it, then update iOS
to consume it. For breaking changes, add a new API/app version and keep the old one working.

---

## 9. macOS app (Astrid Mac)

A native macOS target (`Astrid Mac`) shares the iOS **service layer** — it compiles
`Astrid App/{Core,Models,Extensions,Utilities}` (the services, Networking, Auth, Sync, the
CoreUpgrade seed readers) into the Mac target and links `Packages/AstridCore`. The engine —
cache, Outbox, sync, the live stream, the rules — is astrid-core (`docs/CORE_MIGRATION.md`). **Everything in this file
applies verbatim to Mac**: same Canonical Control Points (§2), same Outbox (§3), same repeating
contract (§4). Mac adds **no** business logic — Mac-only code is the app shell + presentation.

- **Sharing mechanism:** file-level membership exceptions in `project.pbxproj` (directory
  exclusions are ignored by `xcodebuild`). UI-heavy `Views`/`ViewModels` and UIKit-only files
  are excluded; platform differences route through `Astrid App/Core/Platform/Platform.swift`
  (`PlatformImage`/`PlatformApplication`/`Haptics`/`presentationAnchor`/…).
- **Keyboard:** the bare-key scheme mirrors web (contract row in §8) — a shared muscle-memory
  contract, not Mac ⌘-defaults. ⌘-menu items are additive only.
- **Build/verify:** `xcodebuild -scheme "Astrid Mac" -destination "platform=macOS"` (builds on
  My Mac; no simulator). iOS still gates via `npm run predeploy`.
- **Signing, Sign in with Apple, passkeys:** `docs/MAC_SIGNING.md`; release channels: `docs/MAC_DISTRIBUTION.md`.
  The original plan and M0 notes are in `docs/archive/`.
- **Known debt:** the exclusion list is brittle (a new iOS View breaks the Mac build until
  excluded) — the planned fix is a separate shared-Swift package. (`Packages/AstridCore` is the
astrid-core bridge — XCFramework, UniFFI bindings, `CoreSession`/`CoreRules` — not that package.)

---

## References

- [CLAUDE.md](./CLAUDE.md) — Claude Code operational adapter (commands, deploy, approvals)
- [AGENTS.md](./AGENTS.md) — Codex entry point; a pointer to CLAUDE.md
- [README.md](./README.md) — project overview and setup
- `docs/API_ENDPOINTS.md` — every API path the app calls (test-gated)
- `docs/API_CONTRACT.md` — wire shapes, SSE events, errors
- `docs/LOCAL_FIRST_PATTERN.md` — offline-first / Outbox architecture
- `docs/SYNC_ARCHITECTURE.md` — external sync providers
- `docs/CORE_MIGRATION.md` — moving the Apple apps onto astrid-core: state, findings, what's left
- `docs/MAC_SIGNING.md`, `docs/MAC_DISTRIBUTION.md` — Mac signing / passkeys; release channels
- `docs/GOOGLE_OAUTH_SETUP.md`, `docs/SHARE_EXTENSION_SETUP.md`, `docs/XCODE_SETUP.md`
- `astrid-web/docs/FIXALL_WORKFLOW.md` — canonical cross-repo per-task process
- `astrid-web/ASTRID.md` — web-side project context

---

*Architecture lives here. The adapter ([CLAUDE.md](./CLAUDE.md); [AGENTS.md](./AGENTS.md) points
to it) holds only commands and workflow. Keep it that way.*

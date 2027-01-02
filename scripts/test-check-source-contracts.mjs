// Self-tests for scripts/check-source-contracts.mjs (AITD-533), run by `npm run test:scripts`.
//
// A rule that has quietly stopped matching anything passes forever, which is worse than having
// no rule. So every rule gets a fixture tree that MUST trip it, alongside the real checkout,
// which must not.

import assert from 'node:assert/strict'
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { vendored } from './core/vendor-strings.mjs'
import { coreWordViolations, LANGUAGES, macHelperLiteralViolations, macLiteralViolations, rules, runRules, settingsViewViolations, twinViolations } from './check-source-contracts.mjs'

const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..')
const STRINGS = 'Astrid App/Resources/Localizations'

const made = []
process.on('exit', () => { for (const dir of made) fs.rmSync(dir, { recursive: true, force: true }) })

/** A temporary tree holding exactly `files` (path → contents), removed when the run ends. */
function fixture(files) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'source-contracts-'))
  made.push(root)
  for (const [rel, text] of Object.entries(files)) {
    fs.mkdirSync(path.join(root, path.dirname(rel)), { recursive: true })
    fs.writeFileSync(path.join(root, rel), text)
  }
  return root
}

const plist = (entries) => `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>${Object.entries(entries).map(([k, v]) => `<key>${k}</key>${v}`).join('')}</dict></plist>`

/** All twelve string files, each holding `entries` (key → value), with per-language overrides. */
function strings(entries, overrides = {}) {
  const out = {}
  for (const lang of LANGUAGES) {
    const merged = { ...entries, ...(overrides[lang] ?? {}) }
    out[`${STRINGS}/${lang}.lproj/Localizable.strings`] = Object.entries(merged)
      .filter(([, v]) => v !== null).map(([k, v]) => `"${k}" = "${v}";`).join('\n') + '\n'
  }
  return out
}

const violations = (root, id) => runRules(root, [id])[0].violations

// ─── The real tree ──────────────────────────────────────────────────────────────────────────────

test('every contract holds on this checkout', () => {
  const broken = runRules(repo).filter((r) => r.violations.length)
  assert.deepEqual(broken.map((r) => `${r.id}: ${r.violations.map((v) => `${v.file}:${v.line} ${v.message}`).join('; ')}`), [])
})

test('every rule has a fixture below', () => {
  const covered = new Set(Object.keys(trips))
  assert.deepEqual(rules.map((r) => r.id).filter((id) => !covered.has(id)), [])
})

// ─── One fixture per rule that must trip it ─────────────────────────────────────────────────────

const view = (body) => `struct V: View {\n    var body: some View {\n        ${body}\n    }\n}\n`

const trips = {
  'mac-target-uikit': () => fixture({
    'Astrid App.xcodeproj/project.pbxproj': [
      '\t\tCBFACADE0000000000000001 /* Exceptions for "Astrid App" folder in "Astrid Mac" target */ = {',
      '\t\t\tisa = PBXFileSystemSynchronizedBuildFileExceptionSet;',
      '\t\t\tmembershipExceptions = (',
      '\t\t\t\tViews/IOSOnly.swift,',
      '\t\t\t\tViews/Chat,',
      '\t\t\t);',
      '\t\t};',
    ].join('\n') + '\n',
    'Astrid App/Views/Components/Shared.swift': '//  Shared.swift\nimport SwiftUI\nimport UIKit\n',
    'Astrid App/Views/Components/Guarded.swift': '#if os(iOS)\nimport SwiftUI\nimport UIKit\n#endif\n',
    'Astrid App/Views/IOSOnly.swift': 'import UIKit\n',
    'Astrid App/Views/Chat/ChatThing.swift': 'import UIKit\n',
    'Astrid App/Core/Mentions.swift': '// import UIKit is only a comment here\n',
  }),
  'shared-url-session': () => fixture({
    'Astrid App/Core/Networking/AstridHTTP.swift': 'let s = URLSession.shared // the one place allowed\n',
    'Astrid App/Core/Services/Thing.swift': 'let data = try await URLSession.shared.data(from: url)\n',
    'Astrid App/Views/V.swift': '// URLSession.shared is wrong, says this comment\n',
    'Astrid App/Utilities/U.swift': '', 'Astrid App/ViewModels/M.swift': '', 'Astrid Mac/M.swift': '',
  }),
  'initials-in-accent-text': () => fixture({
    'Astrid App/Views/Row.swift': [
      'Text(assignee.initials)',
      '    .font(.caption)',
      '    .foregroundColor(.white)',
      'Text(user.initials).foregroundStyle(Theme.accentText)',
      'Text(name).foregroundColor(.white) // not initials',
      '// Text(user.initials).foregroundColor(.white) in a comment',
    ].join('\n') + '\n',
  }),
  'ui-calls-a-service': () => fixture({
    'Astrid App/Views/V.swift': 'let x = AstridAPIClient.shared\n', 'Astrid App/ViewModels/M.swift': '',
    'Astrid App/Utilities/U.swift': '', 'Astrid Mac/App/A.swift': '', 'Astrid Mac/Views/W.swift': '',
  }),
  'silent-writes': () => fixture({
    'Astrid App/Views/Members.swift': '_ = try? await service.removeMember(id)\n',
    'Astrid Mac/Row.swift': '_ = try? await TaskService.shared.updateTask(taskId: id)\n',
  }),
  'legacy-member-arrays': () => fixture({
    'Astrid App/Views/Tasks/CommentSectionViewEnhanced.swift': 'let a = list.admins ?? []\n',
    'Astrid App/Views/Lists/ListMembershipTab.swift': 'let x = "list.members" // a string is fine\n',
    'Astrid App/Views/Lists/ListSettingsModal.swift': 'let ok = list.listMembers\n',
    'Astrid Mac/Views/MacListMembershipTab.swift': '',
  }),
  'view-fields-stay-per-user': () => fixture({
    'Astrid App/Editor.swift': 'var body: [String: Any] = [:]\nbody["name"] = name\nbody["sortBy"] = sortBy\n',
  }),
  'platform-header': () => fixture({
    'Astrid App/Core/X.swift': 'request.setValue("ios-app", forHTTPHeaderField: "x-platform")\n',
    'Astrid App/Core/Networking/PasskeyManager.swift': 'AnalyticsPlatformHeader',
    'Astrid App/Core/Services/AttachmentService.swift': 'AnalyticsPlatformHeader',
    'Astrid App/Core/Authentication/OAuthManager.swift': 'AnalyticsPlatformHeader',
    'Astrid App/Core/Networking/AstridAPIClient.swift': 'AnalyticsPlatformHeader',
  }),
  'brand-url-scheme': () => fixture({
    'Astrid App/Links.swift': 'let u = URL(string: "astrid://tasks/\\(id)")\nif url.scheme == "astrid" {}\n'
      + 'present(url: u, callbackScheme: "astrid")\n// astrid:// in a comment is fine\nlet ok = Brand.appURL("tasks/x")\n',
    'Astrid Mac/M.swift': 'static let callbackScheme = "astrid"\nlet service = "astrid" // an agent id, not a scheme\n',
  }),
  'core-base-url-required': () => fixture({
    'Packages/AstridCore/Sources/AstridCore/CoreSession.swift': 'public init(cachePath: String, baseURL: String? = nil) {}\n'
      + 'static func configJSON(cachePath: String, baseURL: String) {}\n// baseURL: String? in a comment is fine\n',
  }),
  'brand-art-catalogs': () => fixture({
    'Astrid App/Assets.xcassets/AstridCharacter.imageset/Contents.json': '{}',
    'Astrid App/AstridArt-iOS.xcassets/Contents.json': '{}', 'Astrid App/PartnerArt-iOS.xcassets/Contents.json': '{}',
    'Astrid Mac/AstridArt-Mac.xcassets/Contents.json': '{}', 'Astrid Mac/PartnerArt-Mac.xcassets/Contents.json': '{}',
    'Astrid App.xcodeproj/project.pbxproj': 'isa = XCBuildConfiguration;\n CODE_SIGN_ENTITLEMENTS = "Astrid App/Astrid App.entitlements";\n'
      + ' EXCLUDED_SOURCE_FILE_NAMES = "PartnerArt-*.xcassets AstridArt-Mac.xcassets";\n name = Debug;\n'
      + 'isa = XCBuildConfiguration;\n CODE_SIGN_ENTITLEMENTS = "Brands/Whitelabel/Whitelabel-iOS.entitlements";\n name = Whitelabel;\n',
  }),
  'german-informal-address': () => fixture({
    'Astrid App/Resources/Localizations/de.lproj/Localizable.strings':
      '"a" = "Sind Sie sicher?";\n"b" = "Bist du sicher?";\n"c" = "wenn sie gelöscht wurden";\n"d" = "Ihre Aufgaben";\n',
    'Astrid App/Resources/Localizations/de.lproj/InfoPlist.strings': '"NSCameraUsageDescription" = "Astrid nutzt deine Kamera.";\n',
  }),
  'talks-only-to-its-server': () => fixture({
    'Astrid App/Core/Services/Telemetry.swift': 'let url = URL(string: "https://metrics.astrid.cc/collect")!\n',
    'Astrid App/Core/Services/Side.swift': 'let s = URLSession(configuration: .default)\n',
    'Astrid App/Core/Services/Fine.swift': '// https://astrid.cc in a comment is fine\nlet help = URL(string: "https://docs.github.com/x")\n',
  }),
  'private-network-address': () => fixture({ 'Astrid App/Dev.swift': 'let url = "http://192.168.50.254:3000"\n' }),
  'due-day-names': () => fixture({
    'Astrid App/Views/Row.swift': `${view('Text("Today")')}\n#Preview { Text("Tomorrow") }\n`,
    'Astrid App/Views/Tasks/TaskRowView.swift': 'if Calendar.current.isDateInToday(due) {}\n',
  }),
  'attachment-path-names': () => fixture({
    'Astrid App/Core/Services/AttachmentService.swift': 'let url = tmp.appendingPathComponent(fileName)\n',
    'Astrid App/Views/Components/AttachmentThumbnail.swift': '', 'Astrid Mac/Views/MacTaskDetailView.swift': '',
    'Astrid Mac/Views/MacCommentThread.swift': '',
  }),
  'release-logging': () => fixture({
    'Astrid App/A.swift': 'print("hi")\nAppLog.debug("user \\(user.email)")\nAppLog.debug("user \\(AppLog.redact(email: user.email))")\n',
  }),
  'sensitive-logging': () => fixture({
    'Astrid App/Core/Networking/AstridAPIClient.swift': 'print("Request body: \\(body)")\n',
    'Astrid App/Core/Networking/AstridAPIClient+Auth.swift': '', 'Astrid App/Core/Networking/AstridAPIClient+Account.swift': '',
    'Astrid App/Core/Services/AttachmentService.swift': '', 'Astrid App/Core/Authentication/AuthManager.swift': '',
    'Astrid App/Core/Authentication/PasskeyManager.swift': '',
  }),
  'source-file-size': () => fixture({
    'scripts/source-size-ceilings.json': JSON.stringify({ roots: ['Astrid App'], threshold: 3, slack: 1, ceilings: { 'Astrid App/Gone.swift': { lines: 9, why: '' } } }),
    'Astrid App/Big.swift': 'a\nb\nc\nd\ne\n',
  }),
  'mac-hardcoded-strings': () => fixture({ 'Astrid Mac/V.swift': view('Text("Save changes")') }),
  'springs-honour-reduce-motion': () => fixture({ 'Astrid App/Views/Drawer.swift': 'withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) { open = true }\n', 'Astrid Mac/Views/x.swift': '', 'Shared/x.swift': '' }),
  'ios-ui-tests-send-no-hardware-keys': () => fixture({ 'Astrid AppUITests/Journey.swift': 'field.typeKey("a", modifierFlags: .command)\n' }),
  'mac-ui-tests-capture-the-window': () => fixture({ 'Astrid MacUITests/Shot.swift': 'add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))\nlet s = app.screenshot()\n' }),
  'photo-library-uses-system-picker': () => fixture({
    'Astrid App/Views/Profile.swift': 'picker.sourceType = .photoLibrary\n',
    'Astrid App/Views/Components/CameraCapturePicker.swift': 'picker.sourceType = available ? .camera : .photoLibrary\n',
  }),
  'mac-role-labels': () => fixture({ 'Astrid Mac/Views/Members.swift': 'Text(isOwner ? "Owner" : member.role.capitalized)\n' }),
  'api-v1-is-complete': () => fixture({ 'Astrid App/Old.swift': 'let x = 1 // not here: TODO add to API v1 when it exists\nlet y = 2 /* TODO: API v1 lacks this */\n' }),
  'search-total': () => fixture({ 'Astrid App/Search.swift': 'let p = "/api/v1/search"\nstruct R: Decodable { let total: Int }\n' }),
  'credential-storage': () => fixture({
    'Astrid App/Core/Authentication/GoogleSignInManager.swift': 'UserDefaults.standard.set(codeVerifier, forKey: "x")\n',
  }),
  'legacy-clients-retired': () => fixture({ 'Astrid App/Old.swift': 'let c = APIClient.shared\nlet u = "/api/secure-files/\\(id)"\n' }),
  'membership-goes-through-the-rules': () => fixture({
    'Astrid App/Views/Lists/ListMembershipTab.swift': 'try await memberService.addMember(email)\n',
    'Astrid App/Views/Lists/ListSettingsModal.swift': 'let canEdit = role == .owner || role == .admin\n',
  }),
  'muse-agent-mark': () => fixture({
    'Astrid App/Assets.xcassets/ai-muse.imageset/muse.svg': '<svg viewBox="0 0 24 24"><path d="M6.2 5.5c-2.6"/></svg>',
    'Astrid App/Assets.xcassets/ai-copilot.imageset/copilot.svg': '<svg viewBox="-3 -3 30 30"/>',
  }),
  'debug-only-local-network': () => fixture({
    'Info.plist': plist({ NSAppTransportSecurity: '<dict/>' }),
    'Info-Debug.plist': plist({}),
    'Astrid App.xcodeproj/project.pbxproj': '',
  }),
  'mac-entitlements': () => fixture({
    'Astrid Mac/Astrid Mac.entitlements': plist({ 'com.apple.security.personal-information.reminders': '<true/>' }),
    'Astrid Mac/Astrid Mac Direct.entitlements': plist({ 'com.apple.security.personal-information.calendars': '<true/>' }),
    'ci_scripts/AstridMacCI.entitlements': plist({}),
  }),
  // ADEV-796: a Mac build without the mic entitlement or a prompt.
  'mac-voice-add': () => fixture({
    'Astrid Mac/Astrid Mac.entitlements': plist({ 'com.apple.security.device.audio-input': '<true/>' }),
    'Astrid Mac/Astrid Mac Direct.entitlements': plist({}),
    'Astrid App.xcodeproj/project.pbxproj': '\t\tAAAAAAAAAAAAAAAAAAAAAAAA /* Debug */ = {\n'
      + '\t\t\t\tINFOPLIST_KEY_NSMicrophoneUsageDescription = "x";\n'
      + '\t\t\t\tINFOPLIST_KEY_NSRemindersFullAccessUsageDescription = "x";\n\t\t};\n',
  }),
  'mac-text-size': () => fixture({ 'Astrid Mac/V.swift': 'Text("x").font(.headline)\n' }),
  'localized-keys': () => fixture({
    ...strings({ 'present.key': 'Here', 'mac.quick_add_placeholder': 'Add a task…', 'update.available_title': 'A new %@ is ready' },
      { de: { 'present.key': null, 'mac.quick_add_placeholder': 'Aufgabe (z.B. #arbeit)' }, fr: { 'update.available_title': 'Un nouvel Astrid' } }),
    'Astrid App/V.swift': 'Text(NSLocalizedString("present.key", comment: ""))\nText(NSLocalizedString("missing.key", comment: ""))\n',
  }),
  // A PNG header whose IHDR colour type (byte 25) is 3, indexed — enough for the rule to read.
  'design-tokens-vendored': () => fixture({
    'Astrid App/Utilities/AstridTokens.swift': '// GENERATED by `cargo xtask gen-design` from astrid-core design/tokens.json. Do not edit.\n'
      + '// body-sha256: ' + '0'.repeat(64) + '\nimport SwiftUI\n',
  }),
  'no-palette-pngs': () => fixture({
    'Astrid App/Assets.xcassets/ai-x.imageset/x.png': Buffer.from([
      0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52,
      0, 0, 0, 4, 0, 0, 0, 4, 8, 3, 0, 0, 0]),
  }),
  // ADEV-164: a vendored SVG edited by hand no longer matches its declared body hash.
  'design-art-vendored': () => fixture({
    'Astrid App/Resources/AstridDesign.xcassets/checkbox-box.imageset/checkbox-box.svg':
      '<!-- GENERATED by `cargo xtask gen-design` from astrid-core design/assets. Do not edit. -->\n'
      + '<!-- body-sha256: ' + '0'.repeat(64) + ' -->\n<svg/>\n',
  }),
  // ADEV-165: the agent's purple is the palette's, never the system's.
  'agent-colour-is-a-token': () => fixture({
    'Astrid Mac/Views/Bubble.swift': 'if isAgent { return Color.purple.opacity(0.14) }\n',
    'Astrid App/Views/Chat/Name.swift': 'Text(name).foregroundColor(.purple)\n',
  }),
  // ADEV-164: the checkbox is core's art, never a per-priority PNG again.
  'no-checkbox-pngs': () => fixture({
    'Astrid Mac/Assets.xcassets/check_box_2.imageset/Contents.json': '{}',
  }),
  'keyboard-shortcuts-match-web': () => {
    const root = fixture({ 'ios/Astrid Mac/Keyboard/KeyboardShortcuts.swift':
      'KeyBinding(keys: ["n"], action: .newTask, requiresSelection: false, webAction: "onNewTask", title: "")\n'
      + 'KeyBinding(keys: ["]"], action: .indent, requiresSelection: true, webAction: "onOutdentTask", title: "")\n',
    'astrid-web/hooks/useKeyboardShortcuts.ts':
      'export const KEYBOARD_SHORTCUTS = [\n  { key: "n", description: "", action: "onNewTask" },\n'
      + '  { key: "]", description: "", action: "onIndentTask" },\n  { key: "x", description: "", action: "onCompleteTask" },\n] as const\n' })
    return path.join(root, 'ios')
  },
  // ADEV-752: the Estimate chip drew under the card; the card itself and a comment are fine.
  'nothing-below-board-cards': () => fixture({
    'Astrid App/Views/Board/BoardColumnView.swift': [
      '    @ViewBuilder',
      '    private func cardSlot(for task: Task, at index: Int) -> some View {',
      '        VStack(alignment: .leading, spacing: Theme.spacing2) {',
      '            BoardTaskCardView(task: task, isSelected: true)',
      '            // EstimateCardControl(task: task) in a comment',
      '            EstimateCardControl(task: task)',
      '        }',
      '            .modifier(BoardCardCalloutAnchor(taskId: task.id))',
    ].join('\n') + '\n',
  }),
  'stacks-present-tasks': () => fixture({
    'Astrid App/Views/Lists/Project.swift': 'NavigationStack {\n    Board(onOpenCard: { task in TaskPresenter.shared.showTask(task) })\n}\n',
    'Astrid App/Views/Tasks/List.swift': 'NavigationStack {\n    Board(onOpenCard: { task in TaskPresenter.shared.showTask(task) })\n        .withTaskPresentation()\n}\n',
    'Astrid App/Views/Tasks/Detail.swift': 'Button { TaskPresenter.shared.showTask(parent) }\n#Preview {\n    NavigationStack { Detail() }\n}\n',
  }),
  'shell-gestures-are-shared': () => fixture({
    'Astrid App/Views/Lists/Project.swift': 'var onMenuTap: (() -> Void)?\nButton(action: onMenuTap) { HamburgerMenuIcon() }\nScrollView {}\n    .modifier(BoardScrollSnapModifier(multiColumn: true))\n',
    'Astrid App/Views/Tasks/List.swift': 'var onMenuTap: (() -> Void)?\nHamburgerMenuIcon()\n    .hamburgerTapTarget(onMenuTap)\nScrollView {}\n    .modifier(BoardScrollSnapModifier(multiColumn: true))\n    .boardSidebarSwipe(atFirstColumn: true, onOpenSidebar: onMenuTap)\n',
    'Astrid App/Views/Components/SplashView.swift': 'HamburgerMenuIcon()\n',
  }),
  'one-paged-board': () => fixture({
    'Astrid App/Views/Board/PagedBoard.swift': 'ScrollView {}\n    .modifier(BoardScrollSnapModifier(multiColumn: true))\n',
    'Astrid App/Views/Board/BoardScrollSnap.swift': 'struct BoardScrollSnapModifier: ViewModifier {}\n',
    'Astrid App/Views/Lists/Project.swift': '// BoardScrollSnapModifier(multiColumn:) is PagedBoard\'s\nScrollView {}\n    .modifier(BoardScrollSnapModifier(multiColumn: true))\n',
  }),
  'my-tasks-count-stands-alone': () => fixture({
    'Astrid App/Views/Lists/ListSidebarView.swift': '    private var myTasksRow: some View {\n        HStack {\n            Image(systemName: "line.3.horizontal.decrease.circle")\n            Text("3")\n        }\n        .accessibilityIdentifier("sidebar.myTasks")\n    }\n',
  }),
  'task-rows-share-list-chrome': () => fixture({
    'Astrid App/Views/Lists/Project.swift': 'List {\n    TaskRowView(task: task)\n}\n',
    'Astrid App/Views/Tasks/List.swift': 'List {\n    TaskRowView(task: task)\n        .taskListRowChrome(isFirst: true)\n}\n',
    'Astrid App/Views/Tasks/TaskRowView.swift': 'struct TaskRowView {}\n#Preview {\n    List { TaskRowView(task: t) }\n}\n',
  }),
  'no-swipe-on-task-rows': () => fixture({
    'Astrid App/Views/Lists/Project.swift': 'List {\n    ForEach(tasks) { TaskRowView(task: $0) }\n        .onDelete { delete($0) }\n}\n',
    'Astrid App/Views/Tasks/List.swift': '// .onDelete was here\nTaskRowView(task: task)\n    .swipeActions(edge: .trailing) {}\n',
    'Astrid App/Views/Tasks/Options.swift': 'ForEach(options) { Text($0) }\n    .onDelete { remove($0) }\n',
    'Astrid Mac/App/MacRootView.swift': 'MacTaskRow(task: task)\n    .swipeActions {}\n',
    'Astrid Mac/Views/MacList.swift': 'List {}\n',
  }),
  'public-section-headers-match-projects': () => fixture({
    'Astrid App/Views/Lists/Sidebar.swift': 'Section {\n    // Header: hides the rows\n    SidebarSectionHeaderToggle(section: .publicLists, collapse: c)\n}\n'
      + 'Section {\n    rows\n} header: {\n    // the heading\n    SidebarSectionHeaderToggle(section: .publicSharedLists, collapse: c)\n}\n'
      + '} header: {\n    Text(NSLocalizedString("navigation.lists", comment: ""))\n}\n',
    'Astrid App/Views/Components/SidebarProjectSections.swift': 'struct SidebarSectionHeaderToggle: View {\n'
      + '    var body: some View {\n        Image(systemName: "chevron.right")\n        Text(verbatim: section.title)\n        .buttonStyle(.borderless)\n    }\n}\n',
    'Astrid Mac/Views/MacSidebar.swift': '} header: {\n    SidebarSectionHeaderToggle(section: .publicLists, collapse: c)\n'
      + 'Section(NSLocalizedString("navigation.favorites", comment: "")) {}\n'
      + '// Section(NSLocalizedString("navigation.lists", comment: "")) was the old header\n',
  }),
  'one-surface-header': () => fixture({
    'Astrid App/Views/Tasks/TaskListView.swift': 'HStack {\n    HamburgerMenuIcon()\n}\n// .floatingHeaderChrome() was the list\'s own\n.hamburgerTapTarget(onMenuTap)\n',
    'Astrid App/Views/Lists/ProjectTasksView.swift': 'SurfaceHeader(showsMenu: true, onMenuTap: onMenuTap) {\n    Text(verbatim: name)\n} actions: {\n}\n.floatingHeaderChrome()\n',
    'Astrid App/Views/Components/FloatingHeaderChrome.swift': 'struct SurfaceHeader {\n    var body: some View {\n        row.floatingHeaderChrome()\n            .hamburgerTapTarget(onMenuTap)\n    }\n}\n',
  }),
  'board-card-meta-shared': () => fixture({
    'Astrid App/Views/Tasks/TaskRowView.swift': '// TaskAttention.badge(for:) was read inline here\nlet meta = BoardCardMeta.items(for: task)\nlet q = TaskAttention.badge(for: task, viewerId: v)\n',
    'Astrid App/Views/Board/BoardAttentionLine.swift': 'if let line = TaskAttention.line(for: task) {}\n',
    'Astrid Mac/Views/MacBoardView.swift': 'let meta = BoardCardMeta.items(for: t)\nif let id = TaskIdentifiers.boardCardLabel(for: t) {}\nswitch item {\ncase .working(let working):\n    // case .attention: was drawn here\n}\n',
    'Astrid App/Views/Board/BoardCardMetaItemView.swift': 'switch item {\ncase .working:\ncase .attention:\n}\n',
    'Astrid Mac/Views/MacTaskRowMenu.swift': 'switch action {\ncase .working:\n}\n',
  }),
  'settings-gear-one-colour': () => fixture({
    'Astrid App/Views/Tasks/TaskListView.swift': 'Image(systemName: "line.3.horizontal.decrease.circle")\n    .foregroundColor(filtered ? palette.accentInk : palette.textPrimary)\nImage(systemName: ListViewFilters.settingsSymbol)  // the gear\n    .font(headline)\n    .foregroundColor(filtered ? palette.accentInk : palette.textPrimary)\n',
    'Astrid App/Views/Lists/ProjectTasksView.swift': 'Image(systemName: "gearshape")\n    .font(headline)\n    .foregroundColor(palette.textPrimary)\n// .foregroundColor(on ? a : b)\n',
    'Astrid Mac/App/MacRootView.swift': 'Image(systemName: "line.3.horizontal.decrease.circle").foregroundStyle(Theme.accent)\n',
    'Astrid Mac/Views/MacListMenu.swift': 'Label(title, systemImage: Self.symbol)\n    .foregroundStyle(filtered ? AnyShapeStyle(palette.accentInk) : AnyShapeStyle(.primary))\n',
  }),
  'settings-rows-use-label': () => fixture({
    'Astrid App/Views/Settings/SettingsView.swift': 'HStack {\n    // the icon\n    Image(systemName: "checklist")\n    Text("Apple Reminders")\n}\nLabel("Agents", systemImage: "cpu")\nHStack {\n    Label("Last sync", systemImage: "clock")\n    Image(systemName: "chevron.right")\n}\nHStack(spacing: 4) {\n    Image(systemName: "person.2.fill")\n}\n// HStack { Image(systemName: "x") }\n',
  }),
  'title-chips-shared': () => fixture({
    'Astrid App/Views/Tasks/TaskRowView.swift': '// ClosedReason.chipLabelKey was drawn inline here\nTaskTitleChips(task: task, muted: m)\ntitleChip(ClosedReason.chipLabelKey, identifier: "x")\n',
    'Astrid App/Views/Components/TaskTitleChips.swift': 'if let label = task.remote?.chipLabel {}\nlet k = TaskSyncState.chipLabelKey(for: mark)\n',
    'Astrid Mac/Views/MacTaskRow.swift': 'TaskTitleChips(task: task, muted: m)\nif let label = task.remote?.chipLabel {}\n',
  }),
  'list-chips-shared': () => fixture({
    'Astrid App/Views/Tasks/TaskRowView.swift': '// chipLists.prefix(2) was drawn inline here\nTaskListChips(lists: chipLists, overflowColor: m) { _ in }\nForEach(chipLists.prefix(2)) { _ in }\n',
    'Astrid App/Views/Components/TaskListChips.swift': '(Array(lists.prefix(maxShown)), max(0, lists.count - maxShown))\nlet a = lists.prefix(2)\n',
    'Astrid App/Views/Components/CompactTaskRow.swift': 'Text("+\\(lists.count - 2)")\n',
    'Astrid Mac/Views/MacTaskRow.swift': 'TaskListChips(lists: chips, overflowColor: m) { _ in }\nif chips.count > 2 { Text("+\\(chips.count - 2)") }\n',
  }),
  'one-mac-board-column': () => fixture({
    'Astrid Mac/Views/MacProjectFlatBoardView.swift': '// BoardColumnHeaderLeading( was drawn here\nMacBoardColumn(column: col, count: n) {}\nBoardColumnHeaderLeading(column: col, size: s)\n',
    'Astrid Mac/Views/MacBoardView.swift': 'MacBoardColumn(column: col, count: n) {}\nlet m = BoardColumnEmptyMessage.decide(col).text\n',
    'Astrid Mac/Views/MacBoardColumn.swift': 'DoneSinceMenu(since: $d, count: c) { _ in }\nBoardColumnHeaderLeading(column: column)\n',
  }),
  'board-status-asks-core': () => fixture({
    'Astrid App/Core/Board/TaskAttention.swift': '// statusRole == "ready" was the Swift copy\nlet a = try CoreRules.ask(r, as: A.self)\nreturn statusRole == nil || statusRole == "ready"\n',
    'Astrid App/Core/Board/TaskBoardStatus.swift': 'guard isTaskInProject(task, lists: lists) else { return nil }\n',
  }),
  'row-due-label-shared': () => fixture({
    'Astrid App/Views/Tasks/TaskRowView.swift': '// .pattern("MMM d") was the old row\nText(Self.dueText(for: d, isAllDay: a))\nlet day = DateFormatterCache.formatter(.pattern("MMM d")).string(from: date)\n',
    'Astrid Mac/Views/MacDueText.swift': 'DateFormatterCache.formatter(.template("MMM d"))\nlet t = DateFormatterCache.formatter(.pattern("HH:mm"))\n',
  }),
  'quick-add-asks-core': () => fixture({
    'Astrid App/Views/Tasks/QuickAddTaskView.swift': '// applyListDefaults() was the Swift copy\n'
      + '.onChange(of: selectedList?.defaultPriority) { _, _ in showDraftDefaults() }\n'
      + 'let due = currentList?.defaultDueDate\n',
    'Astrid App/Views/Tasks/QuickAddPickerSheet.swift': 'let users = try await RemoteResourceService.shared.searchUsersWithAIAgents(query: "")\n',
    'Astrid Mac/Views/MacQuickAddBar.swift': '.accessibilityIdentifier("tasks.quickAdd.defaultDueDate")\n',
  }),
  'share-extension-strings': () => fixture({
    ...Object.fromEntries(LANGUAGES.filter((l) => l !== 'ja').map((l) => [`Astrid/${l}.lproj/Localizable.strings`,
      l === 'de' ? '"share.save" = "Speichern";\n' : '"share.save" = "Save";\n"share.cancel" = "Cancel";\n'])),
    'Astrid/TaskQuickCreateView.swift': '// Text("share.gone") was here\nButton("share.save") {}\nButton("share.cancel") {}\n',
  }),
  // ADEV-1222: without a pinned core there is nothing to hold the words to. The comparison itself
  // is tested below, on tables, because a fixture tree has no astrid-core beside it.
  'agents-page-words-are-core': () => fixture(strings({ 'settings.agents.off_description': 'Gone.' })),
  'twins-change-together': () => fixture({
    'scripts/twin-views.json': JSON.stringify({ budget: 1, twins: [
      { pattern: 'row', ios: ['Astrid App/Views/Row.swift'], mac: ['Astrid Mac/Views/MacRow.swift'], platform: [] },
      { pattern: 'card', ios: ['Astrid App/Views/Card.swift'], mac: ['Astrid Mac/Views/MacCard.swift'], platform: [] },
    ] }),
    'Astrid App/Views/Row.swift': 'struct Row {}\n',
    'Astrid Mac/Views/MacRow.swift': 'struct MacRow {}\n',
    'Astrid App/Views/Card.swift': 'struct Card {}\n',
  }),
  'settings-views-say-whom-they-serve': () => fixture({
    'scripts/twin-views.json': JSON.stringify({ budget: 0, twins: [], settingsViews: [{ view: 'PeopleTab', serves: 'list' }] }),
    'Astrid App/Views/PeopleTab.swift': 'struct PeopleTab: View { var body: some View { Text("") } }\n',
  }),
}

for (const [id, build] of Object.entries(trips)) {
  test(`${id} trips on its fixture`, () => {
    const found = violations(build(), id)
    assert.ok(found.length > 0, `${id} found nothing in a tree built to break it`)
  })
}

// ─── What each rule must NOT flag, where the line between them is the point ─────────────────────

test('ADEV-1590 silent-writes flags a swallowed completion on iOS, never one that is reported', () => {
  const root = fixture({
    'Astrid App/Views/Row.swift': '_ = try? await taskService.completeTask(id: id, completed: true)\n',
    'Astrid App/Core/Notifications/N.swift': '_ = try? await TaskService.shared.completeTask(id: id, completed: true)\n',
    'Astrid App/Views/Good.swift': 'AppActions.toggleCompleted(task)\n_ = try await service.completeTask(id: id, completed: true)\n',
    'Astrid Mac/Row.swift': '',
  })
  assert.equal(violations(root, 'silent-writes').length, 2)
})

test('ADEV-1222 agents-page-words-are-core flags a word that differs or is missing in one language, never an argument spelled another way or a key off the page', () => {
  const every = (entries) => Object.fromEntries(LANGUAGES.map((lang) => [lang, new Map(Object.entries(entries))]))
  const sources = {
    'settings.agents.off': { ios: 'settings.agents.off' },
    'settings.agents.failures': { ios: 'settings.agents.failures' },
    'settings.agents.line': { ios: 'settings.agents.line' },
    'chat.empty': { ios: 'chat.empty' },
  }
  const core = every({ 'settings.agents.off': 'Off', 'settings.agents.failures': '%1$@ failures', 'settings.agents.line': '%1$@ picks up %2$@', 'chat.empty': 'Nothing' })
  const app = every({ 'settings.agents.off': 'Off', 'settings.agents.failures': '%d failures', 'settings.agents.line': '%@ picks up %@', 'chat.empty': 'Else' })
  const check = () => coreWordViolations({ sources, core, app, prefix: 'settings.agents' })
  assert.deepEqual(check(), [])
  app.ko.set('settings.agents.off', 'Disabled')
  app.de.delete('settings.agents.line')
  assert.deepEqual(check().map((v) => v.message).sort(), [
    '"settings.agents.line" is missing; astrid-core says "%1$@ picks up %2$@"',
    '"settings.agents.off" says "Disabled"; astrid-core says "Off"'])
})

test('ADEV-1396 vendor-strings overwrites a word where it stands, puts a new one in key order beside its neighbours, and removes one', () => {
  const app = '"chat.b" = "B";\n"chat.d" = "old";\n"chat.e" = "gone";\n\n"other" = "O";\n'
  const line = (key) => [key, `"${key}" = "new";`]
  assert.equal(vendored(app, [line('chat.c'), line('chat.d'), line('chat.a')], ['chat.e']),
    '"chat.a" = "new";\n"chat.b" = "B";\n"chat.c" = "new";\n"chat.d" = "new";\n\n"other" = "O";\n')
  assert.equal(vendored(app, [line('solo.word')]), `${app}"solo.word" = "new";\n`)
})

test('ADEV-752 nothing-below-board-cards flags the stack and what is in it, never the card or a comment', () => {
  const found = violations(trips['nothing-below-board-cards'](), 'nothing-below-board-cards')
  assert.deepEqual(found.map((v) => v.line), [3, 6])
  const onlyTheCard = fixture({ 'Astrid App/Views/Board/BoardColumnView.swift':
    '    private func cardSlot(for task: Task, at index: Int) -> some View {\n'
    + '        BoardTaskCardView(task: task, showsResults: column.id == GoalSignalsWording.resultsColumnRole)\n'
    + '            .modifier(BoardCardCalloutAnchor(taskId: task.id))\n' })
  assert.deepEqual(violations(onlyTheCard, 'nothing-below-board-cards'), [])
})

test('ADEV-851 stacks-present-tasks flags a stack that opens tasks through the presenter without presenting them, never one that does or a preview', () => {
  const found = violations(trips['stacks-present-tasks'](), 'stacks-present-tasks')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Lists/Project.swift:2'])
})

test('ADEV-872 shell-gestures-are-shared flags a hand-made hamburger and an unswiped paged board, never the shared ones or a decorative icon', () => {
  const found = violations(trips['shell-gestures-are-shared'](), 'shell-gestures-are-shared')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Lists/Project.swift:2', 'Astrid App/Views/Lists/Project.swift:4'])
})

test('ADEV-874 one-paged-board flags a board paged outside PagedBoard, never PagedBoard, the modifier itself or a comment', () => {
  const found = violations(trips['one-paged-board'](), 'one-paged-board')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Lists/Project.swift:3'])
})

test('ADEV-900 task-rows-share-list-chrome flags a hand-styled task list, never the shared chrome or the row\'s own preview', () => {
  const found = violations(trips['task-rows-share-list-chrome'](), 'task-rows-share-list-chrome')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Lists/Project.swift:2'])
})

test('ADEV-1262 no-swipe-on-task-rows flags a swipe on a view that lists task rows, never on other rows or in a comment', () => {
  const found = violations(trips['no-swipe-on-task-rows'](), 'no-swipe-on-task-rows')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Lists/Project.swift:3', 'Astrid App/Views/Tasks/List.swift:3', 'Astrid Mac/App/MacRootView.swift:2'])
})

test('ADEV-940 public-section-headers-match-projects flags a heading drawn as a row, a leading chevron, a tinted header button and a Favorites or Lists header that cannot collapse, never a header-slot heading or a comment', () => {
  const found = violations(trips['public-section-headers-match-projects'](), 'public-section-headers-match-projects')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Components/SidebarProjectSections.swift:3', 'Astrid App/Views/Components/SidebarProjectSections.swift:5',
    'Astrid App/Views/Lists/Sidebar.swift:12', 'Astrid App/Views/Lists/Sidebar.swift:3',
    'Astrid Mac/Views/MacSidebar.swift:3'])
})

test('ADEV-955 one-surface-header flags a header built from the chrome by hand, never SurfaceHeader itself or a comment', () => {
  const found = violations(trips['one-surface-header'](), 'one-surface-header')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Lists/ProjectTasksView.swift:5', 'Astrid App/Views/Tasks/TaskListView.swift:5'])
})

test('ADEV-1165, ADEV-1556 settings-gear-one-colour flags a gear or a filter button tinted by state on iOS and the Mac, never a plain one or a saved filter\'s icon', () => {
  const found = violations(trips['settings-gear-one-colour'](), 'settings-gear-one-colour')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Tasks/TaskListView.swift:2', 'Astrid App/Views/Tasks/TaskListView.swift:5', 'Astrid Mac/Views/MacListMenu.swift:2'])
})

test('ADEV-1182 settings-rows-use-label flags a row that lays out its own icon, never a Label, a trailing icon or a section header', () => {
  const found = violations(trips['settings-rows-use-label'](), 'settings-rows-use-label')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Settings/SettingsView.swift:1'])
})

test('ADEV-955 board-card-meta-shared flags a card meta row built from the helpers, never BoardCardMeta, an item view or a comment', () => {
  const found = violations(trips['board-card-meta-shared'](), 'board-card-meta-shared')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Tasks/TaskRowView.swift:3', 'Astrid Mac/Views/MacBoardView.swift:2',
    'Astrid Mac/Views/MacBoardView.swift:4'])
})

test('ADEV-955 title-chips-shared flags a title chip drawn by hand, never TaskTitleChips itself or a comment', () => {
  const found = violations(trips['title-chips-shared'](), 'title-chips-shared')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Tasks/TaskRowView.swift:3', 'Astrid Mac/Views/MacTaskRow.swift:2'])
})

test('ADEV-955 list-chips-shared flags a row that caps its list chips by hand, never TaskListChips itself or a comment', () => {
  const found = violations(trips['list-chips-shared'](), 'list-chips-shared')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Views/Components/CompactTaskRow.swift:1',
    'Astrid App/Views/Tasks/TaskRowView.swift:3',
    'Astrid Mac/Views/MacTaskRow.swift:2'])
})

test('ADEV-955 one-mac-board-column flags a Mac column header or empty message built by hand, never MacBoardColumn itself or a comment', () => {
  const found = violations(trips['one-mac-board-column'](), 'one-mac-board-column')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid Mac/Views/MacBoardView.swift:2', 'Astrid Mac/Views/MacProjectFlatBoardView.swift:3'])
})

test('ADEV-955 board-status-asks-core flags a Swift copy of the attention or board-status rule and a type that does not ask core, never a comment', () => {
  const found = violations(trips['board-status-asks-core'](), 'board-status-asks-core')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`).sort(), [
    'Astrid App/Core/Board/TaskAttention.swift:3',
    'Astrid App/Core/Board/TaskBoardStatus.swift:1',
    'Astrid App/Core/Board/TaskBoardStatus.swift:1'])
})

test('ADEV-955 row-due-label-shared flags a literal date pattern in a view, never a template, a time-only pattern or a comment', () => {
  const found = violations(trips['row-due-label-shared'](), 'row-due-label-shared')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Tasks/TaskRowView.swift:3'])
})

test('ADEV-953 quick-add-asks-core flags a Swift default and the agent fetch, never a comment, an onChange trigger or a string', () => {
  const found = violations(trips['quick-add-asks-core'](), 'quick-add-asks-core')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), [
    'Astrid App/Views/Tasks/QuickAddTaskView.swift:3', 'Astrid App/Views/Tasks/QuickAddPickerSheet.swift:1'])
})

test('ADEV-956 share-extension-strings flags a missing catalogue and a key missing in a language, never a comment', () => {
  const found = violations(trips['share-extension-strings'](), 'share-extension-strings')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line} ${v.message}`), [
    'Astrid/ja.lproj/Localizable.strings:0 is missing or empty',
    'Astrid/TaskQuickCreateView.swift:2 "share.save" is missing in ja',
    'Astrid/TaskQuickCreateView.swift:3 "share.cancel" is missing in de, ja',
  ])
})

test('ADEV-956 twins-change-together: a missing twin file and a register over budget, with no git base a visible skip', () => {
  const [result] = runRules(trips['twins-change-together'](), ['twins-change-together'])
  assert.deepEqual(result.violations.map((v) => `${v.file}:${v.message.split(' — ')[0]}`).sort(), [
    'Astrid Mac/Views/MacCard.swift:is in the twin register (card) but is not there',
    'scripts/twin-views.json:holds 2 twins, above its budget of 1',
  ])
  assert.equal(result.notes.length, 1, 'no git base: the diff half is skipped visibly')
})

test('ADEV-956 twinViolations: one side changed needs a new platform line; both sides, or neither, need nothing', () => {
  const twin = (platform = []) => ({ pattern: 'row', ios: ['Astrid App/Row.swift'], mac: ['Astrid Mac/MacRow.swift'], platform })
  const base = { budget: 1, twins: [twin(['Mac rows have a hover state'])] }
  const check = (register, changed) => twinViolations(register, { changed: new Set(changed), baseRegister: base, exists: () => true })
  assert.deepEqual(check(base, []), [])
  assert.deepEqual(check(base, ['Astrid App/Row.swift', 'Astrid Mac/MacRow.swift']), [])
  const alone = check(base, ['Astrid App/Row.swift'])
  assert.equal(alone.length, 1)
  assert.equal(alone[0].file, 'Astrid App/Row.swift')
  assert.match(alone[0].message, /Astrid Mac\/MacRow\.swift/, 'names the twin it left behind')
  assert.deepEqual(check({ budget: 1, twins: [twin(['Mac rows have a hover state', 'iOS rows swipe to complete'])] }, ['Astrid App/Row.swift', 'scripts/twin-views.json']), [],
    'a new platform line is the reason')
  assert.equal(check({ budget: 2, twins: [twin(['Mac rows have a hover state']), { ...twin(), pattern: 'card' }] }, []).length, 1,
    'the budget only goes down')
})

test('ADEV-956 twins-change-together reads the diff from git: a Mac-only change to a twin fails, with a platform line it passes', () => {
  const root = trips['twins-change-together']()
  const register = { budget: 1, twins: [{ pattern: 'row', ios: ['Astrid App/Views/Row.swift'], mac: ['Astrid Mac/Views/MacRow.swift'], platform: [] }] }
  fs.writeFileSync(path.join(root, 'scripts/twin-views.json'), JSON.stringify(register))
  const git = (...args) => spawnSync('git', ['-C', root, '-c', 'user.name=t', '-c', 'user.email=t@t', ...args], { encoding: 'utf8' })
  git('init', '-q'); git('add', '-A'); git('commit', '-qm', 'base')
  const base = git('rev-parse', 'HEAD').stdout.trim()
  const run = () => runRules(root, ['twins-change-together'], { twinBase: base })[0]
  assert.deepEqual(run().violations, [])
  fs.appendFileSync(path.join(root, 'Astrid Mac/Views/MacRow.swift'), '// changed\n')
  assert.equal(run().violations.length, 1)
  register.twins[0].platform.push('Mac rows show a hover state')
  fs.writeFileSync(path.join(root, 'scripts/twin-views.json'), JSON.stringify(register))
  assert.deepEqual(run().violations, [])
})

test('ADEV-1685 a new settings view says whom it serves, and one-sided says why', () => {
  const sources = {
    'Tab.swift': 'struct PeopleTab: View {\n  // OldRow() is gone\n  var body: some View { AgentsSection(); BotRows { }; HStack { SecretRow() } }\n}\nprivate struct SecretRow: View {}\nstruct OldRow: View {}\n',
    'Agents.swift': 'struct AgentsSection: View {}\n',
    'Bots.swift': 'struct BotRows<Content: View>: View {}\n',
  }
  const check = (...views) => settingsViewViolations(views, sources).map((v) => v.message.split(' — ')[0])
  const tab = { view: 'PeopleTab', serves: 'both' }, agents = { view: 'AgentsSection', serves: 'both' }, bots = { view: 'BotRows', serves: 'both' }
  assert.deepEqual(check(tab, agents, bots), [])
  assert.deepEqual(check(tab, agents), ['BotRows is drawn in settings (PeopleTab) but is not in `settingsViews` in scripts/twin-views.json'])
  assert.deepEqual(check(tab, bots, { view: 'AgentsSection', serves: 'list' }), ['AgentsSection serves only a list and gives no reason'])
  assert.deepEqual(check(tab, bots, { view: 'AgentsSection', serves: 'list', reason: 'a project has none' }), [])
  assert.deepEqual(check(tab, agents, bots, { view: 'GoneTab', serves: 'both' }), ['settingsViews names GoneTab, which no file declares'])
})

test('ADEV-956 the twin register names real files and only shrinks', () => {
  const register = JSON.parse(fs.readFileSync(path.join(repo, 'scripts/twin-views.json'), 'utf8'))
  assert.ok(register.twins.length > 0)
  assert.ok(register.twins.length <= register.budget)
  for (const t of register.twins) assert.ok(t.ios.length && t.mac.length && Array.isArray(t.platform), t.pattern)
})

test('ADEV-777 mac-target-uikit flags an unguarded UIKit import the Mac target compiles, never a guarded or Mac-excluded one', () => {
  const found = violations(trips['mac-target-uikit'](), 'mac-target-uikit')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Components/Shared.swift:3'])
})

test('shared-url-session ignores comments and the networking layer itself', () => {
  const found = violations(trips['shared-url-session'](), 'shared-url-session')
  assert.deepEqual(found.map((v) => v.file), ['Astrid App/Core/Services/Thing.swift'])
})

test('initials-in-accent-text trips on white initials and leaves accent-text initials, other white text and comments alone', () => {
  const found = violations(trips['initials-in-accent-text'](), 'initials-in-accent-text')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Row.swift:1'])
})

test('photo-library-uses-system-picker leaves the camera picker\'s simulator fallback alone (AITD-675)', () => {
  const found = violations(trips['photo-library-uses-system-picker'](), 'photo-library-uses-system-picker')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Views/Profile.swift:1'])
})

test('brand-url-scheme trips on scheme literals and leaves comments and other "astrid" strings alone', () => {
  const found = violations(trips['brand-url-scheme'](), 'brand-url-scheme')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Astrid App/Links.swift:1', 'Astrid App/Links.swift:2', 'Astrid App/Links.swift:3', 'Astrid Mac/M.swift:1'])
})

test('core-base-url-required trips on an optional server and leaves a required one alone', () => {
  const found = violations(trips['core-base-url-required'](), 'core-base-url-required')
  assert.deepEqual(found.map((v) => `${v.file}:${v.line}`), ['Packages/AstridCore/Sources/AstridCore/CoreSession.swift:1'])
})

test('brand-art-catalogs: brand art in the shared catalog, and a configuration that compiles the other brand\'s', () => {
  const found = violations(trips['brand-art-catalogs'](), 'brand-art-catalogs').map((v) => v.message)
  assert.equal(found.length, 3, found.join('\n'))
  assert.ok(found[0].startsWith('is brand art in the shared catalog'))
  assert.ok(found.slice(1).every((m) => m.startsWith('Whitelabel configuration')))
})

test('german-informal-address: formal "Sie"/"Ihr…" trips, "du" and lowercase "sie" (they) do not', () => {
  const found = violations(trips['german-informal-address'](), 'german-informal-address')
  assert.deepEqual(found.map((v) => v.line), [1, 4])
})

test('private-network-address leaves TEST-NET-1, public hosts and localhost alone', () => {
  const root = fixture({ 'Astrid App/Dev.swift': 'let a = "http://192.0.2.10:3000"\nlet b = "https://astrid.cc"\nlet c = "http://localhost:3000"\nlet d = "8.8.8.8"\n' })
  assert.deepEqual(violations(root, 'private-network-address'), [])
  for (const address of ['192.168.50.254', '10.1.2.3', '172.20.0.5']) {
    const tripped = fixture({ 'Astrid App/Dev.swift': `let a = "${address}"\n` })
    assert.equal(violations(tripped, 'private-network-address').length, 1, address)
  }
})

test('due-day-names skips previews and NSLocalizedString comments', () => {
  const root = fixture({ 'Astrid App/Views/Row.swift': 'Text(NSLocalizedString("picker.today", comment: "Today"))\n#Preview { Text("Today") }\n' })
  assert.deepEqual(violations(root, 'due-day-names').filter((v) => v.line > 0), [])
})

test('view-fields-stay-per-user accepts a delta-guarded field', () => {
  const root = fixture({ 'Astrid App/Editor.swift': 'body["name"] = name\nif edited.sortBy != original.sortBy {\n    body["sortBy"] = edited.sortBy\n}\n' })
  assert.deepEqual(violations(root, 'view-fields-stay-per-user'), [])
})

test('release-logging allows a redacted email', () => {
  const found = violations(trips['release-logging'](), 'release-logging')
  assert.deepEqual(found.map((v) => v.line), [1, 2])
})

test('mac strings: a key, a verbatim string and a symbol pass; a returned literal that is shown does not', () => {
  const clean = { 'V.swift': view('Text(NSLocalizedString("mac.save", comment: "Save"))\n        Text(verbatim: ".pdf")\n        Image(systemName: "gearshape")') }
  assert.deepEqual(macLiteralViolations(clean), [])
  const helper = { 'Fixture.swift': 'enum F {\n    static func statusText(hasKey: Bool) -> String {\n        guard hasKey else { return "Not set" }\n'
    + '        return NSLocalizedString("mac.key_set", comment: "")\n    }\n    static func symbol() -> String { "gearshape" }\n}\n'
    + view('Text(F.statusText(hasKey: false))\n        Image(systemName: F.symbol())') }
  assert.deepEqual(macHelperLiteralViolations(helper).map((v) => v.message.split(' ')[0] + ' ' + v.message.split('"')[1]), ['statusText Not set'])
})

test('localized-keys names the language a key is missing from', () => {
  const messages = violations(trips['localized-keys'](), 'localized-keys').map((v) => v.message)
  assert.ok(messages.some((m) => m.includes('"present.key" is missing in de')))
  assert.ok(messages.some((m) => m.includes('"missing.key" is missing in every language')))
  assert.ok(messages.some((m) => m.includes('syntax tip')))
  assert.ok(messages.some((m) => m.includes('update.available_title')))
})

test('keyboard parity reports a remapped key and a missing one', () => {
  const messages = violations(trips['keyboard-shortcuts-match-web'](), 'keyboard-shortcuts-match-web').map((v) => v.message)
  assert.ok(messages.some((m) => m.includes('key "]" is onOutdentTask on Mac but onIndentTask on web')))
  assert.ok(messages.some((m) => m.includes('web key "x"')))
})

test('keyboard parity skips visibly when astrid-web is not checked out', () => {
  const root = fixture({ 'Astrid Mac/Keyboard/KeyboardShortcuts.swift': '' })
  const [result] = runRules(root, ['keyboard-shortcuts-match-web'])
  if (fs.existsSync(path.resolve(root, '..', 'astrid-web'))) return   // a tmp dir with a sibling astrid-web: nothing to assert
  assert.deepEqual(result.violations, [])
  assert.equal(result.notes.length, 1)
})

test('AITD-447: keyboard parity reads the explicitly configured web checkout', () => {
  const root = fixture({
    'ios/Astrid Mac/Keyboard/KeyboardShortcuts.swift': '',
    'nested-web/hooks/useKeyboardShortcuts.ts':
      'export const KEYBOARD_SHORTCUTS = [{ key: "x", description: "", action: "onCompleteTask" }] as const\n',
  })
  const result = spawnSync(process.execPath, [
    path.join(repo, 'scripts/check-source-contracts.mjs'),
    '--root', path.join(root, 'ios'), '--only', 'keyboard-shortcuts-match-web',
  ], {
    encoding: 'utf8',
    env: { ...process.env, ASTRID_WEB_DIR: path.join(root, 'nested-web') },
  })
  assert.equal(result.status, 1, result.stdout + result.stderr)
  assert.match(result.stdout, /web key "x"/)
})

test('AITD-447: a missing explicitly configured keyboard contract fails visibly', () => {
  const root = fixture({ 'ios/Astrid Mac/Keyboard/KeyboardShortcuts.swift': '' })
  const result = spawnSync(process.execPath, [
    path.join(repo, 'scripts/check-source-contracts.mjs'),
    '--root', path.join(root, 'ios'), '--only', 'keyboard-shortcuts-match-web',
  ], {
    encoding: 'utf8',
    env: { ...process.env, ASTRID_WEB_DIR: path.join(root, 'missing-web') },
  })
  assert.equal(result.status, 1, result.stdout + result.stderr)
  assert.match(result.stdout, /ASTRID_WEB_DIR/)
})

test('source-file-size reports growth and a stale ceiling', () => {
  const messages = violations(trips['source-file-size'](), 'source-file-size').map((v) => `${v.file}: ${v.message}`)
  assert.ok(messages.some((m) => m.startsWith('Astrid App/Big.swift: 5 lines, ceiling 3')))
  assert.ok(messages.some((m) => m.startsWith('Astrid App/Gone.swift: has a ceiling but is gone')))
})

test('ADEV-123: a new host or a new URLSession fails; a listed host or a comment does not', () => {
  const sessionFiles = rules.find((r) => r.id === 'talks-only-to-its-server').sessionFiles
  const root = fixture({
    'docs/NETWORK_POLICY.md': 'policy\n',
    ...Object.fromEntries(sessionFiles.map((f) => [f, 'let s = URLSession(configuration: c)\n'])),
    'Astrid App/Core/Services/Telemetry.swift': 'let url = URL(string: "https://metrics.astrid.cc/collect")!\n',
    'Astrid Mac/Side.swift': 'let s = URLSession(configuration: .default)\n',
    'Astrid App/Core/Services/Fine.swift': '// https://astrid.cc in a comment is fine\nlet help = URL(string: "https://docs.github.com/x")\n',
  })
  const found = violations(root, 'talks-only-to-its-server').map((v) => `${v.file}:${v.line}`)
  assert.deepEqual(found.sort(), ['Astrid App/Core/Services/Telemetry.swift:1', 'Astrid Mac/Side.swift:1'])
})

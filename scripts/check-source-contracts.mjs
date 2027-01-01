#!/usr/bin/env node
// check-source-contracts.mjs — the source-tree contracts the compiler cannot check (AITD-533).
//
// Ninety unit-test files used to read the repository and assert on source text, inside a
// simulator boot, once per platform. The good ones encode a rule nothing else can: a tree-wide
// `URLSession.shared` ban, no backend client in a view, a localized key in every language, the
// Mac's App Sandbox allowlist. Those live here now, run once from `predeploy.sh`, and print the
// file:line they matched. The brittle ones — "this file still names that helper" — were deleted.
//
//   node scripts/check-source-contracts.mjs            # every rule, against this checkout
//   node scripts/check-source-contracts.mjs --only id  # one rule (repeatable)
//   node scripts/check-source-contracts.mjs --list     # the rules and why each exists
//
// Self-tests: scripts/test-check-source-contracts.mjs, in `npm run test:scripts`. Each rule has a
// fixture that must trip it, so a rule that has quietly stopped matching anything fails there.
//
// A rule returns { violations: [{ file, line, message }], notes: [string] }. A note is a visible
// skip (astrid-web not checked out next to this repo), never a silent one.

import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'

export const LANGUAGES = ['en', 'es', 'fr', 'de', 'it', 'ja', 'ko', 'nl', 'pt', 'ru', 'zh-Hans', 'zh-Hant']
const STRINGS_DIR = 'Astrid App/Resources/Localizations'
export const TOKENS_FILE = 'Astrid App/Utilities/AstridTokens.swift'
export const DESIGN_CATALOG = 'Astrid App/Resources/AstridDesign.xcassets'

// ─── Reading the tree ───────────────────────────────────────────────────────────────────────────

export function makeContext(root, { webDir } = {}) {
  const cache = new Map()
  const ctx = {
    root,
    webDir,
    abs: (rel) => path.join(root, rel),
    exists: (rel) => fs.existsSync(path.join(root, rel)),
    isDir: (rel) => {
      try { return fs.statSync(path.join(root, rel)).isDirectory() } catch { return false }
    },
    read(rel) {
      if (!cache.has(rel)) cache.set(rel, fs.readFileSync(path.join(root, rel), 'utf8'))
      return cache.get(rel)
    },
    tryRead(rel) {
      try { return ctx.read(rel) } catch { return null }
    },
    /** Every file under `dirs` with one of `extensions`, repo-relative, sorted. */
    files(dirs, extensions = ['.swift']) {
      const out = []
      const walk = (rel) => {
        let entries
        try { entries = fs.readdirSync(path.join(root, rel), { withFileTypes: true }) } catch { return }
        for (const entry of entries) {
          const child = rel ? `${rel}/${entry.name}` : entry.name
          if (entry.isDirectory()) {
            if (entry.name === 'build' || entry.name.startsWith('.')) continue
            walk(child)
          } else if (extensions.some((ext) => entry.name.endsWith(ext))) {
            out.push(child)
          }
        }
      }
      for (const dir of dirs) walk(dir)
      return out.sort()
    },
    /** Swift files directly in the repository root (`AstridApp.swift` lives there). */
    rootSwiftFiles() {
      return fs.readdirSync(root).filter((name) => name.endsWith('.swift')).sort()
    },
    lines: (rel) => ctx.read(rel).split('\n'),
    /** A property list as JSON, through plutil — the same parser Xcode uses. */
    plist(rel) {
      const json = execFileSync('plutil', ['-convert', 'json', '-o', '-', path.join(root, rel)], { encoding: 'utf8' })
      return JSON.parse(json)
    },
    /** One language's Localizable.strings as key → value. */
    strings(language) {
      const key = `strings:${language}`
      if (!cache.has(key)) cache.set(key, parseStrings(ctx.tryRead(`${STRINGS_DIR}/${language}.lproj/Localizable.strings`) ?? ''))
      return cache.get(key)
    },
  }
  return ctx
}

export function parseStrings(text) {
  const map = new Map()
  for (const match of text.matchAll(/^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;/gm)) {
    map.set(match[1], match[2])
  }
  return map
}

/** Every argument numbered and untyped, so `%@` and `%d` compare equal to core's `%1$@`. */
function numberedArguments(text) {
  let next = 0
  return text.replace(/%(?:(\d+)\$)?(?:@|l*d)/g, (_, index) => `%${index ?? ++next}$@`)
}

/** The app strings under `prefix` that differ from core's shared catalog, per language. */
export function coreWordViolations({ sources, core, app, prefix }) {
  const v = []
  for (const [key, { ios }] of Object.entries(sources)) {
    if (!key.startsWith(prefix)) continue
    for (const lang of LANGUAGES) {
      const want = core[lang].get(key)
      const have = app[lang].get(ios)
      if (have !== undefined && numberedArguments(have) === want) continue
      v.push({ file: `${STRINGS_DIR}/${lang}.lproj/Localizable.strings`, line: 0,
        message: `"${ios}" ${have === undefined ? 'is missing' : `says "${have}"`}; astrid-core says "${want}"` })
    }
  }
  return v
}

const isComment = (line) => {
  const t = line.trim()
  return t.startsWith('//') || t.startsWith('*') || t.startsWith('/*')
}

/** A rule over every line of every file in `files`, skipping comment lines. */
function eachCodeLine(ctx, files, visit) {
  const violations = []
  for (const file of files) {
    ctx.lines(file).forEach((line, index) => {
      if (isComment(line)) return
      const message = visit(line, file, index)
      if (message) violations.push({ file, line: index + 1, message })
    })
  }
  return violations
}

/** Every directory a rule walks must exist, or the rule is walking nothing. */
function missingDirs(ctx, dirs) {
  return dirs.filter((dir) => !ctx.isDir(dir))
    .map((dir) => ({ file: dir, line: 0, message: 'is not there — this rule is walking nothing' }))
}

function missingFile(ctx, file) {
  return ctx.exists(file) ? [] : [{ file, line: 0, message: 'is not there — rename the rule along with it' }]
}

const lineOf = (text, index) => text.slice(0, index).split('\n').length

// ─── Twin views (ADEV-956) ──────────────────────────────────────────────────────────────────────

export const TWIN_REGISTER = 'scripts/twin-views.json'

/**
 * What changed since the base, for `twins-change-together`: the files that differ from it
 * (committed, staged, unstaged and untracked) and the register as it was there. The base is
 * `base` when given, else the merge-base with origin/main. No git, or no base: `note` says the
 * diff half was skipped.
 */
export function twinDiff(root, registerPath, base) {
  const git = (...args) => execFileSync('git', ['-C', root, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
  let rev = base
  try {
    if (git('rev-parse', '--show-toplevel').trim() !== fs.realpathSync(root)) throw new Error('not its own repository')
    rev ||= git('merge-base', 'HEAD', 'origin/main').trim()
  } catch {
    return { note: 'no git base (origin/main) to diff against — the twin register was checked, not what changed' }
  }
  const changed = new Set([
    ...git('diff', '--name-only', rev).split('\n'),
    ...git('ls-files', '--others', '--exclude-standard').split('\n'),
  ].filter(Boolean))
  let baseRegister = null
  try { baseRegister = JSON.parse(git('show', `${rev}:${registerPath}`)) } catch { /* new register */ }
  return { changed, baseRegister }
}

/**
 * The twin register's violations. `changed` (a Set of repo paths) and `baseRegister` come from
 * `twinDiff`; without `changed`, only the register itself is checked.
 */
export function twinViolations(register, { changed, baseRegister, exists = () => true } = {}) {
  const out = []
  const twins = register.twins ?? []
  if (twins.length > register.budget) {
    out.push({ file: TWIN_REGISTER, line: 0, message: `holds ${twins.length} twins, above its budget of ${register.budget} — the number of twins only goes down; share a view instead` })
  }
  if (baseRegister && register.budget > baseRegister.budget) {
    out.push({ file: TWIN_REGISTER, line: 0, message: `raises the twin budget from ${baseRegister.budget} to ${register.budget} — it only goes down` })
  }
  for (const twin of twins) {
    for (const file of [...(twin.ios ?? []), ...(twin.mac ?? [])]) {
      if (!exists(file)) out.push({ file, line: 0, message: `is in the twin register (${twin.pattern}) but is not there — point the register at its new name, or delete the twin once one view serves both` })
    }
    if (!changed) continue
    const ios = (twin.ios ?? []).filter((f) => changed.has(f))
    const mac = (twin.mac ?? []).filter((f) => changed.has(f))
    if ((ios.length > 0) === (mac.length > 0)) continue
    const before = new Set(baseRegister?.twins?.find((t) => t.pattern === twin.pattern)?.platform ?? [])
    if ((twin.platform ?? []).some((line) => !before.has(line))) continue
    const [touched, left] = ios.length ? [ios, twin.mac] : [mac, twin.ios]
    out.push({ file: touched[0], line: 0,
      message: `changes the ${twin.pattern} twin on one platform only — change ${left.join(', ')} too, or add a line to its \`platform\` list in ${TWIN_REGISTER} saying why the difference is the platform's` })
  }
  return out
}

/**
 * The settings views that do not say whom they serve. `views` is the register's `settingsViews`;
 * `sources` maps each Swift file to its text. A view counts once a registered one names it and it is
 * called a tab, page, section, group, editor or row: that is how a new section gets on screen.
 */
export function settingsViewViolations(views, sources) {
  const out = []
  const declared = new Map()
  for (const [file, text] of Object.entries(sources)) {
    for (const match of text.matchAll(/^( *(?:private |fileprivate )?)struct (\w+)(?:<[^{]*>)?: View\b/gm)) {
      if (!match[1].trim()) declared.set(match[2], file)
    }
  }
  const registered = new Set(views.map((v) => v.view))
  for (const { view, serves, reason } of views) {
    const file = declared.get(view)
    if (!file) { out.push({ file: TWIN_REGISTER, line: 0, message: `settingsViews names ${view}, which no file declares` }); continue }
    if (!['both', 'list', 'project'].includes(serves)) out.push({ file: TWIN_REGISTER, line: 0, message: `${view} must serve "both", "list" or "project"` })
    else if (serves !== 'both' && !reason?.trim()) out.push({ file: TWIN_REGISTER, line: 0, message: `${view} serves only a ${serves} and gives no reason — make it serve both (\`SettingsSubject\`), or say why it cannot` })
    // Only this view's own body: a file can hold others (`ListProjectViews.swift` has the sidebar's).
    const from = sources[file].search(new RegExp(`^(?:\\w+ )?struct ${view}\\b`, 'm'))
    const end = sources[file].indexOf('\n}', from)
    const code = sources[file].slice(from, end < 0 ? undefined : end).replace(/\/\/.*$/gm, '')
    for (const [, name] of code.matchAll(/\b([A-Z]\w*(?:Tab|Page|Section|Sections|Groups|Editor|Row|Rows))\s*[({]/g)) {
      if (registered.has(name) || !declared.has(name)) continue
      registered.add(name)
      out.push({ file: declared.get(name), line: 0, message: `${name} is drawn in settings (${view}) but is not in \`settingsViews\` in ${TWIN_REGISTER} — say whether it serves a list, a project or both` })
    }
  }
  return out
}

// ─── The rules ──────────────────────────────────────────────────────────────────────────────────

export const rules = [
  {
    id: 'mac-target-uikit',
    why: 'The Astrid Mac target compiles every file under `Astrid App/` except those its pbxproj exception set ("Exceptions for \"Astrid App\" folder in \"Astrid Mac\" target") lists, so a new view under a shared folder that imports UIKit without `#if os(iOS)` breaks the Mac build. Step 7 builds only iOS, so it used to surface at step 8 (the Mac brand audit), about 20 minutes into predeploy (ADEV-777, found on ADEV-758).',
    run(ctx) {
      const pbx = 'Astrid App.xcodeproj/project.pbxproj'
      const text = ctx.tryRead(pbx)
      if (text === null) return missingFile(ctx, pbx)
      const set = /Exceptions for "Astrid App" folder in "Astrid Mac" target \*\/ = \{[\s\S]*?membershipExceptions = \(([\s\S]*?)\);/.exec(text)
      if (!set) return [{ file: pbx, line: 0, message: 'has no "Astrid App" exception set for the Astrid Mac target — this rule cannot tell which files the Mac compiles' }]
      const excluded = set[1].split('\n').map((l) => l.trim().replace(/,$/, '').replace(/^"|"$/g, '')).filter(Boolean)
      const skipsMac = (rel) => excluded.some((e) => rel === e || rel.startsWith(`${e}/`))
      const v = []
      for (const file of ctx.files(['Astrid App'])) {
        if (skipsMac(file.slice('Astrid App/'.length))) continue
        let depth = 0
        ctx.read(file).split('\n').forEach((line, index) => {
          const t = line.trim()
          if (/^#if\b/.test(t)) depth += 1
          else if (/^#endif\b/.test(t)) depth = Math.max(0, depth - 1)
          else if (depth === 0 && /^(@\w+\s+)?import\s+UIKit\b/.test(t)) {
            v.push({ file, line: index + 1, message: 'imports UIKit outside #if os(iOS), and the Mac target compiles it — wrap the file in #if os(iOS) or add it to the Mac exception set' })
          }
        })
      }
      return v
    },
  },
  {
    id: 'shared-url-session',
    why: '`URLSession.shared` skips the timeout, the path-safety backstop and the UI-test cookie isolation `AstridHTTP` applies (AITD-338, AITD-353).',
    run(ctx) {
      const dirs = ['Astrid App/Core', 'Astrid App/Views', 'Astrid App/Utilities', 'Astrid App/ViewModels', 'Astrid Mac']
      const files = ctx.files(dirs).filter((f) => !f.startsWith('Astrid App/Core/Networking/'))
      return [...missingDirs(ctx, [...dirs, 'Astrid App/Core/Networking']),
        ...eachCodeLine(ctx, files, (line) => line.includes('URLSession.shared')
          && 'sends through URLSession.shared — use AstridHTTP.session, or a service method in a view')]
    },
  },
  {
    id: 'initials-in-accent-text',
    why: 'astrid-core DS38 (ADEV-404, ADEV-426): the initials standing in for a photo sit on the accent in `Theme.accentText`, the ink a brand pairs with its accent. `.white` ignores a partner whose accent needs dark ink. Draw them with `InitialsAvatar`.',
    run(ctx) {
      const dirs = ['Astrid App/Views']
      const violations = []
      for (const file of ctx.files(dirs)) {
        const lines = ctx.read(file).split('\n')
        lines.forEach((line, i) => {
          if (line.trim().startsWith('//') || !/\bText\([^)]*[iI]nitials/.test(line)) return
          // The Text's own modifiers: this line and the few that follow, up to the next view.
          const tail = [line]
          for (let j = i + 1; j < Math.min(lines.length, i + 4); j++) {
            if (!lines[j].trim().startsWith('.')) break
            tail.push(lines[j])
          }
          if (tail.some((l) => /\.(foregroundColor|foregroundStyle)\((Color)?\.white\)/.test(l))) {
            violations.push({ file, line: i + 1, message: 'draws initials in .white — use InitialsAvatar (Theme.accentText on Theme.accent)' })
          }
        })
      }
      return [...missingDirs(ctx, dirs), ...violations]
    },
  },
  {
    id: 'settings-gear-one-colour',
    why: 'ADEV-1165: the settings gear is one colour within a theme, in every view of a list. "Hide completed" is a filter on the list and not on the board, so a gear tinted while filters are on turned from blue to white with the view. VoiceOver says "Filtered"; the gear does not change. ADEV-1556: nor does a filter button (My Tasks, a project), which sits in the same header.',
    run(ctx) {
      const dirs = ['Astrid App/Views', 'Astrid Mac/App', 'Astrid Mac/Views']
      const violations = []
      for (const file of ctx.files(dirs)) {
        const lines = ctx.read(file).split('\n').map((l) => l.replace(/\/\/.*$/, ''))
        lines.forEach((line, i) => {
          const gear = /"gearshape"|\bsettingsSymbol\b|systemImage: Self\.symbol\b/.test(line)
          // A saved filter's sidebar icon is this glyph in plain accent, so only a tint by state counts.
          if (!gear && !/"line\.3\.horizontal\.decrease\.circle/.test(line)) return
          // The icon's own modifiers, up to the next view.
          for (let j = i; j < lines.length && (j === i || lines[j].trim().startsWith('.')); j++) {
            const colour = lines[j].match(/\.(?:foregroundColor|foregroundStyle|tint)\((.*)$/)
            if (colour && (gear ? /\?|accent/i : /\?/).test(colour[1])) {
              violations.push({ file, line: j + 1, message: `tints the ${gear ? 'settings gear' : 'filter button'} by state — draw it in the theme's text colour, always` })
            }
          }
        })
      }
      return [...missingDirs(ctx, dirs), ...violations]
    },
  },
  {
    id: 'settings-rows-use-label',
    why: 'ADEV-1182: a list lines up the text of its `Label` rows, whatever the width of their icons. A Settings row built as `HStack { Image; Text }` starts its text wherever its own icon ends, so "Apple Reminders", "GitHub Issues" and "Google Tasks" each began at a different place.',
    run(ctx) {
      const file = 'Astrid App/Views/Settings/SettingsView.swift'
      const text = ctx.tryRead(file)
      if (text === null) return missingFile(ctx, file)
      const lines = text.split('\n')
      const violations = []
      lines.forEach((line, i) => {
        if (isComment(line) || !/\bHStack \{\s*$/.test(line)) return
        const first = lines.slice(i + 1).find((l) => l.trim() && !isComment(l))
        if (/^\s*Image\(/.test(first ?? '')) {
          violations.push({ file, line: i + 1, message: 'lays out a row\'s icon and text by hand — use Label { … } icon: { … }, so the text lines up with the other rows' })
        }
      })
      return violations
    },
  },
  {
    id: 'ui-calls-a-service',
    why: 'ASTRID.md §0 rule 1: UI and utility code reach the backend through the service layer, on both targets (AITD-319). Widened from six audited views to every view.',
    run(ctx) {
      const dirs = ['Astrid App/Views', 'Astrid App/ViewModels', 'Astrid App/Utilities', 'Astrid Mac/App', 'Astrid Mac/Views']
      return [...missingDirs(ctx, dirs),
        ...eachCodeLine(ctx, ctx.files(dirs), (line) => /\b(Astrid)?APIClient\.shared\b/.test(line)
          && 'calls a network client directly — add the method to a service and call that')]
    },
  },
  {
    id: 'silent-writes',
    why: 'A write that throws and is swallowed with `try?` loses the edit with nothing said (AITD-406 on iOS, f1f0cb13 on Mac). iOS checks the direct-API writes the Outbox does not back, and completing a task (ADEV-1590); the Mac checks every write.',
    run(ctx) {
      const scopes = [
        { files: ctx.files(['Astrid App/Views']), methods: ['addMember', 'removeMember', 'updateMemberRole'] },
        { files: ctx.files(['Astrid App/Views', 'Astrid App/Core/Notifications', 'Astrid App/Core/Tasks']), methods: ['completeTask'] },
        {
          files: ctx.files(['Astrid Mac']),
          methods: ['createTask', 'updateTask', 'deleteTask', 'completeTask', 'createList', 'updateList',
            'updateListAdvanced', 'deleteList', 'addMember', 'removeMember', 'updateMemberRole',
            'createComment', 'deleteComment', 'sendMessage', 'reorderTasks', 'moveTask', 'makeSubtask'],
        },
      ]
      return [...missingDirs(ctx, ['Astrid App/Views', 'Astrid Mac']), ...scopes.flatMap(({ files, methods }) =>
        eachCodeLine(ctx, files, (line) => {
          if (!line.includes('try? await')) return null
          const method = methods.find((m) => line.includes(`${m}(`))
          return method && `try? await …${method}( swallows a failed write — report it through AppActions/AppErrorCenter`
        }))]
    },
  },
  {
    id: 'legacy-member-arrays',
    why: '`listMembers` is the source of truth for roles; the legacy `admins`/`members` arrays are ignored by web and must be by every membership surface (ASTRID.md §8 row 3).',
    run(ctx) {
      const files = ['Astrid App/Views/Tasks/CommentSectionViewEnhanced.swift', 'Astrid App/Views/Lists/ListMembershipTab.swift',
        'Astrid App/Views/Lists/ListSettingsModal.swift', 'Astrid Mac/Views/MacListMembershipTab.swift']
      return [...files.flatMap((f) => missingFile(ctx, f)), ...eachCodeLine(ctx, files.filter(ctx.exists), (line) => {
        const code = line.split('//')[0].replace(/"(?:\\.|[^"\\])*"/g, '""')
        const hit = /\.(admins|members)(?![A-Za-z0-9_])/.exec(code)
        return hit && `reads the legacy .${hit[1]} array — ask listMembers`
      })]
    },
  },
  {
    id: 'view-fields-stay-per-user',
    why: 'Sort and filter fields are per-user on the server (AITD-394): an editor that sends them with an unrelated list edit silently reverts that user\'s own view.',
    run(ctx) {
      const viewFields = ['sortBy', 'filterPriority', 'filterAssignee', 'filterDueDate', 'filterCompletion',
        'filterRepeating', 'filterAssignedBy', 'filterInLists']
      const identity = ['name', 'description', 'color', 'imageUrl', 'privacy', 'defaultPriority', 'defaultDueDate', 'defaultAssigneeId']
      const writesKey = (key, line) => {
        if (line.includes(`"${key}":`)) return true
        const at = line.indexOf(`["${key}"]`)
        if (at < 0) return false
        const rest = line.slice(at + key.length + 4).trimStart()
        return rest.startsWith('=') && !rest.startsWith('==')
      }
      const violations = []
      let scanned = 0
      for (const file of ctx.files(['Astrid App', 'Astrid Mac'])) {
        const code = ctx.lines(file).map((l) => l.trim())
        if (!code.some((l) => !l.startsWith('//') && identity.some((k) => writesKey(k, l)))) continue
        scanned += 1
        code.forEach((line, index) => {
          if (line.startsWith('//')) return
          for (const field of viewFields.filter((f) => writesKey(f, line))) {
            let cursor = index - 1
            while (cursor >= 0 && (code[cursor] === '' || code[cursor].startsWith('//'))) cursor -= 1
            const guarded = cursor >= 0 && code[cursor].startsWith('if ') && code[cursor].includes('!=')
            if (!guarded) violations.push({ file, line: index + 1, message: `sends "${field}" with a list edit — send only what changed, or guard it with if edited.x != original.x` })
          }
        })
      }
      if (scanned === 0) violations.push({ file: 'Astrid App', line: 0, message: 'found no list editors to scan — the heuristic has rotted' })
      return violations
    },
  },
  {
    id: 'platform-header',
    why: 'Analytics tell iOS and Mac apart by `x-platform` (AITD-301): one definition, `AnalyticsPlatformHeader`, and every Astrid-bound request stamps it; third parties never get it.',
    run(ctx) {
      const files = ctx.files(['Astrid App', 'Astrid Mac'])
      const violations = eachCodeLine(ctx, files.filter((f) => !f.endsWith('/AnalyticsPlatformHeader.swift')), (line) => {
        const literal = ['"ios-app"', '"mac-app"', '"x-platform"'].find((l) => line.includes(l))
        return literal && `spells ${literal} — use AnalyticsPlatformHeader`
      })
      const thirdPartyOnly = new Set(['GoogleSignInManager.swift'])
      for (const file of files) {
        const text = ctx.read(file)
        const name = path.basename(file)
        if (!text.includes('URLRequest(url:')) continue
        if (thirdPartyOnly.has(name)) {
          if (text.includes('AnalyticsPlatformHeader')) violations.push({ file, line: 0, message: 'talks to a third party and must not send our platform header' })
          continue
        }
        const astridBound = text.includes('Constants.API.baseURL') || text.includes('baseURL.appendingPathComponent') || text.includes('baseURL:')
        if (astridBound && !text.includes('AnalyticsPlatformHeader')) {
          violations.push({ file, line: 0, message: 'builds requests to the Astrid backend without identifying the platform' })
        }
      }
      for (const name of ['PasskeyManager.swift', 'AttachmentService.swift', 'OAuthManager.swift', 'AstridAPIClient.swift']) {
        const file = files.find((f) => path.basename(f) === name)
        if (!file) violations.push({ file: name, line: 0, message: 'not found — if it was renamed, keep it covered' })
        else if (!ctx.read(file).includes('AnalyticsPlatformHeader')) violations.push({ file, line: 0, message: 'must identify the platform on its requests' })
      }
      const client = 'Astrid App/Core/Networking/AstridAPIClient.swift'
      if (ctx.exists(client)) {
        const text = ctx.read(client)
        const accept = text.split('forHTTPHeaderField: "Accept"').length - 1
        const platform = text.split('AnalyticsPlatformHeader.headerName').length - 1
        if (accept === 0 || platform < accept) {
          violations.push({ file: client, line: 0, message: `sets Accept in ${accept} builders but the platform header in ${platform}` })
        }
      }
      return violations
    },
  },
  {
    id: 'talks-only-to-its-server',
    why: 'The app talks to the server it is pointed at and nowhere else (ADEV-123): a partner running the stock app on their own server is promised that nothing goes to Graceful Tools (docs/NETWORK_POLICY.md). A host typed into app source must be on this list with its reason, and only the listed files may open a network session.',
    // Every host the app source may name, and why. Adding one is a change to the published
    // policy: update docs/NETWORK_POLICY.md in the same commit.
    hosts: {
      'localhost': 'a developer\'s own server (DEBUG picker, ASTRID_DEV_SERVER_URL)',
      '127.0.0.1': 'development, and the UI-test offline address that answers nothing',
      'accounts.google.com': 'native Google sign-in, only on the build\'s own server (ADEV-119)',
      'oauth2.googleapis.com': 'native Google sign-in token exchange, as above',
      'console.anthropic.com': 'a help page the person opens in the browser (AI keys)',
      'platform.openai.com': 'a help page the person opens in the browser (AI keys)',
      'aistudio.google.com': 'a help page the person opens in the browser (AI keys)',
      'developer.meta.com': 'a help page the person opens in the browser (AI keys)',
      'docs.github.com': 'a help page the person opens in the browser (Copilot setup)',
      'www.npmjs.com': 'a help page the person opens in the browser (agent SDK)',
      'your-server.com': 'placeholder text in an empty field',
      'example.com': 'a UI-test fixture',
    },
    // The files that may open a URLSession. Each sends only to the server in use, except
    // GoogleSignInManager (via AstridHTTP.remoteURL) on the build's own server.
    sessionFiles: [
      'Astrid App/Core/Networking/AstridAPIClient.swift',
      'Astrid App/Core/Networking/AstridHTTP.swift',
      'Astrid App/Core/Networking/ServerSwitcher.swift',
      'Astrid App/Core/Authentication/OAuthManager.swift',
      'Astrid App/Core/Services/AttachmentService.swift',
    ],
    run(ctx) {
      const files = ctx.files(['Astrid App', 'Astrid Mac', 'Astrid', 'Shared'])
      const violations = eachCodeLine(ctx, files, (line) => {
        const code = line.replace(/comment:\s*"(?:\\.|[^"\\])*"/g, '').replace(/(^|[^:])\/\/.*$/, '$1')
        for (const match of code.matchAll(/https?:\/\/([A-Za-z0-9.-]+)/g)) {
          const host = match[1].toLowerCase()
          if (host === 'host' || Object.hasOwn(this.hosts, host)) continue
          return `names ${host} — the app talks only to the server in use (Constants.API.baseURL / ActiveServer); a new host is a change to docs/NETWORK_POLICY.md and this rule's list`
        }
        return null
      })
      for (const file of files) {
        if (this.sessionFiles.includes(file)) continue
        ctx.lines(file).forEach((line, index) => {
          if (isComment(line)) return
          if (/URLSession\s*\(/.test(line)) {
            violations.push({ file, line: index + 1, message: 'opens its own URLSession — send through AstridAPIClient / AstridHTTP, or add the file to this rule with the host it talks to' })
          }
        })
      }
      violations.push(...this.sessionFiles.flatMap((f) => missingFile(ctx, f)))
      if (!ctx.exists('docs/NETWORK_POLICY.md')) {
        violations.push({ file: 'docs/NETWORK_POLICY.md', line: 0, message: 'the published policy this rule enforces is missing' })
      }
      return violations
    },
  },
  {
    id: 'brand-url-scheme',
    why: 'The app\'s URL scheme is the brand\'s (`Brand.urlScheme`, AITD-616): a hardcoded `"astrid"` scheme makes a partner app answer — or send — Astrid\'s links and sign-in callbacks, so the two installed side by side fight over them. Build a URL with `Brand.appURL(...)`, compare with `Brand.urlScheme`.',
    pattern: /"astrid:\/\/|scheme\s*==\s*"astrid"|[Ss]cheme:\s*"astrid"|[Ss]cheme\s*=\s*"astrid"/,
    run(ctx) {
      const dirs = ['Astrid App', 'Astrid Mac']
      return [...missingDirs(ctx, dirs), ...eachCodeLine(ctx, ctx.files(dirs), (line) => this.pattern.test(line)
        && 'hardcodes the "astrid" URL scheme — use Brand.urlScheme / Brand.appURL')]
    },
  },
  {
    id: 'core-base-url-required',
    why: 'The server is always the shell\'s to name (AITD-651, astrid-web AWTD-1627): a core built with `require-base-url` has no default server and refuses a start config without `baseUrl` (`CONFIG_BASE_URL_REQUIRED`), so a white-label binary can never reach astrid.cc by omission. An optional `baseURL` on `CoreSession` would let a caller leave it out again — the app passes `Constants.API.baseURL`, a test any server (it runs with `background: false`).',
    pattern: /\bbaseURL:\s*String\?/,
    run(ctx) {
      const dirs = ['Packages/AstridCore/Sources']
      return [...missingDirs(ctx, dirs), ...eachCodeLine(ctx, ctx.files(dirs), (line) => this.pattern.test(line)
        && 'makes the core\'s server optional — `baseURL` is a required String')]
    },
  },
  {
    id: 'brand-art-catalogs',
    why: 'Each brand\'s art is compiled only into its own app (AITD-618): Astrid\'s character in `AstridArt-iOS/-Mac.xcassets`, the partner\'s icon and character in `PartnerArt-iOS/-Mac.xcassets`, and each app configuration excludes the other brand\'s catalogs and the other platform\'s (`EXCLUDED_SOURCE_FILE_NAMES`). Brand art in the shared `Assets.xcassets`, or a configuration that stops excluding, puts one brand\'s art in the other\'s app.',
    run(ctx) {
      const v = []
      const sets = (catalog) => [...new Set(ctx.files([catalog], ['.json'])
        .map((f) => f.slice(catalog.length + 1).split('/')[0]).filter((e) => e !== 'Contents.json'))]
      for (const plat of ['iOS', 'Mac']) {
        const dir = plat === 'iOS' ? 'Astrid App' : 'Astrid Mac'
        for (const cat of [`AstridArt-${plat}`, `PartnerArt-${plat}`]) {
          if (!ctx.isDir(`${dir}/${cat}.xcassets`)) v.push({ file: `${dir}/${cat}.xcassets`, line: 0, message: 'is not there — the brand art has nowhere to live' })
        }
        for (const set of sets(`${dir}/Assets.xcassets`)) {
          if (set === 'AstridCharacter.imageset' || set === 'AppIcon-Whitelabel.appiconset' || ctx.exists(`${dir}/PartnerArt-${plat}.xcassets/${set}`)) {
            v.push({ file: `${dir}/Assets.xcassets/${set}`, line: 0, message: 'is brand art in the shared catalog — move it to AstridArt or PartnerArt' })
          }
        }
        for (const set of sets(`${dir}/AstridArt-${plat}.xcassets`)) {
          if (set.endsWith('.appiconset') && set !== 'AppIcon.appiconset') v.push({ file: `${dir}/AstridArt-${plat}.xcassets/${set}`, line: 0, message: 'is a partner icon in Astrid\'s art' })
        }
      }
      const pbx = 'Astrid App.xcodeproj/project.pbxproj'
      const text = ctx.tryRead(pbx)
      if (text === null) return [...v, ...missingFile(ctx, pbx)]
      const wants = {
        '"Astrid App/Astrid App.entitlements"': ['PartnerArt-*.xcassets', 'AstridArt-Mac.xcassets'],
        '"Brands/Whitelabel/Whitelabel-iOS.entitlements"': ['AstridArt-*.xcassets', 'PartnerArt-Mac.xcassets'],
        '"Astrid Mac/Astrid Mac.entitlements"': ['PartnerArt-*.xcassets', 'AstridArt-iOS.xcassets'],
        '"Brands/Whitelabel/Whitelabel-Mac.entitlements"': ['AstridArt-*.xcassets', 'PartnerArt-iOS.xcassets'],
      }
      for (const block of text.match(/isa = XCBuildConfiguration;[\s\S]*?name = \w+;/g) ?? []) {
        const ent = /CODE_SIGN_ENTITLEMENTS = ("[^"]+"|\S+);/.exec(block)?.[1]
        if (!ent || !wants[ent]) continue
        const excluded = (/EXCLUDED_SOURCE_FILE_NAMES = "?([^";]*)"?;/.exec(block)?.[1] ?? '').split(/\s+/)
        const name = /name = (\w+);/.exec(block)[1]
        for (const want of wants[ent]) {
          if (!excluded.includes(want)) v.push({ file: pbx, line: 0, message: `${name} configuration signed with ${ent} does not exclude ${want}` })
        }
      }
      return v
    },
  },
  {
    id: 'german-informal-address',
    why: 'German addresses people as "du" everywhere, matching web (AITD-633; astrid-web AWTD-1607, `tests/i18n/german-informal-address-awtd-1607.test.ts`). Case-sensitive on purpose: lowercase "sie" (they) is fine. A string that truly means "They"/"Their" at a sentence start goes in `allowed` with a note.',
    pattern: /\b(Sie|Ihnen|Ihr|Ihre|Ihren|Ihrem|Ihrer|Ihres)\b/,
    allowed: new Set([]),
    run(ctx) {
      const files = ['Astrid App/Resources/Localizations/de.lproj/Localizable.strings',
        'Astrid App/Resources/Localizations/de.lproj/InfoPlist.strings']
      const v = []
      for (const file of files) {
        const text = ctx.tryRead(file)
        if (text === null) { v.push(...missingFile(ctx, file)); continue }
        text.split('\n').forEach((line, index) => {
          const m = /^\s*"([^"]+)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;/.exec(line)
          if (m && !this.allowed.has(m[1]) && this.pattern.test(m[2])) {
            v.push({ file, line: index + 1, message: `${m[1]} uses formal address ("Sie"/"Ihr…") — German says "du"` })
          }
        })
      }
      return v
    },
  },
  {
    id: 'private-network-address',
    why: 'A private-network address in tracked source is one machine on one network (AITD-351). Use ASTRID_DEV_SERVER_URL, or 192.0.2.x (TEST-NET-1) in a fixture.',
    pattern: /\b(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b/,
    run(ctx) {
      const files = [...['Info.plist', 'Info-Debug.plist'].filter(ctx.exists),
        ...ctx.files(['Astrid App', 'Astrid Mac', 'Astrid', 'Astrid AppTests'], ['.swift', '.plist'])]
      return eachCodeLine(ctx, files, (line) => {
        const hit = this.pattern.exec(line)
        return hit && `hardcodes the private address ${hit[0]}`
      })
    },
  },
  {
    id: 'due-day-names',
    why: 'Today / Tomorrow / Yesterday come from DueDateLabel, which is localized and right for all-day dates west of UTC (AITD-317). Widened to every view.',
    run(ctx) {
      const files = ctx.files(['Astrid App/Views', 'Astrid Mac'])
      const violations = []
      for (const file of files) {
        const lines = ctx.lines(file)
        const preview = lines.findIndex((l) => l.startsWith('#Preview') || /PreviewProvider/.test(l))
        lines.forEach((line, index) => {
          if (isComment(line) || (preview >= 0 && index >= preview)) return
          const code = line.replace(/comment:\s*"(?:\\.|[^"\\])*"/g, '')
          const literal = ['"Today"', '"Tomorrow"', '"Yesterday"'].find((l) => code.includes(l))
          if (literal) violations.push({ file, line: index + 1, message: `writes ${literal} as an English literal — route it through DueDateLabel` })
        })
      }
      // The day comparison itself is only banned where due dates are drawn: elsewhere a timed
      // instant (a comment's timestamp) is exactly what isDateInToday is for.
      const dueSurfaces = ['Astrid App/Views/Components/CompactTaskRow.swift', 'Astrid App/Views/Tasks/TaskRowView.swift',
        'Astrid App/Views/Chat/ChatMessageListView.swift', 'Astrid App/Views/Chat/ChatMessageBubble.swift',
        'Astrid Mac/Views/MacTaskRow.swift', 'Astrid Mac/App/MacQuickAddPreview.swift']
      violations.push(...dueSurfaces.flatMap((f) => missingFile(ctx, f)),
        ...eachCodeLine(ctx, dueSurfaces.filter(ctx.exists), (line) => /isDateIn(Today|Yesterday)/.test(line)
          && 're-implements the day comparison — it is wrong for all-day dates west of UTC'))
      return violations
    },
  },
  {
    id: 'attachment-path-names',
    why: 'An attachment name off the wire joined onto a temp directory can escape it; route it through AttachmentFileName.temporaryURL(in:for:).',
    run(ctx) {
      const files = ['Astrid App/Core/Services/AttachmentService.swift', 'Astrid App/Views/Components/AttachmentThumbnail.swift',
        'Astrid Mac/Views/MacTaskDetailView.swift', 'Astrid Mac/Views/MacCommentThread.swift']
      const joins = ['appendingPathComponent(fileName)', 'appendingPathComponent(file.name)', 'appendingPathComponent(name)',
        'appendingPathComponent(a.name)', '+ fileName)']
      return [...files.flatMap((f) => missingFile(ctx, f)), ...eachCodeLine(ctx, files.filter(ctx.exists), (line) =>
        line.includes('appendingPathComponent(') && joins.some((j) => line.includes(j))
        && 'joins an unsanitised attachment name onto a path')]
    },
  },
  {
    id: 'release-logging',
    why: '`print` is not compiled out of Release and evaluates its interpolation in the shipping binary (c6a0f9ba); an email in a log is an account identifier.',
    run(ctx) {
      const files = [...ctx.rootSwiftFiles(), ...ctx.files(['Astrid App', 'Astrid Mac', 'Shared', 'Astrid'])]
      const interpolatesEmail = (line) => {
        for (const match of line.matchAll(/\\\(/g)) {
          let depth = 1
          let i = match.index + 2
          const start = i
          while (i < line.length && depth > 0) {
            if (line[i] === '(') depth += 1
            if (line[i] === ')') depth -= 1
            if (depth > 0) i += 1
          }
          if (depth !== 0) break
          const expression = line.slice(start, i)
          if (expression.toLowerCase().includes('email') && !expression.includes('AppLog.redact')) return true
        }
        return false
      }
      const violations = []
      for (const file of files) {
        ctx.lines(file).forEach((line, index) => {
          const t = line.trim()
          if (t.startsWith('print(')) violations.push({ file, line: index + 1, message: 'bare print(…) ships in Release — use AppLog.debug(…)' })
          const isLog = ['print(', 'Swift.print(', 'AppLog.', 'logger.', 'PrivacyLogger.'].some((p) => t.startsWith(p))
          if (isLog && interpolatesEmail(line)) violations.push({ file, line: index + 1, message: 'logs an email address — wrap it in AppLog.redact(email:)' })
        })
      }
      return violations
    },
  },
  {
    id: 'sensitive-logging',
    why: 'Networking and auth paths must never log secrets, raw payloads, full URLs, headers or account identifiers (12d5372d).',
    run(ctx) {
      const files = ['Astrid App/Core/Networking/AstridAPIClient.swift', 'Astrid App/Core/Networking/AstridAPIClient+Auth.swift',
        'Astrid App/Core/Networking/AstridAPIClient+Account.swift', 'Astrid App/Core/Services/AttachmentService.swift',
        'Astrid App/Core/Authentication/AuthManager.swift', 'Astrid App/Core/Authentication/PasskeyManager.swift']
      const forbidden = ['sessionCookie.prefix', 'savedCookie.prefix', 'allHTTPHeaderFields', 'Request body:', 'Request body (with nulls):',
        'Response body:', 'Response body preview:', 'Error response: \\(responseString)', 'Response: \\(responseString)',
        'url.absoluteString', 'response.user.email', 'user.email']
      return [...files.flatMap((f) => missingFile(ctx, f)), ...eachCodeLine(ctx, files.filter(ctx.exists), (line) => {
        if (!line.includes('print(')) return null
        const fragment = forbidden.find((f) => line.includes(f))
        return fragment && `prints ${fragment}`
      })]
    },
  },
  {
    id: 'source-file-size',
    why: 'A ratchet (AITD-346): no production file crosses 1,000 lines except those recorded in scripts/source-size-ceilings.json, and those may not grow. Raising a ceiling is a decision, with a reason, in that file.',
    run(ctx) {
      const config = JSON.parse(ctx.read('scripts/source-size-ceilings.json'))
      const roots = config.roots
      const counts = new Map()
      for (const file of ctx.files(roots)) counts.set(file, (ctx.read(file).match(/\n/g) ?? []).length)
      const violations = []
      for (const [file, lines] of counts) {
        const ceiling = config.ceilings[file]?.lines ?? config.threshold
        if (lines > ceiling) violations.push({ file, line: 0, message: `${lines} lines, ceiling ${ceiling} — extract something, or raise the ceiling deliberately and say why` })
      }
      for (const [file, entry] of Object.entries(config.ceilings)) {
        if (!counts.has(file)) violations.push({ file, line: 0, message: 'has a ceiling but is gone — delete or rename the entry' })
        else if (counts.get(file) < entry.lines - config.slack) violations.push({ file, line: 0, message: `now ${counts.get(file)} lines but its ceiling is still ${entry.lines} — lower it` })
      }
      if (counts.size < 200) violations.push({ file: roots.join(', '), line: 0, message: `only ${counts.size} Swift files found — the roots are wrong` })
      for (const root of roots) {
        if (![...counts.keys()].some((f) => f.startsWith(`${root}/`))) violations.push({ file: root, line: 0, message: 'contributed no files' })
      }
      return violations
    },
  },
  {
    id: 'mac-hardcoded-strings',
    why: 'Mac UI strings come from Localizable.strings: a literal in Text/Button/Label/… is English in all twelve languages. A string that is deliberately not prose goes through Text(verbatim:). A String helper whose result is shown must not return a literal either (AITD-537).',
    run(ctx) {
      const sources = Object.fromEntries(ctx.files(['Astrid Mac']).map((f) => [f, ctx.read(f)]))
      if (Object.keys(sources).length === 0) return missingDirs(ctx, ['Astrid Mac'])
      return [...macLiteralViolations(sources), ...macHelperLiteralViolations(sources)]
    },
  },
  {
    id: 'springs-honour-reduce-motion',
    why: 'Reduce Motion means nothing springs or pops (AITD-624, DS17). A spring goes through ReducedMotion.spring/drawerSpring or MacMotion.spring, which resolve to no animation when the setting is on; a raw .spring( ignores it.',
    run(ctx) {
      const roots = ['Astrid App', 'Astrid Mac', 'Shared']
      const files = ctx.files(roots).filter((f) => !f.endsWith('/ReducedMotion.swift'))
      return [...missingDirs(ctx, roots), ...eachCodeLine(ctx, files, (line) =>
        /(^|[^A-Za-z.])\.(spring|interpolatingSpring|bouncy|snappy)\b(?!\s*:)/.test(line) &&
        'animates with a raw spring — use ReducedMotion.spring(…) (or MacMotion.spring) so Reduce Motion is honoured')]
    },
  },
  {
    id: 'ios-ui-tests-send-no-hardware-keys',
    why: 'A modifier key sent from an iOS UI test (`typeKey(_:modifierFlags:)`, e.g. ⌘A) makes the simulator remember a hardware keyboard, and the on-screen keyboard then stays hidden for every later test on that device, in that run and the next — CommentUITests failed in CI that way while passing locally (ADEV-214). Type with `typeText`, delete with `XCUIKeyboardKey.delete`. Mac UI tests are not affected.',
    run(ctx) {
      const dirs = ['Astrid AppUITests']
      return [...missingDirs(ctx, dirs), ...eachCodeLine(ctx, ctx.files(dirs), (line) =>
        /\.typeKey\s*\(/.test(line) &&
        'sends a hardware key from an iOS UI test — it hides the simulator\'s on-screen keyboard for later tests; use typeText')]
    },
  },
  {
    id: 'mac-ui-tests-capture-the-window',
    why: 'On macOS a full-screen capture shows the desktop of whoever runs the suite, so it can never be attached to a task as evidence (2026-12-06). Mac UI tests take pictures through MacWindowEvidence, which captures the app window or says in words that there was none.',
    run(ctx) {
      const dirs = ['Astrid MacUITests']
      return [...missingDirs(ctx, dirs), ...eachCodeLine(ctx, ctx.files(dirs), (line) =>
        (/\bXCUIScreen\s*\.\s*(main|screens)\b/.test(line) || /\b(app|XCUIApplication\(\))\s*\.\s*screenshot\s*\(/.test(line)) &&
        'captures the whole screen, which shows the desktop — use MacWindowEvidence.attachment(of:name:)')]
    },
  },
  {
    id: 'photo-library-uses-system-picker',
    why: 'Choosing a photo goes through the system Photos picker (`.photosPicker` / `PHPickerViewController`), which runs out of process and opens at once. `UIImagePickerController` with `.photoLibrary` loads the library in process inside a sheet, so tapping the profile-photo button showed a blank screen for seconds (AITD-675). The camera (`CameraCapturePicker`) is the one legitimate `UIImagePickerController`.',
    pattern: /sourceType\s*=\s*\.photoLibrary\b|sourceType\s*=\s*\.savedPhotosAlbum\b/,
    run(ctx) {
      const dirs = ['Astrid App']
      return [...missingDirs(ctx, dirs), ...eachCodeLine(ctx, ctx.files(dirs), (line) => this.pattern.test(line)
        && 'opens the photo library through UIImagePickerController — use .photosPicker (PHPicker) instead')]
    },
  },
  {
    id: 'mac-role-labels',
    why: 'A role renders through MacMemberRoleLabel.title(for:), which is localized; an English role word or a capitalized wire value is not (AITD-323).',
    run(ctx) {
      const files = ctx.files(['Astrid Mac/Views'])
      return [...missingDirs(ctx, ['Astrid Mac/Views']), ...eachCodeLine(ctx, files, (line) => {
        const word = ['Owner', 'Admin', 'Administrator', 'Member', 'Viewer'].find((w) => line.includes(`"${w}"`))
        if (word) return `spells the role "${word}" — use MacMemberRoleLabel.title(for:)`
        return /role\??\.capitalized/i.test(line) && 'capitalizes a role wire value — use MacMemberRoleLabel.title(for:)'
      })]
    },
  },
  {
    id: 'api-v1-is-complete',
    why: 'API v1 has every endpoint the apps call (AITD-349); a comment claiming otherwise is either wrong or a task nobody filed.',
    run(ctx) {
      // Comments included: a comment is exactly where such a claim lives.
      const violations = []
      for (const file of ctx.files(['Astrid App', 'Astrid Mac'])) {
        ctx.lines(file).forEach((line, index) => {
          if (/(not yet|TODO).{0,60}API v1/i.test(line)) violations.push({ file, line: index + 1, message: 'claims API v1 is missing an endpoint — file a task instead' })
        })
      }
      return violations
    },
  },
  {
    id: 'search-total',
    why: '`total` from GET /api/v1/search is null on every page but the last unless the caller passes includeTotal=true (AITD-321).',
    knownCallers: [],
    run(ctx) {
      const files = ctx.files(['Astrid App', 'Astrid Mac', 'Astrid', 'Shared'])
      const violations = []
      for (const file of files) {
        const text = ctx.read(file)
        if (!text.includes('/api/v1/search')) continue
        if (!this.knownCallers.includes(file)) violations.push({ file, line: lineOf(text, text.indexOf('/api/v1/search')), message: 'is a new caller of /api/v1/search — handle an absent total, then name it in knownCallers' })
        if (/let\s+total\s*:\s*Int(?!\?)/.test(text) && !text.includes('includeTotal')) violations.push({ file, line: 0, message: 'decodes a required `total` without passing includeTotal=true' })
      }
      // /api/v1/users/search and /api/v1/contacts/search left the Swift in AITD-620: both are
      // core commands now (`searchUsers`, `searchContacts`), which read only their result arrays.
      return violations
    },
  },
  {
    id: 'credential-storage',
    why: 'The OAuth access token lives in the Keychain and sign-out clears the old UserDefaults copy (562f3d02); the Google PKCE verifier is never persisted (968463ad).',
    run(ctx) {
      const checks = [
        ['Astrid App/Core/Authentication/KeychainService.swift', 'saveOAuthAccessToken', true],
        ['Astrid App/Core/Authentication/KeychainService.swift', 'deleteOAuthAccessToken', true],
        ['Astrid App/Core/Authentication/OAuthManager.swift', 'saveOAuthAccessToken', true],
        ['Astrid App/Core/Authentication/OAuthManager.swift', 'UserDefaults.standard.set(data, forKey: "oauth_token_cache")', false],
        ['Astrid App/Core/Authentication/OAuthManager.swift', 'removeObject(forKey: CacheKey.legacyToken)', true],
        ['Astrid App/Core/Authentication/AuthManager.swift', 'deleteOAuthAccessToken', true],
        ['Astrid App/Core/Authentication/AuthManager.swift', 'removeObject(forKey: "oauth_token_cache")', true],
        ['Astrid App/Core/Authentication/GoogleSignInManager.swift', 'UserDefaults.standard.set(codeVerifier', false],
        ['Astrid App/Core/Authentication/GoogleSignInManager.swift', 'UserDefaults.standard.removeObject(forKey: "GoogleOAuthCodeVerifier")', true],
        ['Astrid App/Core/Authentication/GoogleSignInManager.swift', 'codeVerifier: codeVerifier', true],
      ]
      return checks.flatMap(([file, text, wanted]) => {
        const source = ctx.tryRead(file)
        if (source === null) return missingFile(ctx, file)
        if (source.includes(text) === wanted) return []
        const at = source.indexOf(text)
        return [{ file, line: at >= 0 ? lineOf(source, at) : 0, message: wanted ? `no longer has ${text}` : `writes ${text} again` }]
      })
    },
  },
  {
    id: 'legacy-clients-retired',
    why: 'AstridAPIClient is the one HTTP client (AITD-504), and new writes use the v1 secure-files path so they do not persist rows in the old form.',
    run(ctx) {
      const patterns = [/\benum APIEndpoint\b/, /\bclass APIClient\b/, /\bAPIClientProtocol\b/, /(?<![A-Za-z])APIClient\.shared\b/, /\bas\?? APIError\b/]
      return [
        ...eachCodeLine(ctx, ctx.files(['Astrid App', 'Astrid Mac']), (line) => {
          const hit = patterns.find((p) => p.test(line))
          return hit && `references the retired legacy client (${hit.source})`
        }),
        ...eachCodeLine(ctx, ctx.files(['Astrid App', 'Astrid Mac', 'Astrid']), (line) =>
          line.includes('/api/secure-files/\\(') && 'builds the legacy /api/secure-files/ path — use /api/v1/secure-files/{id}'),
      ]
    },
  },
  {
    id: 'membership-goes-through-the-rules',
    why: 'The membership tabs act through ListMembershipActions (AITD-399), and every surface that decides "may I manage this list" asks ListPermissions rather than hand-rolling owner-or-admin.',
    run(ctx) {
      const tabs = ['Astrid App/Views/Lists/ListMembershipTab.swift', 'Astrid Mac/Views/MacListMembershipTab.swift']
      const direct = ['memberService.addMember', 'memberService.updateMemberRole', 'memberService.removeMember', 'memberService.cancelInvitation',
        'svc.addMember', 'svc.updateMemberRole', 'svc.removeMember', 'svc.cancelInvitation', 'svc.updateInvitationRole']
      const mustAsk = [...tabs.slice(0, 1), 'Astrid App/Views/Lists/ListSettingsModal.swift', tabs[1],
        'Astrid Mac/Views/MacListSettingsWindow.swift', 'Astrid Mac/Views/MacListMenu.swift']
      const mustNotHandRoll = [...mustAsk, 'Astrid Mac/App/MacRootView.swift']
      const present = (files) => files.filter(ctx.exists)
      return [
        ...[...new Set([...tabs, ...mustNotHandRoll])].flatMap((f) => missingFile(ctx, f)),
        ...eachCodeLine(ctx, present(tabs), (line) => {
          const call = direct.find((c) => line.includes(c))
          return call && `calls ${call} — go through ListMembershipActions`
        }),
        ...present(mustAsk).filter((f) => !ctx.read(f).includes('ListPermissions.'))
          .map((file) => ({ file, line: 0, message: 'must ask the shared rule, ListPermissions' })),
        ...eachCodeLine(ctx, present(mustNotHandRoll), (line) => {
          const form = ['role == .owner || role == .admin', 'myRole == "owner"'].find((f) => line.includes(f))
          return form && `hand-rolls the permission rule: ${form}`
        }),
      ]
    },
  },
  {
    id: 'muse-agent-mark',
    why: 'ai-muse is the simple-icons `meta` path in Meta blue, padded like the other circle-clipped marks (AITD-424).',
    run(ctx) {
      const muse = ctx.tryRead('Astrid App/Assets.xcassets/ai-muse.imageset/muse.svg')
      const copilot = ctx.tryRead('Astrid App/Assets.xcassets/ai-copilot.imageset/copilot.svg')
      if (muse === null || copilot === null) return [{ file: 'Astrid App/Assets.xcassets', line: 0, message: 'ai-muse or ai-copilot asset is gone' }]
      const viewBox = (svg) => /viewBox="[^"]*"/.exec(svg)?.[0]
      const file = 'Astrid App/Assets.xcassets/ai-muse.imageset/muse.svg'
      const v = []
      if (!muse.includes('M6.915 4.03c-1.968')) v.push({ file, line: 0, message: 'is not the simple-icons meta path' })
      if (muse.includes('M6.2 5.5c-2.6')) v.push({ file, line: 0, message: 'is the hand-drawn stand-in again' })
      if (!muse.includes('#0467DF')) v.push({ file, line: 0, message: 'lost Meta brand blue #0467DF' })
      if (viewBox(copilot) !== 'viewBox="-3 -3 30 30"') v.push({ file: 'Astrid App/Assets.xcassets/ai-copilot.imageset/copilot.svg', line: 0, message: 'changed the padding convention' })
      if (viewBox(muse) !== viewBox(copilot)) v.push({ file, line: 0, message: 'is not padded like copilot.svg' })
      return v
    },
  },
  {
    id: 'debug-only-local-network',
    why: 'The local-network ATS exception, Bonjour services and its usage string ship in Debug only (a5ce5620).',
    run(ctx) {
      const v = []
      const release = ctx.plist('Info.plist')
      const debug = ctx.plist('Info-Debug.plist')
      for (const key of ['NSAppTransportSecurity', 'NSBonjourServices', 'NSLocalNetworkUsageDescription']) {
        if (key in release) v.push({ file: 'Info.plist', line: 0, message: `carries ${key}, which is Debug-only` })
        if (!(key in debug)) v.push({ file: 'Info-Debug.plist', line: 0, message: `lost ${key}` })
      }
      if (!ctx.read('Astrid App.xcodeproj/project.pbxproj').includes('INFOPLIST_FILE = "Info-Debug.plist";')) {
        v.push({ file: 'Astrid App.xcodeproj/project.pbxproj', line: 0, message: 'no configuration uses Info-Debug.plist' })
      }
      return v
    },
  },
  {
    id: 'mac-entitlements',
    why: 'A key macOS does not define is rejected at upload (ITMS-90285, build #571) — after it builds, runs and notarizes. Reminders ride on the calendars entitlement, which must stay.',
    supported: new Set(['com.apple.security.app-sandbox', 'com.apple.security.network.client', 'com.apple.security.network.server',
      'com.apple.security.files.user-selected.read-only', 'com.apple.security.files.user-selected.read-write',
      'com.apple.security.files.downloads.read-write', 'com.apple.security.personal-information.addressbook',
      'com.apple.security.personal-information.calendars', 'com.apple.security.personal-information.location',
      'com.apple.security.device.camera', 'com.apple.security.device.microphone', 'com.apple.security.device.audio-input',
      'com.apple.security.print', 'com.apple.security.automation.apple-events', 'com.apple.security.application-groups',
      'com.apple.developer.applesignin', 'com.apple.developer.associated-domains', 'com.apple.developer.aps-environment',
      'keychain-access-groups']),
    run(ctx) {
      const v = []
      // The Whitelabel app's copies ship too (make-brand-variant.sh; Direct since AITD-618).
      const shipped = ['Astrid Mac/Astrid Mac.entitlements', 'Astrid Mac/Astrid Mac Direct.entitlements',
        ...['Brands/Whitelabel/Whitelabel-Mac.entitlements', 'Brands/Whitelabel/Whitelabel-Mac-Direct.entitlements'].filter(ctx.exists)]
      for (const file of [...shipped, 'ci_scripts/AstridMacCI.entitlements']) {
        if (!ctx.exists(file)) { v.push(...missingFile(ctx, file)); continue }
        const plist = ctx.plist(file)
        for (const key of Object.keys(plist)) if (!this.supported.has(key)) v.push({ file, line: 0, message: `${key} is not a macOS entitlement — the upload will be rejected` })
        if (shipped.includes(file) && !('com.apple.security.personal-information.calendars' in plist)) {
          v.push({ file, line: 0, message: 'lost the calendars entitlement, which grants Reminders access' })
        }
      }
      return v
    },
  },
  {
    id: 'mac-voice-add',
    why: 'Voice add on the Mac (ADEV-796) needs the audio-input entitlement in every sandboxed build, or the mic records silence, and both prompts in every Mac configuration, or macOS kills the app when it asks.',
    prompts: ['INFOPLIST_KEY_NSMicrophoneUsageDescription', 'INFOPLIST_KEY_NSSpeechRecognitionUsageDescription'],
    run(ctx) {
      const v = []
      const shipped = ['Astrid Mac/Astrid Mac.entitlements', 'Astrid Mac/Astrid Mac Direct.entitlements',
        ...['Brands/Whitelabel/Whitelabel-Mac.entitlements', 'Brands/Whitelabel/Whitelabel-Mac-Direct.entitlements'].filter(ctx.exists)]
      for (const file of shipped) {
        if (!ctx.exists(file)) { v.push(...missingFile(ctx, file)); continue }
        if (ctx.plist(file)['com.apple.security.device.audio-input'] !== true) {
          v.push({ file, line: 0, message: 'lacks com.apple.security.device.audio-input, so the voice-add mic hears nothing' })
        }
      }
      const pbx = 'Astrid App.xcodeproj/project.pbxproj'
      if (!ctx.exists(pbx)) return [...v, ...missingFile(ctx, pbx)]
      // A Mac app configuration is the one that declares the Reminders prompt.
      const configs = ctx.read(pbx).split(/\n\t\t[0-9A-F]{24} \/\* /).filter((b) => b.includes('INFOPLIST_KEY_NSRemindersFullAccessUsageDescription'))
      if (!configs.length) v.push({ file: pbx, line: 0, message: 'found no Mac configuration (none declares the Reminders prompt)' })
      for (const block of configs) {
        const name = block.split(' ')[0]
        for (const key of this.prompts) if (!block.includes(`${key} = `)) v.push({ file: pbx, line: 0, message: `Mac configuration ${name} lacks ${key}` })
      }
      return v
    },
  },
  {
    id: 'mac-text-size',
    why: 'Mac views set fonts with .macFont(…), so the text-size setting reaches them.',
    run(ctx) {
      const files = ctx.files(['Astrid Mac']).filter((f) => !f.endsWith('/MacTextSize.swift'))
      return eachCodeLine(ctx, files, (line) => /\.font\((?!scale:)/.test(line) && !line.includes('size: size *')
        && 'sets a font that ignores the text size — use .macFont(…)')
    },
  },
  {
    id: 'localized-keys',
    why: 'Every key the apps look up exists in all twelve languages — a missing key renders as its own name. Keys built at runtime are listed here; retired copy must stay gone.',
    // Built from parts at runtime, so the literal scan below cannot see them.
    requiredKeys: ['tasks.sync_pending_chip', 'tasks.sync_failed_chip',
      'settings.connections.category.app', 'settings.connections.category.token', 'settings.connections.category.webhook',
      'settings.connections.category.unknown', 'settings.connections.owner.you', 'settings.connections.owner.thirdParty',
      'settings.connections.owner.agent', 'lists.recently_completed', 'notifications.due_soon_title',
      'tasks.wont_do', 'tasks.reopen', 'tasks.wont_do_chip', 'tasks.remove_from_board', 'tasks.remove_from_board_confirm',
      'actions.remove', 'lists.sort_filters_personal_note', 'mac.quick_add_placeholder', 'update.available_title',
      'listInsights.days7', 'listInsights.days30', 'listInsights.days90'],
    retiredKeys: ['lists.sort_filters_shared_note'],
    run(ctx) {
      const v = []
      const missing = (key) => LANGUAGES.filter((l) => !ctx.strings(l).has(key))
      for (const lang of LANGUAGES) {
        if (ctx.strings(lang).size === 0) v.push({ file: `${STRINGS_DIR}/${lang}.lproj/Localizable.strings`, line: 0, message: 'is missing or empty' })
      }
      for (const file of ctx.files(['Astrid App', 'Astrid Mac', 'Shared', 'Astrid'])) {
        ctx.lines(file).forEach((line, index) => {
          if (isComment(line)) return
          for (const match of line.matchAll(/NSLocalizedString\(\s*"((?:[^"\\]|\\.)*)"/g)) {
            if (match[1].includes('\\(')) continue
            const absent = missing(match[1])
            if (absent.length) v.push({ file, line: index + 1, message: `"${match[1]}" is missing in ${absent.length === LANGUAGES.length ? 'every language' : absent.join(', ')}` })
          }
        })
      }
      for (const key of this.requiredKeys) {
        const absent = missing(key)
        if (absent.length) v.push({ file: STRINGS_DIR, line: 0, message: `"${key}" is missing in ${absent.join(', ')}` })
      }
      for (const key of this.retiredKeys) {
        const still = LANGUAGES.filter((l) => ctx.strings(l).has(key))
        if (still.length) v.push({ file: STRINGS_DIR, line: 0, message: `"${key}" was retired (AITD-394) but is still in ${still.join(', ')}` })
      }
      // AITD-512: the update card takes the app's name as an argument, so a partner build is not "A new Astrid".
      for (const lang of LANGUAGES) {
        const title = ctx.strings(lang).get('update.available_title')
        if (title && (title.includes('Astrid') || !title.includes('%@'))) v.push({ file: `${STRINGS_DIR}/${lang}.lproj/Localizable.strings`, line: 0, message: `update.available_title must take the brand name as %@, not spell it: "${title}"` })
      }
      const notifications = 'Astrid App/Core/Notifications/NotificationManager.swift'
      if (ctx.tryRead(notifications)?.includes('"Task Due Soon"')) v.push({ file: notifications, line: 0, message: 'hardcodes "Task Due Soon" — use notifications.due_soon_title' })
      // 3a4b6b1c: the Mac add field is a plain invitation in every language, never a syntax tip.
      for (const lang of LANGUAGES) {
        const value = ctx.strings(lang).get('mac.quick_add_placeholder')
        if (value === undefined) continue
        const file = `${STRINGS_DIR}/${lang}.lproj/Localizable.strings`
        if (['(', '（', '#'].some((m) => value.includes(m))) v.push({ file, line: 0, message: `mac.quick_add_placeholder carries a syntax tip: "${value}"` })
        if (!value.trim() || [...value].length > 32) v.push({ file, line: 0, message: `mac.quick_add_placeholder must be a short invitation: "${value}"` })
      }
      if (ctx.strings('en').get('mac.quick_add_placeholder') !== 'Add a task…') v.push({ file: `${STRINGS_DIR}/en.lproj/Localizable.strings`, line: 0, message: 'mac.quick_add_placeholder must read "Add a task…"' })
      return v
    },
  },
  {
    id: 'keyboard-shortcuts-match-web',
    why: 'The Mac\'s bare-key shortcuts are web\'s KEYBOARD_SHORTCUTS (6ac2968e): same keys, same handler. Read from astrid-web itself so drift fails instead of being transcribed by hand.',
    run(ctx) {
      const webRoot = ctx.webDir ? path.resolve(ctx.webDir) : path.resolve(ctx.root, '..', 'astrid-web')
      const webFile = path.join(webRoot, 'hooks', 'useKeyboardShortcuts.ts')
      if (!fs.existsSync(webFile)) {
        if (ctx.webDir) return [{ file: webFile, line: 0, message: 'ASTRID_WEB_DIR does not contain the keyboard contract' }]
        return { violations: [], notes: ['astrid-web is not checked out next to this repo — keyboard parity not checked'] }
      }
      const web = fs.readFileSync(webFile, 'utf8')
      const table = web.slice(web.indexOf('KEYBOARD_SHORTCUTS'), web.indexOf('] as const'))
      const webKeys = new Map()
      for (const m of table.matchAll(/\{\s*key:\s*"((?:[^"\\]|\\.)*)"[^}]*?action:\s*"(\w+)"(?:\s*,\s*param:\s*(\d+))?/g)) {
        webKeys.set(m[1], m[3] === undefined ? m[2] : `${m[2]}(${m[3]})`)
      }
      const macFile = 'Astrid Mac/Keyboard/KeyboardShortcuts.swift'
      const mac = ctx.tryRead(macFile)
      if (mac === null) return missingFile(ctx, macFile)
      const macKeys = new Map()
      // Keys are matched as string literals, so "]" — itself a shortcut — cannot end the array early.
      for (const m of mac.matchAll(/KeyBinding\(keys:\s*\[((?:\s*"(?:[^"\\]|\\.)*"\s*,?)*)\s*\][^\n]*?webAction:\s*"([^"]+)"/g)) {
        for (const k of m[1].matchAll(/"((?:[^"\\]|\\.)*)"/g)) macKeys.set(k[1], m[2])
      }
      const v = []
      if (webKeys.size === 0) v.push({ file: webFile, line: 0, message: 'no KEYBOARD_SHORTCUTS entries parsed — the table moved' })
      for (const [key, action] of webKeys) {
        if (!macKeys.has(key)) v.push({ file: macFile, line: 0, message: `web key "${key}" (${action}) has no Mac binding` })
        else if (macKeys.get(key) !== action) v.push({ file: macFile, line: 0, message: `key "${key}" is ${macKeys.get(key)} on Mac but ${action} on web` })
      }
      for (const key of macKeys.keys()) if (!webKeys.has(key)) v.push({ file: macFile, line: 0, message: `Mac-only bare key "${key}" — web has no such shortcut` })
      return v
    },
  },
  {
    id: 'design-tokens-vendored',
    why: '`AstridTokens.swift` is generated by astrid-core (`cargo xtask gen-design`) and vendored unchanged: a value changes in core `design/tokens.json`, never in the copy (AITD-605). Its `body-sha256` line must match, and when astrid-core is checked out next to this repo the file must be byte-identical to the one at the revision `core/Cargo.toml` pins.',
    run(ctx) {
      const file = TOKENS_FILE
      const text = ctx.tryRead(file)
      if (text === null) return missingFile(ctx, file)
      const [first, second, ...body] = text.split('\n')
      const declared = /^\/\/ body-sha256: ([0-9a-f]{64})$/.exec(second ?? '')
      if (!first?.startsWith('// GENERATED by `cargo xtask gen-design`') || !declared) {
        return [{ file, line: 1, message: 'has lost its generated header — re-vendor it from astrid-core' }]
      }
      const actual = createHash('sha256').update(body.join('\n')).digest('hex')
      if (actual !== declared[1]) {
        return [{ file, line: 2, message: `body hashes to ${actual}, not the declared ${declared[1]} — it was edited by hand; change astrid-core design/tokens.json and re-vendor` }]
      }
      const rev = /astrid-core = \{[^}]*rev = "([0-9a-f]+)"/.exec(ctx.tryRead('core/Cargo.toml') ?? '')?.[1]
      if (!rev) return [{ file: 'core/Cargo.toml', line: 0, message: 'names no astrid-core rev — cannot tell which tokens the app pins' }]
      const coreDir = path.resolve(ctx.root, '..', 'astrid-core')
      let pinned
      try {
        pinned = execFileSync('git', ['-C', coreDir, 'show', `${rev}:design/generated/apple/AstridTokens.swift`],
          { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
      } catch {
        return { violations: [], notes: [`astrid-core at ${rev.slice(0, 7)} is not checked out next to this repo — vendored tokens checked by hash only`] }
      }
      return pinned === text ? []
        : [{ file, line: 0, message: `differs from astrid-core ${rev.slice(0, 7)}'s design/generated/apple/AstridTokens.swift — re-vendor it at the pinned revision` }]
    },
  },
  {
    id: 'design-art-vendored',
    why: '`AstridDesign.xcassets` (the checkbox layers and agent marks) is generated by astrid-core (`cargo xtask gen-design`) and vendored unchanged, once, under `Astrid App/` so both apps compile it (ADEV-164). A shape changes in core `design/assets`, never in the copy: each SVG\'s `body-sha256` line must match, and when astrid-core is checked out next to this repo the catalog must be file-for-file identical to the one at the revision `core/Cargo.toml` pins.',
    run(ctx) {
      const dir = DESIGN_CATALOG
      const files = ctx.files([dir], ['.svg', '.json'])
      if (files.length === 0) return [{ file: dir, line: 0, message: 'is not there — vendor astrid-core design/generated/apple/AstridDesign.xcassets at the pinned revision' }]
      const v = []
      // The generated layers carry a body hash; the agent marks are logos copied verbatim, so
      // only the pinned-revision comparison below covers them.
      const generated = (file) => /\/checkbox-[^/]*\.svg$/.test(file) || ctx.read(file).startsWith('<!-- GENERATED')
      for (const file of files.filter((f) => f.endsWith('.svg') && generated(f))) {
        const [first, second, ...body] = ctx.read(file).split('\n')
        const declared = /^<!-- body-sha256: ([0-9a-f]{64}) -->$/.exec(second ?? '')
        if (!first?.startsWith('<!-- GENERATED by `cargo xtask gen-design`') || !declared) {
          v.push({ file, line: 1, message: 'has lost its generated header — re-vendor it from astrid-core' })
          continue
        }
        const actual = createHash('sha256').update(body.join('\n')).digest('hex')
        if (actual !== declared[1]) v.push({ file, line: 2, message: `body hashes to ${actual}, not the declared ${declared[1]} — it was edited by hand; change astrid-core design/assets and re-vendor` })
      }
      if (v.length) return v
      const rev = /astrid-core = \{[^}]*rev = "([0-9a-f]+)"/.exec(ctx.tryRead('core/Cargo.toml') ?? '')?.[1]
      if (!rev) return [{ file: 'core/Cargo.toml', line: 0, message: 'names no astrid-core rev — cannot tell which art the app pins' }]
      const coreDir = path.resolve(ctx.root, '..', 'astrid-core')
      const prefix = 'design/generated/apple/AstridDesign.xcassets/'
      const git = (...args) => execFileSync('git', ['-C', coreDir, ...args], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
      let pinned
      try {
        pinned = git('ls-tree', '-r', '--name-only', rev, prefix).split('\n').filter(Boolean).map((f) => f.slice(prefix.length))
      } catch {
        return { violations: [], notes: [`astrid-core at ${rev.slice(0, 7)} is not checked out next to this repo — vendored art checked by hash only`] }
      }
      const local = files.map((f) => f.slice(dir.length + 1))
      for (const rel of pinned) {
        if (!local.includes(rel)) v.push({ file: `${dir}/${rel}`, line: 0, message: `is missing — astrid-core ${rev.slice(0, 7)} has it; re-vendor the catalog` })
        else if (git('show', `${rev}:${prefix}${rel}`) !== ctx.read(`${dir}/${rel}`)) v.push({ file: `${dir}/${rel}`, line: 0, message: `differs from astrid-core ${rev.slice(0, 7)} — re-vendor it at the pinned revision` })
      }
      for (const rel of local) if (!pinned.includes(rel)) v.push({ file: `${dir}/${rel}`, line: 0, message: `is not in astrid-core ${rev.slice(0, 7)}'s catalog — it was added by hand` })
      return v
    },
  },
  {
    id: 'no-checkbox-pngs',
    why: 'The task checkbox is astrid-core\'s art, drawn by `TaskCheckboxArt` from the vendored `checkbox-box` / `checkbox-repeat` / `checkbox-check` layers and tinted with the palette\'s priority colour (ADEV-164, DS21). The 32 fixed-colour `check_box_*` PNGs drew the old colours, not the tokens or a partner\'s brand, and must not come back.',
    run(ctx) {
      return [...new Set(ctx.files(['Astrid App', 'Astrid Mac', 'Shared', 'Brands'], ['.json', '.png'])
        .map((f) => /^(.*\/check_box[^/]*\.imageset)\//.exec(f)?.[1]).filter(Boolean))]
        .map((file) => ({ file, line: 0, message: 'is a checkbox PNG set — draw TaskCheckboxArt from the core layers instead' }))
    },
  },  {
    id: 'agent-colour-is-a-token',
    why: 'The agent\'s name, icon and bubble read the palette\'s `agentInk` / `agent` / `agentBubble`, and a category tile reads a `category<Hue>` pair (ADEV-165, DS27/DS28). A system `.purple` is a fourth purple beside the three the agent bubble used to be on iOS and Mac (0.2, 0.14 and 0.8 opacity), and follows neither the theme nor a partner\'s tokens.',
    pattern: /(^|[^A-Za-z0-9_])\.purple\b/,
    run(ctx) {
      const roots = ['Astrid App', 'Astrid Mac', 'Shared']
      return [...missingDirs(ctx, roots), ...eachCodeLine(ctx, ctx.files(roots), (line) => this.pattern.test(line)
        && 'uses the system .purple — read palette.agentInk / agent / agentBubble (or a category pair) instead')]
    },
  },
  {
    id: 'nothing-below-board-cards',
    why: 'Jon, ADEV-752: "There should never be below card text. Make a design rule and enforce!" — after ADEV-743 ("In progress" under the card), ADEV-744 and an Estimate chip under an Inbox card. A board card says everything inside itself: a note goes on its meta row (`BoardCardMeta`) or inside `BoardTaskCardView`. The card slot draws the card and nothing beside it.',
    file: 'Astrid App/Views/Board/BoardColumnView.swift',
    run(ctx) {
      const missing = missingFile(ctx, this.file)
      if (missing.length) return missing
      const text = ctx.read(this.file)
      const start = text.indexOf('func cardSlot(')
      if (start < 0) return [{ file: this.file, line: 0, message: 'has no func cardSlot( — point this rule at the card slot\'s new name' }]
      const end = text.indexOf('.modifier(', start)
      const first = lineOf(text, start)
      const violations = []
      // The signature line names types (Task, Int, View); the body is what the slot draws.
      text.slice(start, end < 0 ? undefined : end).split('\n').slice(1).forEach((line, i) => {
        if (isComment(line)) return
        for (const match of line.replace(/\/\/.*$/, '').matchAll(/\b([A-Z]\w*)\s*[({]/g)) {
          if (match[1] === 'BoardTaskCardView') continue
          violations.push({ file: this.file, line: first + i + 1,
            message: `draws ${match[1]} beside the card — put it on the card (BoardCardMeta or BoardTaskCardView), never under it` })
        }
      })
      return violations
    },
  },
  {
    id: 'stacks-present-tasks',
    why: 'ADEV-851: a board card in the sidebar\'s project view did nothing on iPhone. `TaskPresenter.shared.showTask` only sets `isShowingTask`; a push happens only in a NavigationStack that applies `.withTaskPresentation()`, and `ProjectTasksView` owned its own stack without it. A view that owns a NavigationStack and opens tasks through the presenter applies the modifier in the same file.',
    dirs: ['Astrid App/Views'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        const lines = ctx.lines(file)
        const preview = lines.findIndex((l) => /^\s*#Preview\b/.test(l))
        const code = (preview < 0 ? lines : lines.slice(0, preview)).filter((l) => !isComment(l)).map((l) => l.replace(/\/\/.*$/, ''))
        if (!code.some((l) => /\bNavigationStack\s*[({]/.test(l))) continue
        if (code.some((l) => l.includes('.withTaskPresentation()'))) continue
        const index = lines.findIndex((l) => !isComment(l) && l.includes('TaskPresenter.shared.showTask('))
        if (index < 0 || (preview >= 0 && index > preview)) continue
        violations.push({ file, line: index + 1,
          message: 'opens a task through TaskPresenter inside its own NavigationStack, which never applies .withTaskPresentation() — nothing will push; apply it to the stack\'s content' })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'shell-gestures-are-shared',
    why: 'ADEV-872: on iPad a project\'s hamburger was hard to hit and a left-to-right swipe on its board did not open the sidebar, though a list did both. The project view drew its own hamburger button (the 24pt glyph only) and its own paged board (no swipe at the first column). A header that opens the sidebar from a HamburgerMenuIcon applies `.hamburgerTapTarget(`, and a paged board (BoardScrollSnapModifier) applies `.boardSidebarSwipe(`, so the two can never drift apart again.',
    dirs: ['Astrid App/Views'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        const lines = ctx.lines(file)
        const code = lines.map((l) => (isComment(l) ? '' : l.replace(/\/\/.*$/, '')))
        const at = (re) => code.findIndex((l) => re.test(l))
        const has = (needle) => code.some((l) => l.includes(needle))
        const icon = at(/\bHamburgerMenuIcon\(\)/)
        if (icon >= 0 && has('onMenuTap') && !has('.hamburgerTapTarget(')) {
          violations.push({ file, line: icon + 1,
            message: 'draws the hamburger for onMenuTap without .hamburgerTapTarget( — use the shared tap area, as a list\'s header does' })
        }
        const board = at(/\bBoardScrollSnapModifier\(/)
        if (board >= 0 && !has('.boardSidebarSwipe(')) {
          violations.push({ file, line: board + 1,
            message: 'pages a board without .boardSidebarSwipe( — a swipe right at the first column must open the sidebar, as on a list\'s board' })
        }
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'one-paged-board',
    why: 'ADEV-874: the project view paged its board with its own copy of the list board\'s scroller, and the copy had lost the haptic on each column snap, the opening on Inbox, the scroll to the open task\'s column, the room beside the iPad panel and the edge auto-advance while dragging. Only PagedBoard (Views/Board/PagedBoard.swift) applies BoardScrollSnapModifier, so every board scrolls by the same code.',
    dirs: ['Astrid App/Views'],
    run(ctx) {
      const home = 'Astrid App/Views/Board/PagedBoard.swift'
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file === home) continue
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          if (/\bBoardScrollSnapModifier\(/.test(l.replace(/\/\/.*$/, ''))) {
            violations.push({ file, line: i + 1,
              message: 'pages a board itself — draw it with PagedBoard, which the list and project boards share' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'my-tasks-count-stands-alone',
    why: 'ADEV-878: the sidebar\'s My Tasks row carried a filter glyph left of its count, which no list row has. The row\'s count stands alone, as every list\'s does.',
    file: 'Astrid App/Views/Lists/ListSidebarView.swift',
    run(ctx) {
      const text = ctx.read(this.file)
      const start = text.indexOf('private var myTasksRow: some View')
      if (start < 0) return [{ file: this.file, line: 0, message: 'has no myTasksRow — point this rule at the My Tasks row\'s new name' }]
      const end = text.indexOf('.accessibilityIdentifier("sidebar.myTasks")', start)
      const body = text.slice(start, end < 0 ? undefined : end)
      const at = body.search(/Image\(systemName:/)
      return at < 0 ? [] : [{ file: this.file, line: lineOf(text, start + at),
        message: 'draws an icon in the My Tasks row beside its count — the count stands alone, as on a list row' }]
    },
  },
  {
    id: 'task-rows-share-list-chrome',
    why: 'ADEV-900: a project\'s list view drew its task rows with List\'s default insets and its own background, so it looked unlike a list\'s list view. A view that lists TaskRowViews in a List applies `.taskListRowChrome(`, the one place a list row\'s insets, background and separator are decided.',
    dirs: ['Astrid App/Views'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file.endsWith('/TaskRowView.swift')) continue
        const lines = ctx.lines(file)
        const preview = lines.findIndex((l) => /^\s*#Preview\b/.test(l))
        const code = (preview < 0 ? lines : lines.slice(0, preview)).map((l) => (isComment(l) ? '' : l.replace(/\/\/.*$/, '')))
        const row = code.findIndex((l) => /\bTaskRowView\(/.test(l))
        if (row < 0 || !code.some((l) => /\bList\s*\{/.test(l))) continue
        if (code.some((l) => l.includes('.taskListRowChrome('))) continue
        violations.push({ file, line: row + 1,
          message: 'lists TaskRowViews without .taskListRowChrome( — use the list view\'s row insets, background and separator' })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'no-swipe-on-task-rows',
    why: 'ADEV-1262 (core D80): swipe to delete on a task row was confused with the swipe that opens the sidebar, and tasks were deleted by accident. No swipe acts on a task row, on any platform: a view that lists TaskRowViews has no `.onDelete` and no `.swipeActions`. Delete from the task\'s details or a selection.',
    dirs: ['Astrid App/Views', 'Astrid Mac/App', 'Astrid Mac/Views'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        const code = ctx.lines(file).map((l) => (isComment(l) ? '' : l.replace(/\/\/.*$/, '')))
        if (!code.some((l) => /\b(Mac)?TaskRow(View)?\(/.test(l))) continue
        code.forEach((l, i) => {
          if (/\.(onDelete|swipeActions)\b/.test(l)) {
            violations.push({ file, line: i + 1, message: 'gives a task row a swipe — no swipe may act on a task row' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'one-surface-header',
    why: 'ADEV-955: iOS drew three floating headers — a list\'s, search\'s (its own shadow, background and a literal 22 pt inset) and a project\'s ("the same bar", copied) — and each fix to one had to be repeated on the others. A header over a list, search or project is a SurfaceHeader; only it applies the floating chrome and the hamburger\'s tap area.',
    dirs: ['Astrid App/Views'],
    home: 'Astrid App/Views/Components/FloatingHeaderChrome.swift',
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file === this.home || file.endsWith('/HamburgerMenuIcon.swift')) continue
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          if (/\.(floatingHeaderChrome|hamburgerTapTarget)\(/.test(l.replace(/\/\/.*$/, ''))) {
            violations.push({ file, line: i + 1,
              message: 'builds a header from the floating chrome by hand — use SurfaceHeader' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'board-card-meta-shared',
    why: 'ADEV-955: BoardCardMeta says what a board card\'s meta row shows and in what order, but only the Mac card called it; iOS rebuilt the same items inline from the id, completed, question, working and escalation helpers, so the two cards could drift. A card or row asks BoardCardMeta.items; only the item views themselves (BoardAttentionLine, AstridPill) read the helpers behind it. And each card draws the items through BoardCardMetaItemView: the Mac card\'s own switch over them had drifted (a working pill that stopped ageing, an escalation note without its icon).',
    dirs: ['Astrid App/Views', 'Astrid Mac'],
    itemViews: ['/BoardAttentionLine.swift', '/AstridPill.swift', '/BoardCardMetaItemView.swift'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (this.itemViews.some((name) => file.endsWith(name))) continue
        const lines = ctx.lines(file)
        const drawsMeta = lines.some((l) => !isComment(l) && /\bBoardCardMeta\.items\(/.test(l))
        lines.forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\b(TaskIdentifiers\.boardCardLabel|CompletedOnLabel\.text|TaskAttention\.(badge|line)|TaskWorkingLine\.line)\(/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'builds a board card\'s meta row by hand — draw BoardCardMeta.items' })
          } else if (drawsMeta && /\bcase \.(identifier|completedOn|question|working|attention)\b/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'switches over a card\'s meta items by hand — draw each through BoardCardMetaItemView' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'title-chips-shared',
    why: 'ADEV-955: TaskRowView and MacTaskRow each wrote the outlined chips beside a task\'s title (won\'t-do, sync state, the GitHub issue), the same code and the same three conditions twice. A row draws TaskTitleChips; only that view reads the chip labels.',
    dirs: ['Astrid App/Views', 'Astrid Mac'],
    owner: '/TaskTitleChips.swift',
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file.endsWith(this.owner)) continue
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\b(ClosedReason\.chipLabelKey|TaskSyncState\.chipLabelKey|remote\?\.chipLabel)\b/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'draws a title chip by hand — use TaskTitleChips' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'list-chips-shared',
    why: 'ADEV-955: TaskRowView, CompactTaskRow and MacTaskRow each capped a row\'s list chips at two and wrote the "+N" for the rest on their own. A row draws TaskListChips; only that view folds lists into "+N".',
    dirs: ['Astrid App/Views', 'Astrid Mac'],
    owner: '/TaskListChips.swift',
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file.endsWith(this.owner)) continue
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\b(chips|chipLists|lists)\.(prefix\(2\)|count\s*-\s*2\b)/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'caps list chips by hand — use TaskListChips' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'one-mac-board-column',
    why: 'ADEV-955: iOS has one BoardColumnView for lists and projects, but the Mac drew a board column twice: the list board\'s, and a project\'s flat board, which rewrote its header, scrolling, empty state, add field and drop target. A Mac board draws MacBoardColumn; only it builds a column\'s header and empty message.',
    dirs: ['Astrid Mac'],
    owner: '/MacBoardColumn.swift',
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        if (file.endsWith(this.owner)) continue
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\b(BoardColumnHeaderLeading|DoneSinceMenu)\(|\bBoardColumnEmptyMessage\.decide\(/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'builds a board column by hand — use MacBoardColumn' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'board-status-asks-core',
    why: 'ADEV-955: the card\'s attention ("asks in lane") and the row\'s board status pill were Swift copies of core answers in TaskAttention and TaskBoardStatus. Core answers both now (rule kinds taskAttention and boardStatus); the Swift types ask it and keep only the words and the colour.',
    files: ['Astrid App/Core/Board/TaskAttention.swift', 'Astrid App/Core/Board/TaskBoardStatus.swift'],
    run(ctx) {
      const violations = []
      for (const file of this.files) {
        if (!ctx.exists(file)) {
          violations.push({ file, line: 0, message: 'is gone — point board-status-asks-core at its new name' })
          continue
        }
        const lines = ctx.lines(file)
        if (!lines.some((l) => !isComment(l) && /\bCoreRules\.ask\(/.test(l))) {
          violations.push({ file, line: 1, message: 'does not ask core — use CoreRules.ask' })
        }
        lines.forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\bstatusRole\s*==|\bKind\(rawValue:\s*role|customStates\?\.first|\bisTaskInProject\(|\bfunc asksInLane\b/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'decides a board answer in Swift — ask core (taskAttention / boardStatus)' })
          }
        })
      }
      return violations
    },
  },
  {
    id: 'row-due-label-shared',
    why: 'ADEV-955: the iOS task row printed a timed due date with a fixed US "MMM d" pattern ("Dec 19 6:26 PM") while the Mac row said "Today 6:26 PM", as core\'s row rule does. A view takes its due text from DueDateLabel; a literal date pattern there prints one country\'s field order in every language.',
    dirs: ['Astrid App/Views', 'Astrid Mac'],
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        ctx.lines(file).forEach((l, i) => {
          if (isComment(l)) return
          const code = l.replace(/\/\/.*$/, '')
          if (/\.pattern\(\s*"[^"]*\b(MMM|MM|dd?)\b/.test(code)) {
            violations.push({ file, line: i + 1,
              message: 'formats a date with a literal pattern — use DueDateLabel (or a .template)' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'public-section-headers-match-projects',
    why: 'ADEV-940: the iOS sidebar drew the Public Shared Lists and Public Lists headings as a row in a small uppercase caption, with the chevron before the name, while Favorites and each project are the Section\'s own header with the chevron after the name. A public heading is the Section\'s header (SidebarSectionHeaderToggle in a `header:` slot, no font of its own), and its chevron follows the title as a project\'s does. Reopened: the heading was a borderless button on iOS, so it took the accent tint and an underline; it is `.plain`, like a project\'s name. Favorites and Lists hide and show the same way, so their heading is SidebarSectionHeaderToggle too.',
    dirs: ['Astrid App/Views', 'Astrid Mac'],
    toggle: 'Astrid App/Views/Components/SidebarProjectSections.swift',
    run(ctx) {
      const violations = []
      for (const file of ctx.files(this.dirs)) {
        const lines = ctx.lines(file)
        lines.forEach((l, i) => {
          if (isComment(l)) return
          // Favorites and Lists hide and show like a project (ADEV-940, reopened): their heading is
          // SidebarSectionHeaderToggle too, never a plain title.
          if (/\bSection\(NSLocalizedString\("navigation\.(favorites|lists)"/.test(l)
            || (/^\s*Text\(NSLocalizedString\("navigation\.(favorites|lists)"/.test(l) && i > 0 && /header:\s*\{\s*$/.test(lines[i - 1]))) {
            violations.push({ file, line: i + 1,
              message: 'heads Favorites or Lists with a plain title — use SidebarSectionHeaderToggle so it hides and shows like a project' })
            return
          }
          if (!/\bSidebarSectionHeaderToggle\(/.test(l)) return
          let j = i - 1
          while (j >= 0 && (lines[j].trim() === '' || isComment(lines[j]))) j--
          if (j < 0 || !/header:\s*\{\s*$/.test(lines[j])) {
            violations.push({ file, line: i + 1,
              message: 'draws a public section heading as a row — put it in the Section\'s `header:` slot, as Favorites and projects are' })
          }
        })
      }
      if (ctx.exists(this.toggle)) {
        const lines = ctx.lines(this.toggle)
        const start = lines.findIndex((l) => /struct SidebarSectionHeaderToggle\b/.test(l))
        const end = start < 0 ? -1 : lines.findIndex((l, k) => k > start && /^}/.test(l))
        const body = start < 0 ? [] : lines.slice(start, end < 0 ? undefined : end)
        const chevron = body.findIndex((l) => !isComment(l) && /"chevron\.right"/.test(l))
        const title = body.findIndex((l) => !isComment(l) && /\bsection\.title\b/.test(l))
        if (start < 0 || chevron < 0 || title < 0) {
          violations.push({ file: this.toggle, line: 0,
            message: 'no longer has SidebarSectionHeaderToggle with a chevron and section.title — point public-section-headers-match-projects at its new shape' })
        } else if (chevron < title) {
          violations.push({ file: this.toggle, line: start + chevron + 1,
            message: 'puts the public heading\'s chevron before its title — a project\'s chevron follows its name' })
        }
        // A non-plain button tints the heading the accent colour and, with Button Shapes on,
        // underlines it (ADEV-940, reopened); a project's name is a `.plain` button.
        body.forEach((l, k) => {
          if (!isComment(l) && /\.buttonStyle\(\s*\.(?!plain\b)\w+/.test(l)) {
            violations.push({ file: this.toggle, line: start + k + 1,
              message: 'styles the section heading as a tinted button — use .buttonStyle(.plain), as a project\'s name does' })
          }
        })
      }
      return [...missingDirs(ctx, this.dirs), ...violations]
    },
  },
  {
    id: 'quick-add-asks-core',
    why: 'ADEV-953: iOS quick add worked a new task\'s defaults out in Swift (applyListDefaults, calculateDateTime, the My Tasks filter fallback) and built its Who options with its own sort and agent fetch, after the Mac had moved onto the core. Defaults come from ListQuickAddDefaults (core quickAddDefaults) and Who from AssigneePicks (core assigneeOptions); a quick-add view reads no list default or filter itself.',
    files: ['Astrid App/Views/Tasks/QuickAddTaskView.swift', 'Astrid App/Views/Tasks/QuickAddPickerSheet.swift',
      'Astrid Mac/Views/MacQuickAddBar.swift'],
    run(ctx) {
      const violations = []
      for (const file of this.files) {
        if (!ctx.exists(file)) {
          violations.push({ file, line: 0, message: 'is gone — point quick-add-asks-core at the quick-add view\'s new name' })
          continue
        }
        ctx.lines(file).forEach((raw, i) => {
          if (isComment(raw)) return
          const l = raw.replace(/"(?:[^"\\]|\\.)*"/g, '""').replace(/\/\/.*$/, '')
          const readsDefault = /\.default(DueDate|DueTime|IsPrivate|Repeating|Priority)\b/.test(l) && !l.includes('.onChange(of:')
          if (readsDefault || /\bfilter(Priority|DueDate)\b/.test(l)
            || /\b(calculateDateTime|applyListDefaults|searchUsersWithAIAgents)\b/.test(l) || /\.sorted\s*\{/.test(l)) {
            violations.push({ file, line: i + 1,
              message: 'decides a new task\'s defaults or Who options in Swift — ask ListQuickAddDefaults / AssigneePicks (the core)' })
          }
        })
      }
      return violations
    },
  },
  {
    id: 'share-extension-strings',
    why: 'ADEV-956: the share extension is its own bundle and cannot read the app\'s Localizable.strings, so its quick-create screen was English in every language. Its keys (`share.*`) live in `Astrid/<lang>.lproj/Localizable.strings`, and every one it uses is there in all twelve languages.',
    dir: 'Astrid',
    run(ctx) {
      const v = []
      const catalogue = (lang) => `${this.dir}/${lang}.lproj/Localizable.strings`
      const tables = Object.fromEntries(LANGUAGES.map((lang) => [lang, parseStrings(ctx.tryRead(catalogue(lang)) ?? '')]))
      for (const lang of LANGUAGES) {
        if (tables[lang].size === 0) v.push({ file: catalogue(lang), line: 0, message: 'is missing or empty' })
      }
      for (const file of ctx.files([this.dir])) {
        ctx.lines(file).forEach((line, index) => {
          if (isComment(line)) return
          for (const match of line.replace(/\/\/.*$/, '').matchAll(/"(share\.[a-z0-9_.]+)"/g)) {
            const absent = LANGUAGES.filter((lang) => !tables[lang].has(match[1]))
            if (absent.length) v.push({ file, line: index + 1, message: `"${match[1]}" is missing in ${absent.length === LANGUAGES.length ? 'every language' : absent.join(', ')}` })
          }
        })
      }
      return [...missingDirs(ctx, [this.dir]), ...v]
    },
  },
  {
    id: 'agents-page-words-are-core',
    why: 'ADEV-1222: the Agents & Connections page is the same on web, iPhone, iPad and Mac, and its words live in astrid-core\'s shared catalog (`strings/shared`, keys under `settings.agents`). Every one of them must say in `Localizable.strings` what the pinned core says, in all twelve languages. To change a word, change it in core (its `scripts/hoist-shared-strings.mjs --only settings.agents`) and bump the pin.',
    prefix: 'settings.agents',
    run(ctx) {
      const rev = /astrid-core = \{[^}]*rev = "([0-9a-f]+)"/.exec(ctx.tryRead('core/Cargo.toml') ?? '')?.[1]
      if (!rev) return [{ file: 'core/Cargo.toml', line: 0, message: 'names no astrid-core rev — cannot tell which words the app pins' }]
      const show = (file) => execFileSync('git', ['-C', path.resolve(ctx.root, '..', 'astrid-core'), 'show', `${rev}:strings/${file}`],
        { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 64 << 20 })
      let sources, core
      try {
        sources = JSON.parse(show('shared/sources.json')).keys
        core = Object.fromEntries(LANGUAGES.map((lang) =>
          [lang, parseStrings(show(`generated/apple/${lang === 'pt' ? 'pt-PT' : lang}.lproj/Localizable.strings`))]))
      } catch {
        return { violations: [], notes: [`astrid-core at ${rev.slice(0, 7)} is not checked out next to this repo — shared words not compared`] }
      }
      return coreWordViolations({ sources, core, app: Object.fromEntries(LANGUAGES.map((lang) => [lang, ctx.strings(lang)])), prefix: this.prefix })
    },
  },
  {
    id: 'twins-change-together',
    why: 'ADEV-956: every parity rule above was written after its drift had shipped, because nothing compared iOS with the Mac. `scripts/twin-views.json` registers the views that draw the same thing on both. A change to one side of a twin changes the other too, or adds a line to that twin\'s `platform` list saying why the difference is the platform\'s. The number of twins only goes down: merge a twin into one shared view and lower the budget (ASTRID.md §1, "Fix the pattern, not the place").',
    register: TWIN_REGISTER,
    run(ctx, options = {}) {
      const text = ctx.tryRead(this.register)
      if (text === null) return missingFile(ctx, this.register)
      let register
      try { register = JSON.parse(text) } catch (error) {
        return [{ file: this.register, line: 0, message: `is not JSON: ${error.message}` }]
      }
      const diff = twinDiff(ctx.root, this.register, options.twinBase ?? process.env.ASTRID_TWIN_BASE)
      const violations = twinViolations(register, { ...diff, exists: ctx.exists })
      return { violations, notes: diff.note ? [diff.note] : [] }
    },
  },
  {
    id: 'settings-views-say-whom-they-serve',
    why: 'ADEV-1685: a list and a project are two sources for one settings pattern, but each section was written for a list and Project settings had none of them. Every view that List Settings or Project settings draws is in `settingsViews` in `scripts/twin-views.json` with whom it serves: "both", or "list" or "project" with a reason. A new one that is not there fails, so does one-sided with no reason.',
    register: TWIN_REGISTER,
    run(ctx) {
      const text = ctx.tryRead(this.register)
      if (text === null) return missingFile(ctx, this.register)
      const sources = {}
      for (const file of ctx.files(['Astrid App/Views', 'Astrid App/Core/Platform', 'Astrid Mac/Views'], ['.swift'])) sources[file] = ctx.read(file)
      return settingsViewViolations(JSON.parse(text).settingsViews ?? [], sources)
    },
  },
  {
    id: 'no-palette-pngs',
    why: 'UIKit cannot decompress an 8-bit colormap PNG for display: it logs "Error -17102 decompressing image -- possibly corrupt" for every row that draws one, on as many threads (AITD-551). Re-encode as RGBA.',
    run(ctx) {
      // PNG colour type is byte 25 — the IHDR chunk's — and 3 is indexed colour.
      const isPalette = (b) => b.length > 25 && b.toString('latin1', 12, 16) === 'IHDR' && b[25] === 3
      return ctx.files(['Astrid App', 'Astrid Mac', 'Shared', 'Brands'], ['.png'])
        .filter((file) => isPalette(fs.readFileSync(ctx.abs(file))))
        .map((file) => ({ file, line: 0, message: 'is a palette (colormap) PNG — re-encode it as RGBA' }))
    },
  },
]

// ─── The Mac string tokenizer (moved from MacHardcodedStringGuardTests) ─────────────────────────

const USER_FACING = ['Text', 'Button', 'Label', 'Toggle', 'Picker', 'Menu', 'Section', 'Link', 'Stepper', 'TextField',
  'LabeledContent', 'confirmationDialog', 'alert', 'navigationTitle', 'help', 'accessibilityLabel']
const ALLOWED = new Set(['Astrid', 'astrid', 'Astrid Mac'])
// `String(…)` is the one call whose argument IS the shown text; everything else (NSLocalizedString,
// Brand.localized, MacMemberRoleLabel.title) takes a key or a value, not prose.
const TRANSPARENT = new Set(['String'])
const isIdent = (c) => c !== undefined && /[A-Za-z0-9_]/.test(c)
const identTail = (text) => { let n = 0; while (n < text.length && isIdent(text[text.length - 1 - n])) n += 1; return n }

function openingParens(code) {
  const opens = []
  for (const api of USER_FACING) {
    let from = 0
    for (;;) {
      const at = code.indexOf(`${api}(`, from)
      if (at < 0) break
      from = at + api.length + 1
      if (at > 0 && isIdent(code[at - 1])) continue
      opens.push(at + api.length + 1)
    }
  }
  return opens
}

function scanArgument(text) {
  let depth = 0, inString = false, escaped = false, argument = ''
  for (const c of text) {
    if (escaped) { escaped = false; argument += c; continue }
    if (inString) { if (c === '\\') escaped = true; if (c === '"') inString = false; argument += c; continue }
    if (c === '"') inString = true
    else if ('([{'.includes(c)) depth += 1
    else if (')]}'.includes(c)) { if (depth === 0) return argument; depth -= 1 }
    else if (c === ',' && depth === 0) return argument
    argument += c
  }
  return null
}

function firstArgument(code, open, lines, index) {
  let text = code.slice(open)
  let ahead = index
  while (scanArgument(text) === null && ahead + 1 < lines.length && ahead - index < 4) {
    ahead += 1
    text += ` ${lines[ahead].trim()}`
  }
  return scanArgument(text) ?? text
}

function skipBalanced(text, start) {
  let depth = 0, inString = false, escaped = false, i = start
  while (i < text.length) {
    const c = text[i]; i += 1
    if (escaped) { escaped = false; continue }
    if (inString) { if (c === '\\') escaped = true; if (c === '"') inString = false; continue }
    if (c === '"') inString = true
    else if (c === '(') depth += 1
    else if (c === ')') { depth -= 1; if (depth === 0) return i }
  }
  return i
}

function stripNestedCalls(argument) {
  let result = '', pending = '', i = 0, inString = false, escaped = false
  while (i < argument.length) {
    const c = argument[i]
    if (escaped) { escaped = false; pending += c; i += 1; continue }
    if (inString) { if (c === '\\') escaped = true; if (c === '"') inString = false; pending += c; i += 1; continue }
    if (c === '"') { inString = true; pending += c; i += 1; continue }
    if (c === '(' && identTail(pending) > 0) {
      const n = identTail(pending)
      const name = pending.slice(pending.length - n)
      result += pending.slice(0, pending.length - n)
      pending = ''
      i = TRANSPARENT.has(name) ? i + 1 : skipBalanced(argument, i)
      continue
    }
    pending += c
    i += 1
  }
  return result + pending
}

const stripComparisons = (text) => text.replace(/[=!]=\s*"(\\.|[^"\\])*"/g, ' ')

function literals(text) {
  const found = []
  let current = null, escaped = false
  for (const c of text) {
    if (current !== null) {
      if (escaped) { escaped = false; current += c; continue }
      if (c === '\\') { escaped = true; current += c; continue }
      if (c === '"') { found.push(current); current = null; continue }
      current += c
    } else if (c === '"') current = ''
  }
  return found
}

function isProse(literal) {
  let stripped = literal
  for (;;) {
    const open = stripped.indexOf('\\(')
    const close = open >= 0 ? stripped.indexOf(')', open + 2) : -1
    if (open < 0 || close < 0) break
    stripped = stripped.slice(0, open) + stripped.slice(close + 1)
  }
  return /[A-Za-z]{2,}/.test(stripped)
}

const proseIn = (expression) => literals(stripComparisons(stripNestedCalls(expression)))
  .filter((l) => !ALLOWED.has(l) && isProse(l))

export function macLiteralViolations(sources) {
  const violations = []
  for (const [file, source] of Object.entries(sources)) {
    const lines = source.split('\n')
    lines.forEach((line, index) => {
      const code = line.trim()
      if (code.startsWith('//')) return
      for (const open of openingParens(code)) {
        const argument = firstArgument(code, open, lines, index)
        if (argument.trim().startsWith('verbatim:')) continue
        for (const literal of proseIn(argument)) violations.push({ file, line: index + 1, message: `shows "${literal}" — use a Localizable.strings key, or Text(verbatim:) for non-prose` })
      }
    })
  }
  return violations
}

function outermostCallees(argument) {
  const names = [], opens = []
  let preceding = '', inString = false, escaped = false
  for (const c of argument) {
    if (escaped) { escaped = false; continue }
    if (inString) { if (c === '\\') escaped = true; if (c === '"') inString = false; continue }
    if (c === '"') inString = true
    else if (c === '(') {
      const name = preceding.slice(preceding.length - identTail(preceding))
      const transparent = TRANSPARENT.has(name)
      if (!transparent && !opens.includes(true) && name) names.push(name)
      opens.push(!transparent)
    } else if (c === ')') opens.pop()
    preceding += c
  }
  return names
}

function returnedExpressions(body) {
  const expressions = []
  for (const raw of body.split('\n')) {
    const line = raw.trim()
    if (line.startsWith('//')) continue
    const ret = /\breturn\s+/.exec(line)
    if (ret) expressions.push(line.slice(ret.index + ret[0].length))
    for (const m of line.matchAll(/\?\?\s*"(\\.|[^"\\])*"/g)) expressions.push(m[0].slice(2))
  }
  const trimmed = body.trim()
  if (!trimmed.includes('\n') && !trimmed.includes('return')) expressions.push(trimmed)
  return expressions
}

function skipBalancedBraces(text, start) {
  let depth = 0, inString = false, escaped = false, i = start
  while (i < text.length) {
    const c = text[i]; i += 1
    if (escaped) { escaped = false; continue }
    if (inString) { if (c === '\\') escaped = true; if (c === '"') inString = false; continue }
    if (c === '"') inString = true
    else if (c === '{') depth += 1
    else if (c === '}') { depth -= 1; if (depth === 0) return i }
  }
  return i
}

export function macHelperLiteralViolations(sources) {
  const shown = new Set()
  for (const source of Object.values(sources)) {
    const lines = source.split('\n')
    lines.forEach((line, index) => {
      const code = line.trim()
      if (code.startsWith('//')) return
      for (const open of openingParens(code)) {
        for (const name of outermostCallees(firstArgument(code, open, lines, index))) shown.add(name)
      }
    })
  }
  const violations = []
  const declaration = /\bfunc\s+(\w+)\s*\([^)]*\)\s*(?:throws\s*)?->\s*String\??\s*\{/g
  for (const [file, source] of Object.entries(sources).sort()) {
    for (const match of source.matchAll(declaration)) {
      if (!shown.has(match[1])) continue
      const brace = match.index + match[0].length - 1
      const body = source.slice(brace + 1, skipBalancedBraces(source, brace) - 1)
      for (const expression of returnedExpressions(body)) {
        for (const literal of proseIn(expression)) violations.push({ file, line: lineOf(source, match.index), message: `${match[1]} returns "${literal}" and is shown — return NSLocalizedString(…)` })
      }
    }
  }
  return violations
}

// ─── Running ────────────────────────────────────────────────────────────────────────────────────

export function runRules(root, only = [], options = {}) {
  const ctx = makeContext(root, options)
  return rules.filter((r) => only.length === 0 || only.includes(r.id)).map((rule) => {
    let result
    try { result = rule.run(ctx, options) } catch (error) { result = [{ file: rule.id, line: 0, message: `crashed: ${error.message}` }] }
    const { violations, notes } = Array.isArray(result) ? { violations: result, notes: [] } : result
    return { id: rule.id, why: rule.why, violations, notes }
  })
}

function main() {
  const args = process.argv.slice(2)
  const scriptDir = path.dirname(fileURLToPath(import.meta.url))
  let root = path.resolve(scriptDir, '..')
  const only = []
  for (let i = 0; i < args.length; i += 1) {
    if (args[i] === '--root') root = path.resolve(args[++i])
    else if (args[i] === '--only') only.push(args[++i])
    else if (args[i] === '--list') { for (const r of rules) console.log(`${r.id}\n    ${r.why}`); return 0 }
  }
  const results = runRules(root, only, { webDir: process.env.ASTRID_WEB_DIR })
  let failed = 0
  for (const { id, why, violations, notes } of results) {
    if (violations.length === 0) {
      console.log(`\x1b[0;32m  ✓ ${id}\x1b[0m`)
    } else {
      failed += 1
      console.log(`\x1b[0;31m  ✗ ${id}\x1b[0m — ${why}`)
      for (const v of violations) console.log(`      ${v.file}${v.line ? `:${v.line}` : ''}: ${v.message}`)
    }
    for (const note of notes) console.log(`\x1b[1;33m    ⚠ ${note}\x1b[0m`)
  }
  if (failed) console.log(`\x1b[0;31m✗ ${failed} source contract(s) broken\x1b[0m`)
  else console.log(`\x1b[0;32m✓ All ${results.length} source contracts hold\x1b[0m`)
  return failed ? 1 : 0
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  process.exit(main())
}

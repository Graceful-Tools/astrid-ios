// appstore-submit.mjs — submit a build that App Store Connect already holds for App Review
// (ADEV-921). Until this existed every submission was a throwaway script.
//
//   node scripts/appstore-submit.mjs show    <ios|mac>              → versions, their build and notes, open review submissions
//   node scripts/appstore-submit.mjs prepare <ios|mac> <x.y.z> <build> [--notes-file F]
//   node scripts/appstore-submit.mjs submit  <ios|mac> <x.y.z> <build>
//
// `prepare` makes the version editable at x.y.z with that build attached; nobody outside sees it.
// Apple allows one version in the works per platform, so a rejected one is renamed, keeping its
// screenshots, review details and What's New. `submit` sends it to App Review. A PERSON DECIDES
// THAT, EVERY TIME (CLAUDE.md §Approvals): run it only on their go-ahead for this version.
//
// Credentials: lib/asc-jwt.mjs (ASC_ENV_FILE or .env.local). One RESULT: line at the end.
import fs from 'node:fs';
import { pathToFileURL } from 'node:url';

export const PLATFORM = { ios: 'IOS', mac: 'MAC_OS' };

/** States in which a version's number, build and notes can still be changed. */
export const EDITABLE = new Set(['PREPARE_FOR_SUBMISSION', 'REJECTED', 'METADATA_REJECTED', 'DEVELOPER_REJECTED', 'INVALID_BINARY']);
/** States in which Apple already has the version, so a second one cannot be started. */
export const WITH_APPLE = new Set(['WAITING_FOR_REVIEW', 'IN_REVIEW', 'PENDING_DEVELOPER_RELEASE', 'PENDING_APPLE_RELEASE', 'PROCESSING_FOR_APP_STORE', 'READY_FOR_REVIEW']);

/** What `prepare` does with the versions there are: reuse, rename or create; or why it cannot. */
export function planVersion(versions, want) {
  const same = versions.find(v => v.version === want);
  if (same) {
    return EDITABLE.has(same.state) ? { action: 'reuse', id: same.id }
      : { action: 'refuse', why: `${want} is ${same.state}` };
  }
  const busy = versions.find(v => WITH_APPLE.has(v.state));
  if (busy) return { action: 'refuse', why: `${busy.version} is ${busy.state}; Apple takes one version at a time` };
  const open = versions.find(v => EDITABLE.has(v.state));
  return open ? { action: 'rename', id: open.id, from: open.version } : { action: 'create' };
}

/** Why this version cannot be submitted, or null when it can. */
export function submitProblem(version, wantVersion, wantBuild) {
  if (!version) return `no ${wantVersion} version; run prepare first`;
  if (!EDITABLE.has(version.state)) return `${wantVersion} is ${version.state}`;
  if (!version.build) return `${wantVersion} has no build attached; run prepare first`;
  if (version.build.number !== String(wantBuild)) return `${wantVersion} has build ${version.build.number} attached, not ${wantBuild}`;
  if (version.build.state !== 'VALID') return `build ${version.build.number} is ${version.build.state}, not VALID`;
  if (version.build.expired) return `build ${version.build.number} has expired`;
  if (!version.notes?.length || version.notes.some(n => !n.whatsNew?.trim())) return `${wantVersion} has no What's New text`;
  return null;
}

async function main() {
  const { pick, ascRequest } = await import('./lib/asc-jwt.mjs');
  const fail = why => { console.log(`RESULT: FAILED — ${why}`); process.exit(1); };
  const call = async (method, path, body) => {
    const { status, body: out } = await ascRequest(path, { method, ...(body ? { body: JSON.stringify(body) } : {}) })
      .catch(e => fail(e.message));
    if (status >= 300) {
      const errors = (out?.errors ?? []).map(e => `${e.code}: ${e.detail ?? e.title}`
        + Object.entries(e.meta?.associatedErrors ?? {}).map(([p, list]) => `\n    ${p}: ${list.map(x => x.detail ?? x.code).join('; ')}`).join(''));
      fail(`ASC ${status} on ${method} ${path.split('?')[0]}\n  ${errors.join('\n  ')}`);
    }
    return out;
  };

  const [cmd, target, wantVersion, wantBuild] = process.argv.slice(2);
  const platform = PLATFORM[target];
  if (!platform || !['show', 'prepare', 'submit'].includes(cmd) || (cmd !== 'show' && !(wantVersion && wantBuild))) {
    fail('usage: appstore-submit.mjs show <ios|mac> | prepare|submit <ios|mac> <x.y.z> <build>');
  }
  const app = pick('APPLE_APP_STORE_APP_ID') || fail('APPLE_APP_STORE_APP_ID missing from the credentials file');

  const readVersions = async () => {
    const res = await call('GET', `/v1/apps/${app}/appStoreVersions?filter[platform]=${platform}&limit=5&include=build`);
    const builds = Object.fromEntries((res.included ?? []).map(b => [b.id, b.attributes]));
    return res.data.map(v => {
      const b = builds[v.relationships?.build?.data?.id];
      return { id: v.id, version: v.attributes.versionString, state: v.attributes.appStoreState,
        releaseType: v.attributes.releaseType, build: b && { number: b.version, state: b.processingState, expired: b.expired } };
    });
  };
  const readNotes = async id => (await call('GET', `/v1/appStoreVersions/${id}/appStoreVersionLocalizations`))
    .data.map(l => ({ id: l.id, locale: l.attributes.locale, whatsNew: l.attributes.whatsNew }));
  const openSubmissions = async () => (await call('GET',
    `/v1/reviewSubmissions?filter[app]=${app}&filter[platform]=${platform}&filter[state]=READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES`)).data;
  const readItems = async id => (await call('GET', `/v1/reviewSubmissions/${id}/items?include=appStoreVersion`)).data;

  if (cmd === 'show') {
    for (const v of (await readVersions()).slice(0, 3)) {
      console.log(`${v.version}\t${v.state}\t${v.releaseType}\tbuild ${v.build?.number ?? '-'} ${v.build?.state ?? ''}`);
      for (const n of await readNotes(v.id)) console.log(`  ${n.locale}: ${JSON.stringify(n.whatsNew)}`);
    }
    for (const s of await openSubmissions()) {
      console.log(`submission ${s.id}\t${s.attributes.state}\t${s.attributes.submittedDate}`);
      for (const i of await readItems(s.id)) {
        console.log(`  item ${i.id}\t${i.attributes.state}\tversion ${i.relationships?.appStoreVersion?.data?.id ?? '-'}`);
      }
    }
    console.log('RESULT: OK — read only, nothing changed');
    return;
  }

  if (cmd === 'prepare') {
    const found = await call('GET', `/v1/builds?filter[app]=${app}&filter[version]=${encodeURIComponent(wantBuild)}&include=preReleaseVersion`);
    const trains = Object.fromEntries((found.included ?? []).map(p => [p.id, p.attributes]));
    const build = found.data.find(b => {
      const train = trains[b.relationships?.preReleaseVersion?.data?.id];
      return train?.platform === platform && train?.version === wantVersion;
    });
    if (!build) fail(`no ${target} build ${wantBuild} at ${wantVersion}`);
    if (build.attributes.processingState !== 'VALID' || build.attributes.expired) fail(`build ${wantBuild} is ${build.attributes.expired ? 'expired' : build.attributes.processingState}`);

    const plan = planVersion(await readVersions(), wantVersion);
    if (plan.action === 'refuse') fail(plan.why);
    let id = plan.id;
    if (plan.action === 'rename') {
      await call('PATCH', `/v1/appStoreVersions/${id}`, { data: { type: 'appStoreVersions', id, attributes: { versionString: wantVersion } } });
      console.log(`Renamed ${plan.from} to ${wantVersion}`);
    } else if (plan.action === 'create') {
      const made = await call('POST', '/v1/appStoreVersions', { data: { type: 'appStoreVersions',
        attributes: { platform, versionString: wantVersion, releaseType: 'AFTER_APPROVAL' },
        relationships: { app: { data: { type: 'apps', id: app } } } } });
      id = made.data.id;
      console.log(`Created ${wantVersion}`);
    }
    await call('PATCH', `/v1/appStoreVersions/${id}/relationships/build`, { data: { type: 'builds', id: build.id } });
    console.log(`Attached build ${wantBuild}`);
    const at = process.argv.indexOf('--notes-file');
    if (at !== -1) {
      const whatsNew = fs.readFileSync(process.argv[at + 1], 'utf8').trim();
      for (const n of await readNotes(id)) {
        await call('PATCH', `/v1/appStoreVersionLocalizations/${n.id}`, { data: { type: 'appStoreVersionLocalizations', id: n.id, attributes: { whatsNew } } });
      }
      console.log("Set What's New");
    }
    console.log(`RESULT: OK — ${wantVersion} is prepared with build ${wantBuild}; nothing submitted`);
    return;
  }

  const version = (await readVersions()).find(v => v.version === wantVersion);
  if (version) version.notes = await readNotes(version.id);
  const problem = submitProblem(version, wantVersion, wantBuild);
  if (problem) fail(problem);

  // A rejected submission stays open with its item REJECTED: mark that item resolved and send the
  // same submission again. Otherwise start one.
  let submission = (await openSubmissions())[0];
  if (submission && !['READY_FOR_REVIEW', 'UNRESOLVED_ISSUES'].includes(submission.attributes.state)) {
    fail(`a review submission is already ${submission.attributes.state}`);
  }
  submission ??= (await call('POST', '/v1/reviewSubmissions', { data: { type: 'reviewSubmissions',
    attributes: { platform }, relationships: { app: { data: { type: 'apps', id: app } } } } })).data;
  const item = (await readItems(submission.id)).find(i => i.relationships?.appStoreVersion?.data?.id === version.id);
  if (!item) {
    await call('POST', '/v1/reviewSubmissionItems', { data: { type: 'reviewSubmissionItems', relationships: {
      reviewSubmission: { data: { type: 'reviewSubmissions', id: submission.id } },
      appStoreVersion: { data: { type: 'appStoreVersions', id: version.id } } } } });
  } else if (item.attributes.state === 'REJECTED') {
    await call('PATCH', `/v1/reviewSubmissionItems/${item.id}`, { data: { type: 'reviewSubmissionItems', id: item.id, attributes: { resolved: true } } });
  }
  await call('PATCH', `/v1/reviewSubmissions/${submission.id}`, { data: { type: 'reviewSubmissions', id: submission.id, attributes: { submitted: true } } });
  const after = (await readVersions()).find(v => v.version === wantVersion);
  console.log(`RESULT: OK — ${wantVersion} (build ${wantBuild}) submitted; App Store Connect says ${after?.state}`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) await main();

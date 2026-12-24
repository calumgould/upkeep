import assert from 'node:assert/strict'
import {
  chmodSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  realpathSync,
  renameSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import type { TestContext } from 'node:test'

import github, { fingerprint } from '../src/integrations/github.ts'
import {
  activeLogin,
  configure,
  eligibility,
  personalCommands,
  pushMain,
  retryFamilies,
} from '../src/maintenance/projects.ts'
import type { Attempt, Inspection, Result } from '../src/maintenance/types/inspection.ts'
import automation from '../src/scheduling/automation.ts'
import { jobPlist, launchJob, lock, running, scriptDigest } from '../src/scheduling/jobs.ts'
import type { Runtime } from '../src/scheduling/types/runtime.ts'
import { windowFor } from '../src/scheduling/utils/schedule.ts'
import {
  binding,
  details,
  loadState,
  openRoot,
  record,
  revoked,
  saveState,
} from '../src/storage/records.ts'
import type { State } from '../src/storage/types/records.ts'
import type { Plan, Schedule, Selection } from '../src/storage/types/requests.ts'
import { parseCommand } from '../src/storage/utils/parseRequest.ts'
import type { Run } from '../src/types/run.ts'
import { digest, object, run, save } from '../src/utils/core.ts'
import { ServiceError } from '../src/utils/errors.ts'

const base = 'a'.repeat(40)
const next = 'b'.repeat(40)
const pin = digest('personal')
const remote = digest('remote')
const code = digest('service')
const checks = digest('verified suite')
const hash = digest('update')
const diff = 'diff --git a/yarn.lock b/yarn.lock\n-old\n+new\n'
const schedule: Schedule = { frequency: 'quarterly', hour: 18, minute: 0 }
const clock = (month: number, day: number, hour = 18, minute = 0) =>
  new Date(2027, month - 1, day, hour, minute).getTime()

const temporary = (t: TestContext) => {
  const dir = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))

  return dir
}

const fixture = (t: TestContext, policy: Plan['policy'] = 'review', repo = 'gallery') => {
  const dir = temporary(t)
  const root = join(dir, 'private')
  const profile = join(dir, 'profile')
  mkdirSync(profile, { mode: 0o700 })
  mkdirSync(join(profile, 'reports'), { mode: 0o700 })
  const selection: Selection = {
    profile,
    project: 'row',
    owner: 'sample',
    account: pin.slice(0, 16),
    preset: 'react',
    repo,
  }
  const plan: Plan = { ...selection, policy }
  const project = {
    id: 'row',
    name: 'Gallery',
    preset: 'react',
    repository: repo,
    notes: 'PRIVATE GUIDANCE',
  }
  const saveProfile = (changes = {}) =>
    save(join(profile, 'Upkeep.json'), {
      format: 'Upkeep-1',
      projects: [{ ...project, ...changes }],
    })
  saveProfile()
  assert.equal(openRoot(root, false), false)
  openRoot(root, true)
  const state = loadState(root)
  const attempts: Attempt[] = []
  const jobs: boolean[] = []
  const control = {
    time: clock(1, 1),
    notifications: 0,
    pushes: 0,
    pin,
    base,
    hash,
    diff,
    code,
    automatic: true,
    failPush: false,
    failMonitoring: false,
  }
  const result = (): Result => ({
    base: control.base,
    remote,
    checks,
    families: ['formatting'],
    minimumTests: 12,
    minimumFiles: 2,
    evidence: {
      base: control.base,
      changes: ['prettier 3.1.0 → 3.2.0'],
      checks: ['12 of 12 tests passed.'],
      reasons: [],
    },
    proposal: {
      hash: control.hash,
      diff: control.diff,
      automatic: control.automatic,
      push: async (guard, committed) => {
        guard()
        const claim = loadState(root)
        assert.equal(claim.grants[0].interrupted, true)
        assert.equal(details(claim.reports[0]).diff, diff)
        committed(next)
        guard()
        control.pushes++

        if (control.failPush) {
          throw new Error('PRIVATE PROVIDER FAILURE')
        }

        control.base = next

        if (control.failMonitoring) {
          throw new ServiceError('GitHub accepted the push. Check the deployment.')
        }

        return { sha: next, deployment: 'No release expected' }
      },
    },
  })
  const runtime: Runtime = {
    now: () => control.time,
    revoked: (grant) => revoked(root, grant),
    running: () => running(root),
    codes: () => new Set([control.code]),
    code: () => control.code,
    save: () => saveState(root, state),
    identity: () => ({ owner: 'sample', pin: control.pin }),
    job: (install) => {
      jobs.push(install)
    },
    notify: () => {
      control.notifications++
    },
    verifyHead: (_plan, expected) => (expected === control.base ? remote : digest('moved')),
    examine: async (attempt, _failure, accept) => {
      attempts.push(attempt)
      await accept(result())
    },
  }
  const service = automation(state, runtime)
  const app = async (request: object) =>
    object(await service.app(parseCommand(JSON.stringify(request))))
  const trial = async () => (await app({ action: 'trial', ...plan })).trial
  const enable = async () => {
    const key = await trial()
    await app({ action: 'enable', ...plan, trial: key })
    await service.tick()
    assert.equal(control.pushes, 0)
    control.time = clock(4, 1)
  }

  const approval = () => {
    const { id, grant, hash } = state.reports[0].report

    return { action: 'approve', profile, id, grant, hash }
  }

  return {
    root,
    profile,
    plan,
    selection,
    app,
    tick: service.tick,
    saveProfile,
    jobs,
    state,
    runtime,
    control,
    attempts,
    trial,
    enable,
    approval,
    result,
  }
}

const receipt = {
  app: '/Applications/Example & Test.app',
  scripts: digest('scripts'),
  node: '/usr/local/bin/node',
  nodeHash: digest('fixture'),
}

test('schedule boundaries use local time, including the latest missed Monday, month and quarter', () => {
  assert.deepEqual(windowFor(schedule, clock(7, 1, 17, 59)), {
    due: clock(4, 1),
    next: clock(7, 1),
  })
  assert.deepEqual(windowFor(schedule, clock(7, 1)), { due: clock(7, 1), next: clock(10, 1) })
  assert.deepEqual(windowFor({ ...schedule, frequency: 'monthly' }, clock(12, 25)), {
    due: clock(12, 1),
    next: clock(13, 1),
  })
  assert.deepEqual(windowFor({ ...schedule, frequency: 'weekly' }, clock(1, 4, 17)), {
    due: clock(1, -3),
    next: clock(1, 4),
  })
  const plist = JSON.parse(
    run('Validate synthetic plist', '/usr/bin/plutil', ['-convert', 'json', '-o', '-', '-'], {
      input: jobPlist(receipt),
    }).stdout
  )
  assert.equal(plist.RunAtLoad, true)
  assert.equal(plist.StartInterval, 300)
  assert.deepEqual(plist.ProgramArguments.slice(0, 2), ['/usr/bin/env', '-i'])
  assert.deepEqual(plist.ProgramArguments.slice(2, 4), ['/bin/sh', '-c'])
  assert.equal(plist.ProgramArguments.at(-1), receipt.scripts)
  assert.equal(plist.ProgramArguments[7], receipt.app)
})

test('only the shared schedule accepts timing, and it cannot carry project or publishing settings', async (t) => {
  const f = fixture(t)
  const request = { action: 'setSchedule', ...schedule }

  for (const change of [
    { profile: f.profile },
    { repo: f.plan.repo },
    { project: 'row' },
    { policy: 'automatic' },
    { frequency: 'daily' },
    { hour: 24 },
    { hour: -1 },
    { minute: 60 },
    { minute: 0.5 },
    { hour: undefined },
  ]) {
    await assert.rejects(f.app({ ...request, ...change }))
  }

  for (const override of [{ frequency: 'weekly' }, { hour: 8 }, { minute: 30 }, { schedule }]) {
    await assert.rejects(f.app({ action: 'trial', ...f.plan, ...override }))
    assert.throws(() =>
      parseCommand(JSON.stringify({ action: 'enable', ...f.plan, trial: hash, ...override }))
    )
  }

  const unexpected = () => assert.fail('Saving a schedule must stay local')
  Object.assign(f.runtime, { identity: unexpected, code: unexpected, codes: unexpected })
  const weekly = { frequency: 'weekly', hour: 7, minute: 15 }

  assert.deepEqual(await f.app({ action: 'setSchedule', ...weekly }), { ok: true })
  assert.deepEqual(loadState(f.root), { schedule: weekly, grants: [], trials: [], reports: [] })
  assert.deepEqual(f.jobs, [])
  assert.deepEqual(f.attempts, [])
})

test('a shared change resets all profiles at the next boundary without changing grants or starting work', async (t) => {
  const f = fixture(t, 'reports')
  const other = fixture(t, 'review', 'store')

  await f.enable()
  assert.deepEqual(await f.app({ action: 'status', profile: other.profile }), {
    schedule,
    grants: [],
    reports: [],
  })

  const trial = await f.app({ action: 'trial', ...other.plan })
  assert.deepEqual(Object.keys(trial).sort(), ['schedule', 'summary', 'trial'])
  assert.deepEqual(trial.schedule, schedule)

  await f.app({ action: 'setSchedule', ...schedule })
  await f.app({ action: 'enable', ...other.plan, trial: trial.trial })
  const before = loadState(f.root)
  assert.deepEqual(
    before.grants.map((grant) => grant.plan),
    [f.plan, other.plan]
  )

  const monthly = { frequency: 'monthly', hour: 9, minute: 30 }
  const change = { action: 'setSchedule', ...monthly }

  f.control.time = clock(5, 1, 9, 30)
  await f.app(change)
  await f.tick()

  assert.equal(f.attempts.length, 2)
  assert.deepEqual(f.jobs, [true, true])
  assert.deepEqual(
    loadState(f.root).grants,
    before.grants.map((grant) => ({
      ...grant,
      last: f.control.time,
      period: 20270501,
    }))
  )

  for (const plan of [f.plan, other.plan]) {
    const status = await f.app({ action: 'status', profile: plan.profile })
    assert.deepEqual(status.schedule, monthly)
    assert.equal(status.next, clock(6, 1, 9, 30))
    assert(Array.isArray(status.grants))
    assert.equal(status.grants.length, 1)
    assert.equal(status.grants[0].repo, plan.repo)
    assert.equal(status.grants[0].policy, plan.policy)

    for (const field of ['frequency', 'hour', 'minute', 'next', 'schedule']) {
      assert(!Object.hasOwn(status.grants[0], field))
    }
  }

  f.control.time = clock(6, 1, 9, 30)
  await f.app(change)
  await f.tick()
  await f.tick()

  assert.equal(f.attempts.length, 4)
  assert.equal(f.control.pushes, 0)
  const reports = loadState(f.root).reports
  assert.deepEqual(
    reports.map((entry) => entry.report.outcome),
    ['review', 'reported']
  )

  await f.app({ action: 'setSchedule', ...schedule })
  assert.deepEqual(loadState(f.root).reports, reports)
})

test('a project waiting in the queue claims only its latest due interval', async (t) => {
  const f = fixture(t, 'reports')
  const other = fixture(t, 'reports', 'store')
  await f.app({ action: 'setSchedule', ...schedule, frequency: 'monthly' })
  await f.enable()
  const trial = await f.app({ action: 'trial', ...other.plan })
  await f.app({ action: 'enable', ...other.plan, trial: trial.trial })

  f.control.time = clock(6, 1, 17, 59)
  const examine = f.runtime.examine
  f.runtime.examine = async (...args) => {
    await examine(...args)
    f.control.time = clock(6, 1)
  }

  await f.tick()
  assert.deepEqual(
    f.state.grants.map((grant) => grant.period),
    [20270501, 20270601]
  )
  await f.tick()
  assert.equal(f.attempts.filter((attempt) => attempt.selection.repo === 'store').length, 2)
})

test('changing only the time invalidates a trial even if the schedule changes back', async (t) => {
  const f = fixture(t)
  const trial = await f.trial()

  await f.app({ action: 'setSchedule', ...schedule, minute: 1 })
  assert.deepEqual(loadState(f.root).trials, [])

  await f.app({ action: 'setSchedule', ...schedule })
  await assert.rejects(f.app({ action: 'enable', ...f.plan, trial }), /new trial/)
  assert.deepEqual(f.jobs, [])
})

test('old grants require explicit disable before migrating to the shared schedule', async (t) => {
  const f = fixture(t)
  const other = fixture(t, 'automatic', 'store')

  await f.enable()
  await f.tick()
  await f.app({ action: 'trial', ...other.plan })

  const { grants, trials, reports } = loadState(f.root)
  const legacyPlan = ({ policy, ...selection }: Plan) => ({
    ...selection,
    frequency: 'weekly',
    policy,
    hour: 7,
    minute: 30,
  })
  const state = {
    grants: [{ ...grants[0], plan: legacyPlan(grants[0].plan) }],
    trials: [{ ...trials[0], plan: legacyPlan(trials[0].plan) }],
    reports,
    job: receipt,
  }
  const path = join(f.root, 'state.json')
  save(path, { version: 1, state, checksum: digest(JSON.stringify(state)) })
  const before = readFileSync(path)

  assert.deepEqual(loadState(f.root).schedule, schedule)
  assert.deepEqual(readFileSync(path), before)

  const db = lock(f.root)

  try {
    assert.throws(() => loadState(f.root, true, 'preview'), /Disable the old/)
    assert.throws(() => loadState(f.root, true, 'setSchedule'), /Disable the old/)
    assert.throws(() => loadState(f.root, true), /Disable the old/)
    const migrated = loadState(f.root, true, 'disable')
    assert.deepEqual(readFileSync(path), before)
    assert.deepEqual(migrated.trials, [])
    assert.deepEqual(migrated.reports, reports)
    assert.deepEqual(migrated.job, receipt)
    const { last, period } = migrated.grants[0]
    assert.deepEqual(migrated.grants, [{ ...grants[0], last, period }])
    const service = automation(migrated, { ...f.runtime, save: () => saveState(f.root, migrated) })
    await service.app({
      action: 'disable',
      grant: grants[0].grant,
      profile: f.profile,
      project: f.plan.project,
    })
    assert.deepEqual(loadState(f.root).grants, [])
    assert.equal(JSON.parse(readFileSync(path, 'utf8')).version, 2)
  } finally {
    db.close()
  }
})

test('preflight checks the signature, Node and both bundles before the entry point', (t) => {
  const app = join(temporary(t), 'Fixture & $(false).app')
  const dir = join(app, 'Contents/Resources/Maintenance')
  mkdirSync(dir, { recursive: true })

  const codex = join(dir, 'codex.mjs')
  const entry = join(dir, 'index.mjs')
  writeFileSync(codex, 'review')
  writeFileSync(entry, 'entry')

  const parent = join(app, 'tools')
  const bin = join(parent, 'bin')
  mkdirSync(bin, { recursive: true })
  const binary = join(bin, 'fixture')
  writeFileSync(binary, 'fixture', { mode: 0o700 })
  const fixture = { ...receipt, app, node: binary, scripts: scriptDigest(dir) }
  const args: string[] = JSON.parse(
    run('Parse fixture', '/usr/bin/plutil', ['-convert', 'json', '-o', '-', '-'], {
      input: jobPlist(fixture),
    }).stdout
  ).ProgramArguments
  assert(!args[4].includes(app))
  assert(args[4].endsWith('exec "$1" "$2/Contents/Resources/Maintenance/index.mjs" --tick'))
  assert.equal(args[6], binary)
  assert.equal(args[8], fixture.nodeHash)
  const simulate = (signature: boolean, fullPath = false) => {
    const command = [...args]
    command[4] = args[4]
      .replace('/usr/bin/codesign --verify --strict "$2"', signature ? 'true' : 'false')
      .replace(/exec .*$/, 'printf verified')

    if (!fullPath) {
      // Treat the private fixture as the root, not the writable temporary directory above it.
      command[4] = command[4].replace('[ "$dir" = / ]', '[ "$dir" = "$2" ]')
    }

    return run('Synthetic preflight', command[0], command.slice(1), { codes: [0, 1] }).stdout
  }

  if (app.startsWith('/private/tmp/')) {
    assert.equal(simulate(true, true), '')
  }

  assert.equal(simulate(true), 'verified')
  assert.equal(simulate(false), '')

  for (const path of [parent, bin]) {
    for (const mode of [0o777, 0o770, 0o707]) {
      chmodSync(path, mode)
      assert.equal(simulate(true), '')
    }

    chmodSync(path, 0o700)
  }

  assert.equal(simulate(true), 'verified')
  chmodSync(binary, 0o777)
  assert.equal(simulate(true), '')
  chmodSync(binary, 0o700)
  writeFileSync(binary, 'changed')
  assert.equal(simulate(true), '')
  writeFileSync(binary, 'fixture')

  writeFileSync(codex, 'changed')
  assert.equal(simulate(true), '')
  writeFileSync(codex, 'review')
  writeFileSync(entry, 'changed')
  assert.equal(simulate(true), '')
  writeFileSync(entry, 'entry')
  writeFileSync(join(dir, '.extra'), 'import')
  assert.throws(() => scriptDigest(dir))
  assert.equal(simulate(true), '')
})

const jobFixture = (t: TestContext) => {
  const library = temporary(t)
  const state: State = { schedule, grants: [], trials: [], reports: [] }
  const loaded = { path: '', args: Array<string>(), bootstraps: 0, bootouts: 0 }
  const load = (path: string) => {
    loaded.path = path
    loaded.args = JSON.parse(
      run('Parse fixture', '/usr/bin/plutil', ['-convert', 'json', '-o', '-', '-'], {
        input: readFileSync(path, 'utf8'),
      }).stdout
    ).ProgramArguments
  }

  const fake: Run = (_step, _file, command) => {
    if (command[0] === 'bootstrap') {
      load(command[2])
      loaded.bootstraps++
    }

    if (command[0] === 'bootout') {
      loaded.path = ''
      loaded.bootouts++
    }

    const { path, args } = loaded
    const stdout = `path = ${path}\nprogram = ${args[0]}\narguments = {\n${args.join('\n')}\n}`

    return { stdout, status: command[0] === 'print' && !path ? 113 : 0, stderr: '' }
  }

  const job = (install: boolean, current: typeof receipt) =>
    launchJob(install, state, current, () => {}, library, fake)

  return { job, loaded, load, state }
}

test('only explicit activation can create the fixed job, and a changed plist cannot load', async (t) => {
  const { job, state, loaded } = jobFixture(t)
  const current = { ...receipt, app: '/Moved.app', scripts: digest('changed scripts') }

  assert.throws(() => job(false, receipt))
  job(true, receipt)
  job(true, receipt)
  job(false, receipt)
  assert.equal(loaded.bootstraps, 1)

  assert.throws(() => job(false, { ...receipt, nodeHash: digest('changed Node') }))
  assert.throws(() => job(false, { ...receipt, node: '/other/bin/node' }))
  assert.throws(() => job(false, current))

  loaded.args.push('unexpected')
  assert.throws(() => job(true, current))
  loaded.args.pop()

  delete state.job
  assert.throws(() => job(true, current))
  state.job = receipt

  const f = fixture(t)
  await f.enable()
  state.grants = f.state.grants
  assert.throws(() => job(true, current))
  assert.equal(loaded.bootouts, 0)

  state.grants = []
  job(true, current)
  job(false, current)
  assert.equal(loaded.bootouts, 1)
  assert.equal(loaded.bootstraps, 2)
  assert.equal(state.job, current)

  writeFileSync(loaded.path, 'changed')
  assert.throws(() => job(true, current))
  assert.equal(loaded.bootouts, 1)
})

test('only re-enabling without grants can replace the exact legacy job', async (t) => {
  const { job, loaded, load, state } = jobFixture(t)
  const current = { ...receipt, scripts: digest('bundles') }
  const legacy = jobPlist(receipt, true)
  assert.equal(digest(legacy), '8d9c0ed85c042beae24f578df8316fd45092f75445139edf62baa8bb5af32b50')

  job(true, receipt)
  const path = loaded.path

  writeFileSync(path, legacy)
  assert.throws(() => job(true, current), /arguments changed/)
  load(path)
  assert.throws(() => job(false, current))
  assert.throws(() => job(false, receipt))

  const f = fixture(t)
  await f.enable()
  state.grants = f.state.grants
  assert.throws(() => job(true, current))

  state.grants = []
  writeFileSync(path, legacy + '\n')
  assert.throws(() => job(true, current))
  assert.equal(loaded.bootouts, 0)
  assert.equal(state.job, receipt)

  writeFileSync(path, legacy)
  job(true, current)
  job(false, current)
  assert.equal(loaded.bootouts, 1)
  assert.equal(loaded.bootstraps, 2)
  assert.equal(readFileSync(path, 'utf8'), jobPlist(current))
  assert.equal(state.job, current)
})

test('only an unambiguous local active user can authorise subsequent GitHub commands', () => {
  const hosts =
    'github.com:\n    git_protocol: https\n    users:\n        sample: {}\n        other: {}\n    user: sample\n'
  assert.equal(activeLogin(hosts), 'sample')

  for (const text of [
    hosts.repeat(2),
    hosts.replace('github.com', 'github.example'),
    hosts.replace('user: sample', 'user: missing'),
    hosts + '    user: other\n',
    hosts.replace('sample: {}', 'sample: &alias {}'),
    hosts + '    oauth_token: PRIVATE\n',
  ]) {
    assert.throws(
      () => activeLogin(text),
      (error) => !String(error).includes('PRIVATE')
    )
  }

  let active = 'sample'
  let calls = 0
  const command = personalCommands(
    'sample',
    () => active,
    () => {
      calls++

      return { stdout: '', status: 0, stderr: '' }
    }
  )
  command('read', '/unused', [])
  active = 'other'
  assert.throws(() => command('read', '/unused', []))
  assert.equal(calls, 1)
})

test('the repository pin requires the personal owner, current main and complete deployment statuses', () => {
  const account = { type: 'User', login: 'sample', id: 4 }
  const info = {
    owner: account,
    id: 7,
    full_name: 'sample/gallery',
    default_branch: 'main',
    archived: false,
    disabled: false,
    fork: false,
    permissions: { admin: true, push: true },
  }
  const statuses = {
    sha: base,
    state: 'success',
    total_count: 1,
    statuses: [{ context: 'Vercel – gallery', state: 'success' }],
  }
  const workflow = { path: '.github/workflows/build.yml', state: 'active', id: 77 }
  const successful = {
    path: workflow.path,
    workflow_id: workflow.id,
    head_sha: base,
    head_branch: 'main',
    event: 'push',
    status: 'completed',
    conclusion: 'success',
  }
  const runs = { total_count: 1, workflow_runs: [successful] }
  const client = github(
    'sample',
    { id: 'gallery', preset: 'react' },
    '/unused',
    (_step, _file, args) => {
      assert(!args.includes('POST'))
      const stdout = args.includes('ls-remote')
        ? `${base}\trefs/heads/main\n`
        : JSON.stringify(
            args.includes('user')
              ? account
              : args.includes('repos/sample/gallery')
                ? info
                : args.includes('repos/sample/gallery/actions/workflows/build.yml')
                  ? workflow
                  : args.includes(
                        `repos/sample/gallery/actions/workflows/build.yml/runs?branch=main&event=push&head_sha=${base}`
                      )
                    ? runs
                    : statuses
          )

      return { stdout, status: 0, stderr: '' }
    },
    '/fixture/gh'
  )

  assert.deepEqual(client.repository(base, true), { id: 7, user: 4, vercel: ['gallery'] })
  assert.throws(() => client.repository(next, true))
  const prove = () => client.repository(base, true, 'build.yml')
  assert.doesNotThrow(prove)

  for (const change of [
    { head_sha: next },
    { head_branch: 'other' },
    { event: 'workflow_dispatch' },
    { workflow_id: 9 },
    { path: 'other' },
    { status: 'queued' },
    { conclusion: 'failure' },
    { conclusion: 'skipped' },
  ]) {
    runs.workflow_runs = [{ ...successful, ...change }]
    assert.throws(prove)
  }

  runs.workflow_runs = []
  runs.total_count = 0
  assert.throws(prove)
  statuses.statuses = [{ context: 'another deployment', state: 'failure' }]
  assert.throws(() => client.repository(base, true))
  statuses.statuses = [{ context: 'Vercel – gallery', state: 'success' }]
  info.permissions.push = false
  assert.throws(() => client.repository(base, true))
  statuses.total_count++
  assert.throws(() => client.repository(base, false))
})

test('invalid fields, links, corrupt state and stale or superseded trials fail closed', async (t) => {
  const f = fixture(t)

  for (const change of [
    { profile: '/tmp/../other' },
    { command: 'publish' },
    { policy: 'push' },
    { repo: 'owner/repo' },
    { hour: 24 },
    { minute: 1.5 },
    { project: 'missing' },
    { preset: 'expo' },
  ]) {
    await assert.rejects(f.app({ ...f.plan, action: 'trial', ...change }))
  }

  assert.throws(() => parseCommand('{"action":"identity","action":"identity"}'))
  const changed = await f.trial()
  await assert.rejects(f.app({ ...f.plan, policy: 'automatic', action: 'enable', trial: changed }))
  const key = await f.trial()
  await f.trial()
  await assert.rejects(f.app({ ...f.plan, action: 'enable', trial: key }))
  const old = await f.trial()
  f.control.time += 1_800_001
  await assert.rejects(f.app({ ...f.plan, action: 'enable', trial: old }))

  for (const mutate of [
    () => {
      f.control.base = next
    },
    () => {
      f.control.code = digest('different')
    },
    () => {
      f.saveProfile({ notes: 'different' })
    },
    () => {
      f.control.pin = digest('another')
    },
  ]) {
    const trial = await f.trial()
    mutate()
    await assert.rejects(f.app({ ...f.plan, action: 'enable', trial }))
  }

  assert.deepEqual(f.jobs, [])
  assert.equal(f.state.grants.length, 0)
  const path = join(f.profile, 'reports')
  renameSync(path, join(f.profile, 'outside'))
  symlinkSync(join(f.profile, 'outside'), path)
  assert.throws(() => binding(f.plan))
  writeFileSync(join(f.root, 'state.json'), '{}')
  assert.throws(() => loadState(f.root))
  chmodSync(f.root, 0o755)
  assert.throws(() => openRoot(f.root, false))
})

test('activation requires fresh evidence for the workflow pinned by the trial', async (t) => {
  const f = fixture(t)
  f.runtime.examine = async (_attempt, _failure, accept) => {
    await accept({ ...f.result(), workflow: 'build.yml' })
  }

  const trial = await f.trial()
  assert.equal(loadState(f.root).trials[0].workflow, 'build.yml')
  f.runtime.verifyHead = (_plan, expected, publishing, workflow) => {
    assert.equal(expected, base)
    assert.equal(publishing, true)
    assert.equal(workflow, 'build.yml')
    throw new ServiceError('Workflow no longer passing')
  }

  await assert.rejects(f.app({ action: 'enable', ...f.plan, trial }), /no longer passing/)
  assert.deepEqual(f.jobs, [])
  assert.deepEqual(loadState(f.root).trials, [])
})

test('status, preview and Reports only have no write capability and never register tasks before enable', async (t) => {
  const f = fixture(t, 'reports')
  const identity = f.runtime.identity
  f.runtime.identity = () => {
    throw new Error('unexpected account access')
  }

  assert.deepEqual(await f.app({ action: 'status', profile: f.profile }), {
    schedule,
    grants: [],
    reports: [],
  })
  f.runtime.identity = identity
  const preview = await f.app({ action: 'preview', ...f.selection })
  assert.equal(object(preview.report).outcome, 'preview')
  assert.deepEqual(f.jobs, [])
  assert.equal(f.state.grants.length, 0)
  await f.enable()
  await f.tick()
  await f.tick()
  assert.equal(f.jobs.filter(Boolean).length, 1)
  assert.equal(f.attempts.length, 3)
  assert(f.attempts.every((item) => item.publishing === false))
  assert.equal(f.control.pushes, 0)
  assert.equal(f.control.notifications, 0)
  assert.equal(f.state.reports[0].report.outcome, 'reported')
  assert(!JSON.stringify(loadState(f.root)).includes('PRIVATE GUIDANCE'))
  assert(!details(f.state.reports[0]).markdown.includes('PRIVATE GUIDANCE'))
})

test('an exact review requires fresh checks and the private grant; stale actions cannot replay', async (t) => {
  const f = fixture(t)
  await f.enable()
  await f.tick()
  f.control.time = clock(10, 5)
  await f.tick()
  assert.equal(f.control.notifications, 1)
  const command = f.approval()
  const response = await f.app({ action: 'details', profile: f.profile, id: command.id })
  assert.equal(response.diff, diff)
  assert.equal(f.state.reports.length, 1)

  for (const fields of [{ id: code }, { profile: '/different' }, { hash: code }, { grant: code }]) {
    await assert.rejects(f.app({ ...command, ...fields }))
  }

  assert.equal(f.control.pushes, 0)
  assert.deepEqual(await f.app(command), { ok: true })
  assert.equal(f.attempts.length, 3)
  assert.equal(f.attempts[2].expectedBase, base)
  assert.equal(f.control.pushes, 1)
  assert.equal(loadState(f.root).reports[0].report.outcome, 'updated')
  await assert.rejects(f.app(command))
  assert.equal(f.control.pushes, 1)
})

test('approval cannot override changed files, guidance, credentials, main, code, candidate or failed checks', async (t) => {
  for (const reason of ['file', 'guidance', 'account', 'main', 'version', 'diff', 'hash', 'fail']) {
    const f = fixture(t)
    await f.enable()
    await f.tick()
    const command = f.approval()

    switch (reason) {
      case 'file':
        writeFileSync(
          join(f.profile, 'reports', `maintenance-${command.id}`, 'change.diff'),
          'altered'
        )
        break
      case 'guidance':
        f.saveProfile({ notes: 'new' })
        break
      case 'account':
        f.control.pin = digest('someone else')
        break
      case 'main':
        f.control.base = next
        break
      case 'version':
        f.control.code = pin
        break
      case 'diff':
        f.control.diff += 'extra'
        break
      case 'hash':
        f.control.hash = code
        break
      case 'fail':
        f.runtime.examine = async () => {
          throw new Error('PRIVATE PROVIDER FAILURE')
        }

        break
    }

    await assert.rejects(f.app(command), (error) => !String(error).includes('PRIVATE'))
    assert.equal(f.control.pushes, 0, reason)
    await assert.rejects(f.app(command))
    assert.equal(loadState(f.root).reports[0].report.outcome, 'blocked')
  }
})

test('skip is local and disabling revokes pending authority without working accounts or a matching row', async (t) => {
  const f = fixture(t)
  await f.enable()
  await f.tick()
  const first = f.approval()
  await assert.rejects(
    f.app({ ...f.plan, profile: '/another', action: 'trial' }),
    /already enabled/
  )
  await f.app({ ...first, action: 'skip' })
  await assert.rejects(f.app(first))
  f.control.time = clock(7, 2)
  await f.tick()
  const pending = f.approval()
  f.saveProfile({ repository: 'moved' })
  f.runtime.identity = () => {
    throw new Error('no credentials')
  }

  await f.app({
    action: 'disable',
    profile: f.profile,
    project: f.plan.project,
    grant: pending.grant,
  })
  assert.deepEqual(loadState(f.root).grants, [])
  assert.equal(details(f.state.reports[0]).report.outcome, 'skipped')
  await assert.rejects(f.app(pending))
  assert.equal(f.control.pushes, 0)
})

test('missing external tools never prevent status, Skip or disabling an active grant', async (t) => {
  const f = fixture(t)
  await f.enable()
  await f.tick()
  const proposal = f.approval()
  const missingTools = () => {
    throw new ServiceError('Install Docker Desktop.')
  }

  f.runtime.codes = missingTools
  f.runtime.code = missingTools
  f.runtime.identity = () => {
    throw new Error('unexpected account access')
  }

  const { grants } = await f.app({ action: 'status', profile: f.profile })
  assert(Array.isArray(grants))
  assert.equal(grants[0].problem, 'Install Docker Desktop.')
  await f.app({ ...proposal, action: 'skip' })
  await f.app({
    action: 'disable',
    project: f.plan.project,
    profile: f.profile,
    grant: proposal.grant,
  })
  assert.deepEqual(loadState(f.root).grants, [])
  assert.equal(f.control.pushes, 0)
})

test('a marker projects an immediate stop without writes and the next locked load persists it', async (t) => {
  for (const asLink of [false, true]) {
    const f = fixture(t)
    await f.enable()
    await f.tick()
    const decision = f.approval()
    const marker = join(f.root, `revoked-${decision.grant}`)
    const statePath = join(f.root, 'state.json')
    const before = readFileSync(statePath)

    if (asLink) {
      symlinkSync(join(f.root, 'missing'), marker)
    } else {
      writeFileSync(marker, 'revoked\n', { mode: 0o600, flag: 'wx' })
    }

    f.runtime.identity = () => {
      throw new Error('unexpected account access')
    }

    const projected = loadState(f.root)
    const service = automation(projected, f.runtime)
    const status = object(await service.app({ action: 'status', profile: f.profile }))
    assert.deepEqual(status.grants, [])
    assert.equal(projected.reports[0].report.outcome, 'skipped')
    assert.equal(projected.reports[0].report.grant, undefined)
    assert.equal(projected.reports[0].pending, undefined)
    assert.deepEqual(readFileSync(statePath), before)
    await assert.rejects(service.app(parseCommand(JSON.stringify(decision))))
    const db = lock(f.root)

    try {
      assert.deepEqual(loadState(f.root, true).grants, [])
    } finally {
      db.close()
    }

    assert.notDeepEqual(readFileSync(statePath), before)
    assert.equal(f.control.pushes, 0)
  }
})

test('a stale approval cannot bypass a stop saved after the state loaded', async (t) => {
  const f = fixture(t)
  await f.enable()
  await f.tick()
  const command = f.approval()
  writeFileSync(join(f.root, `revoked-${command.grant}`), 'revoked\n')

  await assert.rejects(f.app(command), /disabled/)
  assert.equal(loadState(f.root).reports[0].report.outcome, 'skipped')
  assert.equal(f.control.pushes, 0)
})

test('revocation after load, before commit or before push prevents publication', async (t) => {
  for (const stage of ['due', 'commit', 'push']) {
    const f = fixture(t, 'automatic')
    await f.enable()
    const stop = () =>
      writeFileSync(join(f.root, `revoked-${f.state.grants[0].grant}`), 'revoked\n')
    let commits = 0

    if (stage === 'due') {
      stop()
    }

    f.runtime.examine = async (_attempt, _failure, accept) => {
      const result = f.result()
      assert(result.proposal)
      result.proposal.push = async (guard, committed) => {
        if (stage === 'commit') {
          stop()
        }

        guard()
        commits++
        committed(next)
        stop()
        guard()
        f.control.pushes++
        throw new Error('unexpected push')
      }

      await accept(result)
    }

    await f.tick()
    assert.equal(commits, stage === 'push' ? 1 : 0)
    assert.equal(f.control.pushes, 0)
    assert.deepEqual(loadState(f.root).grants, [])
  }
})

test('status distinguishes an active lock from a claim left by an interrupted process', async (t) => {
  const f = fixture(t)
  await f.enable()
  const db = lock(f.root)
  chmodSync(join(f.root, 'batch.lock'), 0o600)
  const problem = async () => {
    const status = await f.app({ action: 'status', profile: f.profile })
    assert(Array.isArray(status.grants))

    return status.grants[0].problem
  }

  f.state.grants[0].running = true

  try {
    assert.equal(await problem(), undefined)
  } finally {
    db.close()
  }

  assert.match(await problem(), /did not finish/)
})

test('moving west cannot claim the same local calendar period twice', async (t) => {
  const original = process.env.TZ

  try {
    for (const frequency of ['weekly', 'monthly', 'quarterly'] as const) {
      process.env.TZ = 'Europe/London'
      const f = fixture(t, 'reports')
      await f.app({ action: 'setSchedule', ...schedule, frequency })
      await f.enable()
      const day = frequency === 'weekly' ? 5 : 1
      f.control.time = clock(4, day)
      await f.tick()
      assert.equal(loadState(f.root).grants[0].period, 20270400 + day)
      process.env.TZ = 'America/Los_Angeles'
      const status = await f.app({ action: 'status', profile: f.profile })
      assert.equal(
        status.next,
        frequency === 'weekly' ? clock(4, 12) : clock(frequency === 'monthly' ? 5 : 7, 1)
      )
      f.control.time = clock(4, day)
      await f.tick()
      assert.equal(f.state.reports.length, 1)
      f.control.time = clock(7, 5)
      await f.tick()
      assert.equal(f.state.reports.length, 2)
    }
  } finally {
    if (original === undefined) {
      delete process.env.TZ
    } else {
      process.env.TZ = original
    }
  }
})

test('automatic checks split a mixed update, recheck against the new head and retain blocked families', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  const runs: [string | undefined, string | undefined][] = []
  f.runtime.examine = async (attempt, _failure, accept) => {
    runs.push([attempt.family, attempt.expectedBase])

    if (attempt.family === 'lint') {
      throw new Error('PRIVATE PROVIDER FAILURE')
    }

    f.control.automatic = attempt.family === 'formatting'
    await accept({ ...f.result(), families: ['lint', 'React', 'formatting'] })
  }

  await f.tick()
  assert.deepEqual(runs, [
    [undefined, undefined],
    ['lint', base],
    ['React', base],
    ['formatting', base],
    ['React', next],
  ])
  assert.equal(f.control.pushes, 1)
  assert.equal(f.control.notifications, 1)
  assert.deepEqual(
    f.state.reports.map((item) => item.report.outcome),
    ['review', 'updated', 'blocked']
  )
  assert.equal(loadState(f.root).reports[0].pending?.base, next)
  assert.equal(f.state.grants[0].problem, undefined)
  assert.equal(f.state.grants[0].blocked, f.state.reports[2].report.id)
  assert(!JSON.stringify(f.state).includes('PRIVATE'))
})

test('a waiting family that disappears after a push cannot reuse the stale proposal', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  f.runtime.examine = async (attempt, _failure, accept) => {
    f.control.automatic = attempt.family === 'formatting'
    const result = { ...f.result(), families: ['React', 'formatting'] }

    if (attempt.expectedBase === next) {
      assert.equal(attempt.family, 'React')
      delete result.proposal
      result.evidence.changes = []
    }

    await accept(result)
  }

  await f.tick()
  assert.equal(f.control.pushes, 1)
  assert.deepEqual(
    f.state.reports.map((item) => item.report.outcome),
    ['current', 'updated']
  )
  assert.equal(loadState(f.root).grants[0].problem, undefined)
})

test('a blocked family stays visible beyond recent history, notifies once, and clears after a clean run', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  const examine = f.runtime.examine
  f.runtime.examine = async () => {
    throw new Error('blocked')
  }

  await f.tick()
  await f.tick()
  assert.equal(f.control.notifications, 1)
  const original = f.state.reports[0]

  for (let i = 0; i < 52; i++) {
    f.state.reports.unshift({
      ...original,
      report: {
        ...original.report,
        date: f.control.time + i + 1,
        id: digest(String(i)),
        outcome: 'preview',
      },
    })
  }

  const status = await f.app({ action: 'status', profile: f.profile })
  assert(Array.isArray(status.grants) && Array.isArray(status.reports))
  assert.equal(status.grants[0].blocked, original.report.id)
  assert.equal(status.reports.length, 51)
  assert.equal(status.reports.at(-1).id, original.report.id)
  f.control.time = clock(7, 1)
  f.runtime.examine = examine
  await f.tick()
  assert.equal(f.control.pushes, 1)
  assert.equal(f.control.notifications, 1)
  assert.equal(loadState(f.root).grants[0].blocked, undefined)
})

test('a changed installation stops family retries before the next inspection', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  let calls = 0
  f.runtime.examine = async (_attempt, failure) => {
    calls++
    f.control.code = digest('changed')
    failure.families = ['lint', 'formatting']
    failure.evidence = f.result().evidence
    throw new Error('failed checks')
  }

  await f.tick()

  assert.equal(calls, 1)
  assert.match(f.state.grants[0].problem ?? '', /new trial/)
  assert.equal(f.control.pushes, 0)
})

test('a failed combined proposal retries families but never repeats an uncertain push', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  f.control.failPush = true
  f.runtime.examine = async (attempt, failure, accept) => {
    if (!attempt.family) {
      failure.families = ['lint', 'formatting']
      failure.evidence = f.result().evidence
      throw new Error('failed checks')
    }

    await accept(f.result())
  }

  await f.tick()
  f.control.time = clock(10, 4)
  await f.tick()
  assert.equal(f.control.pushes, 1)
  const state = loadState(f.root)
  assert.equal(state.grants[0].interrupted, true)
  assert.equal(f.control.notifications, 1)
  const recovery = details(state.reports[0])
  assert.equal(recovery.report.outcome, 'blocked')
  assert.equal(recovery.diff, diff)
  assert(recovery.markdown.includes(next))
  assert(!recovery.markdown.includes('PRIVATE'))
})

test('failed deployment monitoring retains the exact diff and known SHA without another push', async (t) => {
  const f = fixture(t, 'automatic')
  await f.enable()
  f.control.failMonitoring = true
  await f.tick()
  await f.app({ action: 'setSchedule', ...schedule, frequency: 'weekly' })
  f.control.time = clock(10, 4)
  await f.tick()
  const state = loadState(f.root)
  const recovery = details(state.reports[0])
  assert.equal(f.control.pushes, 1)
  assert.equal(state.grants[0].interrupted, true)
  assert.equal(recovery.report.outcome, 'blocked')
  assert.equal(recovery.diff, diff)
  assert.match(recovery.markdown, /GitHub accepted the push/)
  assert(recovery.markdown.includes(next))
  const json = JSON.parse(
    readFileSync(
      join(f.profile, 'reports', `maintenance-${recovery.report.id}`, 'report.json'),
      'utf8'
    )
  )
  assert.equal(json.sha, next)
  assert.deepEqual(json.changes, f.result().evidence.changes)
})

test('only a checked main child is submitted; mismatched content fails before commit', async () => {
  const calls: string[] = []
  const client = {
    commit: () => {
      calls.push('commit')

      return next
    },
    push: (parent: string, sha: string, guard: () => void) => {
      guard()
      calls.push(`push ${parent} ${sha}`)
    },
    monitor: async () => {
      calls.push('monitor')

      return 'Production workflow succeeded' as const
    },
  }
  const publish = { 'yarn.lock': 'lock' }
  const proposal = {
    base,
    publish,
    hash: fingerprint(base, publish),
    changes: [],
  }
  const guard = () => {
    calls.push('guard')
  }

  const committed = (sha: string) => calls.push(`saved ${sha}`)
  await assert.rejects(pushMain(client, { ...proposal, hash }, 'tree', guard, committed))
  assert.deepEqual(calls, [])
  await pushMain(client, proposal, 'tree', guard, committed)
  assert.deepEqual(calls, [
    'guard',
    'commit',
    `saved ${next}`,
    'guard',
    `push ${base} ${next}`,
    'monitor',
  ])
  client.monitor = async () => {
    throw new Error('PRIVATE')
  }

  await assert.rejects(
    pushMain(client, proposal, 'tree', guard, committed),
    /GitHub accepted the push/
  )
})

test('both suites, independent approval, native metadata, warnings and the audit gate publication', () => {
  const tests = { files: 2, total: 12, passed: 12, skipped: 0, suite: 'same' }
  const passed = ['immutable install', 'typecheck', 'lint', 'format:check', 'test', 'build']
  const baseline = { audit: [], warnings: [], checks: { failed: [], warnings: [], passed, tests } }
  const good: Inspection = {
    baseline,
    updated: baseline,
    review: { verdict: 'approve', reason: 'clear' },
    reasons: [],
  }
  const eligible = (report: Inspection, preset: 'expo' | 'react' = 'react') =>
    eligibility(report, { minimumFiles: 2, minimumTests: 12 }, true, true, {
      id: 'gallery',
      preset,
    })
  assert(eligible(good))
  assert.throws(() => eligible(good, 'expo'))
  const native = {
    ...baseline,
    checks: {
      ...baseline.checks,
      passed: [...passed.slice(0, -1), 'offline Expo compatibility', 'live Expo compatibility'],
    },
  }
  assert(eligible({ ...good, baseline: native, updated: native }, 'expo'))
  assert.equal(
    eligible({ ...good, reasons: ['Check runtime behaviour beyond the local suite.'] }),
    false
  )

  for (const change of [
    { tests: undefined },
    { tests: { ...tests, skipped: 1 } },
    { tests: { ...tests, files: 1 } },
    { tests: { ...tests, suite: 'changed' } },
    { failed: ['test'] },
    { passed: passed.slice(0, -1) },
  ]) {
    assert.throws(() =>
      eligible({ ...good, updated: { ...baseline, checks: { ...baseline.checks, ...change } } })
    )
  }

  assert.throws(() => eligible({ ...good, review: { verdict: 'review', reason: 'security' } }))
  assert.throws(() => eligible({ ...good, updated: { ...baseline, warnings: ['new'] } }))
  assert.throws(() =>
    eligible({
      ...good,
      updated: {
        ...baseline,
        audit: [{ id: 3, name: 'x', severity: 'critical', versions: ['1.0.0'] }],
      },
    })
  )
})

test('failed security review, missing evidence or a new advisory cannot trigger a family retry', () => {
  const baseline = {
    audit: [],
    warnings: [],
    checks: { failed: [], warnings: [], passed: ['immutable install'] },
  }
  const updated = { ...baseline, checks: { ...baseline.checks, failed: ['test'] } }
  const changes = ['lint', 'formatting'].map((group) => ({
    group,
    section: 'devDependencies' as const,
    path: 'package.json',
    name: group,
    lookup: group,
    spec: '1.0.0',
    current: '1.0.0',
    latest: '1.0.1',
    major: false,
  }))
  const failed = {
    base,
    baseline,
    updated,
    changes,
    review: { verdict: 'approve', reason: 'clear' },
    reasons: ['Update failed: test.'],
  }
  assert.deepEqual(retryFamilies(failed), ['lint', 'formatting'])
  const audit = [{ id: 7, severity: 'high', name: 'example', versions: ['1.0.1'] }]

  for (const change of [
    { review: { verdict: 'block', reason: 'unsafe' } },
    { review: { verdict: 'review', reason: 'security' } },
    { reasons: ['Additional checks flagged security.'] },
    { updated: { ...updated, audit } },
    { baseline: { ...baseline, audit } },
    { updated: undefined },
  ]) {
    assert.deepEqual(retryFamilies({ ...failed, ...change }), [])
  }
})

test('workspace, patch and workflow pins depend on the exact isolated files', (t) => {
  const { selection } = fixture(t)
  const source = temporary(t)
  const paths = [
    'sites/shop/package.json',
    'modules/orders/package.json',
    'modules/common/package.json',
    '.github/workflows/build.yml',
    '.yarn/patches/lib.patch',
  ]
  const checkout = { base, source, paths, tests: ['sites/shop/page.test.ts'] }
  const remote = { id: 1, user: 2, vercel: [] }
  const scripts = {
    typecheck: 'tsc -b',
    lint: 'eslint .',
    'format:check': 'prettier . --check',
    test: 'vitest run',
    build: 'yarn workspace @sample/store build',
  }
  const spec = 'patch:lib@npm%3A1.0.0#~/.yarn/patches/lib.patch'

  for (const folder of [
    'sites/shop',
    'modules/orders',
    'modules/common',
    '.github/workflows',
    '.yarn/patches',
  ]) {
    mkdirSync(join(source, folder), { recursive: true })
  }

  save(join(source, 'package.json'), {
    name: 'root',
    private: true,
    workspaces: ['sites/shop', 'modules/*'],
    dependencies: { lib: spec },
    packageManager: 'yarn@4.19.0',
    scripts,
  })
  const web = {
    name: '@sample/store',
    private: true,
    scripts: { build: 'vite build' },
    dependencies: { '@sample/orders': 'workspace:*' },
  }
  const orders = { name: '@sample/orders', private: true, dependencies: { common: 'workspace:*' } }
  save(join(source, paths[0]), web)
  save(join(source, paths[1]), orders)
  save(join(source, paths[2]), { name: 'common', private: true })
  writeFileSync(join(source, '.nvmrc'), '24')
  writeFileSync(join(source, 'yarn.lock'), `lib@${spec}::version=1.0.0&hash=abcdef`)
  writeFileSync(
    join(source, '.yarnrc.yml'),
    'nodeLinker: node-modules\nnmHoistingLimits: workspaces\n'
  )
  writeFileSync(join(source, paths[3]), 'on: push')
  writeFileSync(join(source, paths[4]), 'patch')
  const before = configure(selection, checkout, remote, true)
  assert.equal(before.project.pins?.workspaces?.build, '@sample/store')
  assert.equal(before.project.pins?.workspaces?.members.length, 3)

  for (const member of [
    { dependencies: {} },
    { scripts: { build: 'vite build' }, devDependencies: { vite: '7.0.0' } },
    { scripts: { start: 'node server.js' } },
    { devDependencies: { vite: '7.0.0' } },
  ]) {
    save(join(source, paths[1]), { ...orders, ...member })
    assert.throws(() => configure(selection, checkout, remote, true), /one Vite app/)
    assert.equal(configure(selection, checkout, remote, false).fullSuite, false)
  }

  save(join(source, paths[1]), orders)

  for (const invalid of [
    { name: 'common' },
    { private: false },
    { scripts: { build: 'echo ok' } },
    { workspaces: ['more/*'] },
  ]) {
    save(join(source, paths[0]), { ...web, ...invalid })
    assert.throws(() => configure(selection, checkout, remote, true))
  }

  assert.throws(() =>
    configure(
      selection,
      { ...checkout, paths: [...paths, 'modules/../package.json'] },
      remote,
      true
    )
  )
  save(join(source, paths[0]), { ...web, jest: { setupFilesAfterEnv: ['different.ts'] } })
  assert.notEqual(configure(selection, checkout, remote, true).checks, before.checks)
  save(join(source, paths[0]), { ...web, devDependencies: { prettier: '3.0.0' } })
  assert.equal(configure(selection, checkout, remote, true).checks, before.checks)
  assert.equal(before.project.pins?.patch?.hash, digest('patch'))
  writeFileSync(join(source, paths[4]), 'changed')
  assert.notEqual(configure(selection, checkout, remote, true).checks, before.checks)
  writeFileSync(join(source, paths[4]), 'patch')
  writeFileSync(join(source, paths[3]), 'changed')
  assert.notEqual(configure(selection, checkout, remote, true).checks, before.checks)
  assert.throws(() => configure(selection, checkout, { ...remote, vercel: ['site'] }, true))
})

test('generic React and Expo need approved full-suite scripts; executable settings cannot self-authorise', (t) => {
  const { selection, profile } = fixture(t)
  const source = temporary(t)
  const checkout = {
    base,
    source,
    paths: ['.nvmrc', 'package.json', 'yarn.lock', '.yarnrc.yml'],
    tests: ['screen.test.ts'],
  }
  const remote = { id: 1, user: 2, vercel: [] }
  writeFileSync(join(source, '.nvmrc'), '24')
  writeFileSync(join(source, 'yarn.lock'), '')
  writeFileSync(join(source, '.yarnrc.yml'), 'nodeLinker: node-modules\n')
  const scripts = {
    typecheck: 'tsc --noEmit',
    lint: 'eslint .',
    'format:check': 'prettier . --check',
    test: 'vitest run',
    build: 'vite build',
  }
  const write = (test: string, extra = {}) =>
    save(join(source, 'package.json'), {
      ...extra,
      name: 'gallery-ui',
      private: true,
      packageManager: 'yarn@4.19.0',
      scripts: { ...scripts, test },
    })
  write('vitest run')
  assert(configure(selection, checkout, remote, true).fullSuite)
  write('jest')
  const expo = { ...selection, preset: 'expo' } as const
  const initial = configure(expo, checkout, remote, true)
  assert(initial.fullSuite)
  write('jest', { jest: { testEnvironment: 'node' } })
  assert.notEqual(configure(expo, checkout, remote, true).checks, initial.checks)
  write('jest', { dependencies: { zod: '4.1.0' } })
  assert.equal(configure(expo, checkout, remote, true).checks, initial.checks)
  write('echo ok')
  assert.throws(() => configure(selection, checkout, remote, true))
  assert.equal(configure(selection, checkout, remote, false).fullSuite, false)
  writeFileSync(join(source, '.yarnrc.yml'), 'nodeLinker: node-modules\nplugins: []\n')
  assert.throws(() => configure(selection, checkout, remote, false))
  const evidence = { changes: [], checks: [], reasons: [], next: 'Check these changes.' }
  assert.throws(() =>
    record(selection, Date.now(), 'preview', 'Preview', {
      ...evidence,
      diff: 'x'.repeat(3_000_001),
    })
  )
  const entry = record(selection, Date.now(), 'preview', 'Preview', evidence)
  assert.equal(
    JSON.parse(
      readFileSync(
        join(profile, 'reports', `maintenance-${entry.report.id}`, 'report.json'),
        'utf8'
      )
    ).outcome,
    'preview'
  )
})

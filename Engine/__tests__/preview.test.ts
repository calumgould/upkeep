import assert from 'node:assert/strict'
import {
  mkdirSync,
  mkdtempDisposableSync,
  mkdtempSync,
  realpathSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'

import { piSummary } from '#src/agents/pi'
import { eligible, openUpkeepPR, repositories } from '#src/integrations/github'
import {
  checkApproval,
  checkProject,
  currentReview,
  details,
  history,
  saveReport,
  unresolvedWrite,
} from '#src/storage/reports'
import { request, validation, type Preview, type Validation } from '#src/types/preview'

const preview: Preview = {
  action: 'preview',
  owner: 'example',
  repo: 'shop',
  project: 'store',
  preset: 'react',
  runMode: 'manualReview',
  profile: '/fixture',
  prompt: 'Update dependencies.',
  provider: 'example',
  model: 'group/chat',
  thinking: 'medium',
}

test('image setup accepts only the bundled recipe, not caller-supplied build options', () => {
  const build = { action: 'buildImage' }
  assert(request.safeParse(build).success)

  for (const fields of [
    { file: '/tmp/recipe' },
    { context: '/' },
    { tag: 'other' },
    { args: ['--ssh'] },
  ]) {
    assert(!request.safeParse({ ...build, ...fields }).success)
  }
})

test('only explicit previews of a named repository can start work', () => {
  for (const preset of ['react', 'expo', 'node', 'monorepo']) {
    const target = { ...preview, preset }
    assert.deepEqual(request.parse(target), target)
  }

  assert(request.safeParse({ ...preview, runMode: 'reportOnly' }).success)

  for (const fields of [
    { runMode: undefined },
    { runMode: null },
    { runMode: 'publish' },
    { runMode: 'unknown' },
    { action: 'enable' },
    { action: 'approve' },
    { action: 'trial' },
    { policy: 'automatic' },
    { requiredChecks: { owner: preview.owner, repo: preview.repo, scripts: ['deploy'] } },
    { scripts: ['deploy'] },
    { preset: 'local' },
    { preset: 'unknown' },
    { provider: '--model' },
    { model: undefined },
    { model: '--help' },
    { model: 'group/chat:high' },
    { model: 'group/*' },
    { thinking: 'auto' },
    { repo: 'another/shop' },
    { repo: '../shop' },
    { repo: '.' },
    { repo: '..' },
    { repo: 'app\nname' },
    { repo: 'app\\name' },
    { repo: 'app.GIT' },
    { prompt: ' ' },
    { prompt: 'é'.repeat(4097) },
  ]) {
    assert(!request.safeParse({ ...preview, ...fields }).success)
  }
})

test('automatic PRs require matching account and repository approval outside the profile', () => {
  using folder = mkdtempDisposableSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  const profile = join(folder.path, 'Profile')
  mkdirSync(profile)
  const approval = { owner: preview.owner, repo: preview.repo, ownerID: 7, repositoryID: 12 }
  const run = { ...preview, profile, runMode: 'pullRequest' }

  assert(!request.safeParse(run).success)
  assert(!request.safeParse({ ...preview, approval }).success)
  assert(!request.safeParse({ ...run, approval, repo: 'other' }).success)
  assert(request.safeParse({ ...run, approval }).success)

  const file = 'approved-pull-requests.json'
  writeFileSync(join(profile, file), JSON.stringify([approval]))
  assert.throws(() => checkApproval(profile, approval, 'pullRequest'))
  writeFileSync(join(folder.path, file), JSON.stringify([approval]))
  checkApproval(profile, approval, 'pullRequest')
  assert.throws(() => checkApproval(profile, { ...approval, ownerID: 8 }, 'pullRequest'))
  assert.throws(() => checkApproval(profile, { ...approval, repositoryID: 13 }, 'pullRequest'))

  const merge = { ...run, runMode: 'mergePullRequest' }
  assert(!request.safeParse(merge).success)
  assert(request.safeParse({ ...merge, approval }).success)
  assert.throws(() => checkApproval(profile, approval, 'mergePullRequest'))

  writeFileSync(join(folder.path, 'approved-merges.json'), JSON.stringify([approval]))
  checkApproval(profile, approval, 'mergePullRequest')
})

test('scheduled runs use the project override before the profile default and reject stale modes', () => {
  using folder = mkdtempDisposableSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  const profile = folder.path
  mkdirSync(join(profile, 'reports'))
  const { project, repo, owner, preset } = preview
  const target = { owner, repo, ownerID: 7, repositoryID: 12 }
  const scheduled = { ...preview, profile, scheduledTarget: target }
  const merge = { ...scheduled, runMode: 'mergePullRequest' as const, approval: target }
  const file = join(profile, 'Upkeep.json')
  const saved = { id: project, repository: repo, preset }
  const settings = { format: 'Upkeep-1', projects: [saved] }
  writeFileSync(file, JSON.stringify(settings))
  checkProject(scheduled)
  assert.throws(() => checkProject(merge))

  const defaults = { ...settings, defaultRunMode: 'mergePullRequest' }
  writeFileSync(file, JSON.stringify(defaults))
  checkProject(merge)
  assert.throws(() => checkProject(scheduled))

  writeFileSync(
    file,
    JSON.stringify({ ...defaults, projects: [{ ...saved, runMode: 'manualReview' }] })
  )
  checkProject(scheduled)
  assert.throws(() => checkProject(merge))
  checkProject({ ...preview, profile, runMode: 'reportOnly' })
})

test('scheduled runs cannot change the approved repository or account', () => {
  const approval = { owner: preview.owner, repo: preview.repo, ownerID: 7, repositoryID: 12 }
  const run = { ...preview, runMode: 'mergePullRequest', approval }

  assert(request.safeParse({ ...run, scheduledTarget: approval }).success)

  for (const change of [
    { owner: 'other' },
    { repo: 'other' },
    { ownerID: 9 },
    { repositoryID: 14 },
  ]) {
    assert(!request.safeParse({ ...run, scheduledTarget: { ...approval, ...change } }).success)
  }
})

test('open Upkeep PRs are found across pages without confusing forks or other branches', () => {
  const pull = (id: number, ref: string) => ({ number: id, head: { ref, repo: { id } } })
  const ref = 'upkeep/dependencies-1234'
  const ignored = [pull(99, ref), pull(12, 'feature/example')]

  assert.equal(
    openUpkeepPR('example', 'app', 12, () => ignored),
    undefined
  )
  const found = openUpkeepPR('example', 'app', 12, (path) =>
    path.endsWith('page=1') ? Array(100).fill(ignored[0]) : [pull(12, ref)]
  )

  assert.equal(found, 12)
})

test('GitHub names and project IDs have different rules', () => {
  for (const name of [
    'personal',
    'Credentials',
    'auth',
    'secrets',
    'enabled',
    '.github',
    '_app',
    '-app',
    'app..name',
  ]) {
    assert(request.safeParse({ ...preview, repo: name }).success)
    assert(!request.safeParse({ ...preview, project: name }).success)
  }
})

const owner = { type: 'User' as const, login: 'example', id: 123 }

const repository = (name: string) => ({
  owner,
  name,
  full_name: `example/${name}`,
  default_branch: 'main',
  fork: false,
  archived: false,
  disabled: false,
})

test('GitHub results must belong to the same account and use main', () => {
  const repo = repository('shop')
  assert(eligible(owner, repo))

  for (const change of [
    { owner: { ...owner, id: 456 } },
    { full_name: 'other/shop' },
    { default_branch: 'dev' },
    { fork: true },
    { archived: true },
  ]) {
    assert(!eligible(owner, { ...repo, ...change }))
  }
})

test('browsing accepts exactly 2,000 raw results and rejects overflow before filtering', () => {
  const rows = Array.from({ length: 2000 }, (_, index) => repository(`app-${index}`))

  const read = (endpoint: string) => {
    if (endpoint === 'user') {
      return owner
    }

    const page = Number(new URLSearchParams(endpoint.split('?')[1]).get('page'))

    return rows.slice((page - 1) * 100, page * 100)
  }

  assert(rows[99])
  rows[99].fork = true

  assert.deepEqual(repositories(read), {
    owner: 'example',
    repositories: rows.filter((row) => !row.fork).map((row) => row.name),
  })

  rows.push({ ...repository('overflow'), archived: true })
  assert.throws(() => repositories(read), /Too many repositories/)
})

test('browsing rejects repeated names, account switches and invalid later pages', () => {
  const first = Array.from({ length: 100 }, (_, index) => repository(`app-${index}`))

  for (const last of [[repository('APP-0')], [{ name: 'invalid' }]]) {
    const replies = [owner, first, last, owner]
    assert.throws(() => repositories(() => replies.shift()))
  }

  for (const changed of [
    { ...owner, login: 'other' },
    { ...owner, id: 456 },
  ]) {
    const replies = [owner, first, [], changed]
    assert.throws(() => repositories(() => replies.shift()), /account changed/)
  }
})

test('a failed command can be repaired, but incomplete runs and host tools cannot report success', () => {
  const tool = { type: 'tool_execution_end', toolName: 'workspace', isError: false }

  const reply = {
    type: 'message_end',
    message: {
      role: 'assistant',
      provider: preview.provider,
      model: preview.model,
      stopReason: 'stop',
      content: [
        { type: 'thinking', thinking: 'private' },
        { type: 'text', text: 'Fixed.' },
      ],
    },
  }

  const done = { type: 'agent_settled', aborted: false }

  const stream = (...events: unknown[]) => events.map((event) => JSON.stringify(event)).join('\n')
  const summary = (output: string) => piSummary(output, preview)

  assert.deepEqual(
    summary(stream({ ...tool, isError: true }, tool, { type: 'turn_end' }, reply, done)),
    { summary: 'Fixed.', thinkingLevel: undefined }
  )

  const actual = { ...reply, message: { ...reply.message, thinkingLevel: 'low' } }

  assert.deepEqual(summary(stream(tool, actual, done)), { summary: 'Fixed.', thinkingLevel: 'low' })

  assert.throws(() => summary(stream({ ...tool, isError: true }, reply, done)))
  assert.throws(() => summary(stream(tool, { ...tool, isError: 'false' }, reply, done)))

  for (const change of [
    { provider: 'other' },
    { model: 'other' },
    { stopReason: 'length' },
    { thinkingLevel: 'private' },
    { content: [{ type: 'text', text: 1 }] },
  ]) {
    const last = { ...reply, message: { ...reply.message, ...change } }
    assert.throws(() => summary(stream(tool, reply, last, done)))
  }

  assert.throws(() => summary(stream(reply, done)))
  assert.throws(() => summary(stream(tool, reply)))
  assert.throws(() => summary(stream(tool, reply, { ...done, aborted: true })))
  assert.throws(() => summary(stream({ ...tool, toolName: 'bash' }, reply, done)))
})

test('failed validation keeps the diff, and summaries never infer success from text or a lone status', () => {
  using folder = mkdtempDisposableSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  const profile = folder.path
  mkdirSync(join(profile, 'reports'))
  const failed: Validation = {
    status: 'failed',
    baseSHA: 'a'.repeat(40),
    manager: 'npm',
    install: 'passed',
    checks: [{ name: 'test', status: 'failed' }],
    reason: 'Check failed.',
  }
  const saved = saveReport(
    { ...preview, profile, runMode: 'reportOnly' },
    'preview',
    'Changes proposed',
    'Pi: all passed',
    '+new',
    failed
  )

  assert.deepEqual(history(profile), [saved])
  assert.equal(saved.runMode, 'reportOnly')
  assert.equal(saved.validationStatus, 'failed')
  assert.deepEqual(details(profile, saved.id), {
    report: saved,
    markdown: 'Pi: all passed',
    diff: '+new',
    validation: failed,
  })

  const path = join(profile, 'reports', `preview-${saved.id}`, 'report.json')
  writeFileSync(path, JSON.stringify({ ...saved, validationStatus: 'passed' }))
  assert.equal(history(profile)[0]?.validationStatus, undefined)
})

test('all validation results require distinct script names', () => {
  const check = { name: 'test', status: 'passed' }

  for (const status of ['failed', 'notValidated', 'passed']) {
    const result = {
      baseSHA: 'a'.repeat(40),
      status,
      manager: 'npm',
      install: 'passed',
      checks: [check, check],
      reason: status === 'passed' ? undefined : 'A check failed.',
    }

    assert(!validation.safeParse(result).success)
  }
})

test('details preserve older check names and verify the exact passing patch', () => {
  using folder = mkdtempDisposableSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  const profile = folder.path
  mkdirSync(join(profile, 'reports'))
  const passed: Validation = {
    baseSHA: 'a'.repeat(40),
    status: 'passed',
    manager: 'npm',
    install: 'passed',
    checks: [{ name: 'test:unit', status: 'passed' }],
  }
  const saved = saveReport(
    { ...preview, profile },
    'preview',
    'Changes proposed',
    'Checks passed.',
    '+new\n',
    passed
  )
  const root = join(profile, 'reports', `preview-${saved.id}`)

  assert.deepEqual(details(profile, saved.id).validation, passed)
  writeFileSync(join(root, 'change.diff'), '+old\n')

  assert.deepEqual(history(profile), [saved])
  assert.throws(() => details(profile, saved.id), /diff differs from the validated patch/)

  writeFileSync(join(root, 'report.json'), JSON.stringify({ ...saved, validation: passed }))
  assert.equal(history(profile)[0]?.validationStatus, undefined)
  assert.equal(details(profile, saved.id).validation, undefined)
})

test('only current, undismissed reviews can be delivered to their allowed destinations', () => {
  using folder = mkdtempDisposableSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  const profile = folder.path
  mkdirSync(join(profile, 'reports'))
  const { project, owner, repo, preset } = preview
  const projects = [{ id: project, repository: repo, preset, path: '/example' }]
  const settings = join(profile, 'Upkeep.json')
  writeFileSync(settings, JSON.stringify({ format: 'Upkeep-1', projects }))

  const passed: Validation = {
    baseSHA: 'a'.repeat(40),
    status: 'passed',
    manager: 'npm',
    install: 'passed',
    checks: [{ name: 'test', status: 'passed' }],
  }
  const save = (runMode: Preview['runMode']) =>
    saveReport(
      { ...preview, profile, runMode },
      'preview',
      'Changes proposed',
      'Report',
      '+new',
      passed
    )
  const { id } = save('pullRequest')
  const reportOnly = save('reportOnly')
  const review = {
    action: 'prepareReview' as const,
    destination: 'pullRequest' as const,
    profile,
    project,
    owner,
    repo,
    id,
    baseSHA: passed.baseSHA,
    patchSHA256: details(profile, id).patchSHA256!,
  }

  assert.equal(currentReview(review).diff, '+new')
  assert.throws(() => currentReview({ ...review, destination: 'local' }))
  assert.throws(() => currentReview({ ...review, id: reportOnly.id }))
  assert.throws(() => currentReview({ ...review, patchSHA256: '0'.repeat(64) }))
  assert(!request.safeParse({ ...review, action: 'confirmReview' }).success)

  writeFileSync(
    settings,
    JSON.stringify({ format: 'Upkeep-1', projects, dismissedReviewIDs: [id] })
  )
  assert.throws(() => currentReview(review))
  writeFileSync(settings, JSON.stringify({ format: 'Upkeep-1', projects }))

  const delivery = join(currentReview(review).folder, 'delivery.json')
  writeFileSync(delivery, '{')
  assert.equal(details(profile, id).report.delivery?.state, 'pending')
  assert.throws(() => currentReview(review))
  assert(unresolvedWrite({ ...preview, profile }))
  assert(!unresolvedWrite({ ...preview, profile, repo: 'different' }))

  const failed = { state: 'failed', message: 'Check GitHub.' }
  writeFileSync(delivery, JSON.stringify({ ...failed, beforeWrite: true }))
  assert(!unresolvedWrite({ ...preview, profile }))
  writeFileSync(delivery, JSON.stringify(failed))
  assert(unresolvedWrite({ ...preview, profile }))
  writeFileSync(
    settings,
    JSON.stringify({ format: 'Upkeep-1', projects, dismissedReviewIDs: [id] })
  )
  assert(!unresolvedWrite({ ...preview, profile }))
})

test('reports stay in the selected profile and old proposals have no approval controls', (t) => {
  const profile = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  t.after(() => rmSync(profile, { recursive: true, force: true }))

  const root = join(profile, 'reports')
  mkdirSync(root, { mode: 0o700 })

  const target = { ...preview, profile }
  const project = { id: target.project, repository: target.repo, preset: target.preset }

  writeFileSync(
    join(profile, 'Upkeep.json'),
    JSON.stringify({ format: 'Upkeep-1', projects: [project] })
  )

  checkProject(target)
  checkProject({ ...target, runMode: 'reportOnly' })
  assert.throws(() => checkProject({ ...target, repo: 'changed' }))
  assert.throws(() => checkProject({ ...target, preset: 'monorepo' }))

  const saved = saveReport(target, 'preview', 'Update', 'Changed.', '+new')

  const id = 'b'.repeat(64)
  const folder = join(root, `maintenance-${id}`)
  mkdirSync(folder)

  writeFileSync(
    join(folder, 'report.json'),
    JSON.stringify({ ...saved, date: 1, id, outcome: 'review', grant: 'old', hash: 'old' })
  )

  symlinkSync(join(profile, 'Upkeep.json'), join(folder, 'report.md'))

  assert.deepEqual(history(profile), [saved, { ...saved, date: 1, id, outcome: 'archived' }])

  assert.deepEqual(details(profile, saved.id), {
    report: saved,
    markdown: 'Changed.',
    diff: '+new',
  })

  assert.throws(() => details(profile, id))
})

test('history limits each project separately and keeps older dashboard results', (t) => {
  const profile = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  t.after(() => rmSync(profile, { recursive: true, force: true }))

  const root = join(profile, 'reports')
  mkdirSync(root)
  const projects = [
    { id: 'store', repository: 'shop' },
    { id: 'site', repository: 'web' },
    { id: 'local', repository: null, preset: null },
  ]
  writeFileSync(join(profile, 'Upkeep.json'), JSON.stringify({ format: 'Upkeep-1', projects }))

  const add = (
    date: number,
    project: string,
    repo: string,
    summary = 'Changes proposed',
    runMode?: Preview['runMode']
  ) => {
    const id = date.toString(16).padStart(64, '0')
    const folder = join(root, `preview-${id}`)
    const outcome = summary === 'Preview failed' ? 'blocked' : 'preview'
    const entry = {
      id,
      date,
      project,
      repo,
      owner: 'example',
      outcome,
      summary,
      ...(runMode && { runMode }),
    }
    mkdirSync(folder)
    writeFileSync(join(folder, 'report.json'), JSON.stringify(entry))

    return entry
  }

  add(1, 'store', 'shop')
  const proposal = add(2, 'store', 'shop')
  add(3, 'store', 'shop', 'Preview failed')
  const failure = add(4, 'store', 'shop', 'Preview failed')
  add(5, 'store', 'other')
  add(6, 'site', 'web')
  add(7, 'site', 'web', 'No changes made')
  add(8, 'removed', 'shop')
  add(9, 'store', 'shop', 'No changes made', 'reportOnly')
  add(10, 'store', 'shop', 'Preview failed', 'reportOnly')
  const siteReport = add(11, 'site', 'web', 'Changes proposed', 'reportOnly')
  const siteFailure = add(12, 'site', 'web', 'Preview failed', 'reportOnly')
  const recent = Array.from({ length: 50 }, (_, index) =>
    add(100 - index, 'store', 'shop', 'Changes proposed', 'reportOnly')
  )

  assert.deepEqual(history(profile), [...recent, siteFailure, failure, proposal])
  assert.deepEqual(history(profile, 'store'), [...recent, failure, proposal])
  assert.deepEqual(history(profile, 'site').slice(0, 2), [siteFailure, siteReport])
  assert.deepEqual(history(profile, 'local'), [])

  const clean = add(101, 'store', 'shop', 'No changes made', 'manualReview')
  assert.deepEqual(history(profile, 'store'), [clean, ...recent.slice(0, 49)])
})

test('only details require an expected diff, including previews saved without a flag', (t) => {
  const profile = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  t.after(() => rmSync(profile, { recursive: true, force: true }))

  mkdirSync(join(profile, 'reports'), { mode: 0o700 })

  const target = { ...preview, profile }
  const saved = saveReport(target, 'preview', 'Update', 'Changed.', '+new')

  const folder = join(profile, 'reports', `preview-${saved.id}`)
  rmSync(join(folder, 'change.diff'))

  assert.deepEqual(history(profile), [saved])
  assert.throws(() => details(profile, saved.id), /changes .* unavailable/)

  writeFileSync(
    join(folder, 'report.json'),
    JSON.stringify({ ...saved, summary: 'Changes proposed' })
  )

  assert.throws(() => details(profile, saved.id), /changes .* unavailable/)

  const unchanged = saveReport(target, 'preview', 'No changes found', 'Up to date.', '')
  assert.equal(details(profile, unchanged.id).diff, undefined)

  const blocked = saveReport(target, 'blocked', 'Run failed', 'Check your sign-in.')

  writeFileSync(join(profile, 'reports', `preview-${blocked.id}`, 'change.diff'), '+partial')
  const failure = details(profile, blocked.id)
  assert.equal(failure.diff, undefined)
  assert.equal(failure.report.runMode, 'manualReview')
})

test('history and details choose the same readable summary for colliding IDs', (t) => {
  const profile = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-test-'))
  t.after(() => rmSync(profile, { recursive: true, force: true }))

  const root = join(profile, 'reports')
  mkdirSync(root, { mode: 0o700 })

  const saved = saveReport({ ...preview, profile }, 'preview', 'Update', 'Current.')

  const archive = join(root, `maintenance-${saved.id}`)
  const older = { ...saved, summary: 'Earlier report', outcome: 'current' }

  mkdirSync(archive)
  writeFileSync(join(archive, 'report.json'), JSON.stringify(older))
  writeFileSync(join(archive, 'report.md'), 'Earlier.')

  assert.deepEqual(history(profile), [saved])
  assert.equal(details(profile, saved.id).markdown, 'Current.')

  const folder = join(root, `preview-${saved.id}`)
  writeFileSync(join(folder, 'report.json'), JSON.stringify({ ...saved, id: 'd'.repeat(64) }))

  const archived = { ...older, outcome: 'archived' }
  assert.deepEqual(history(profile), [archived])

  assert.deepEqual(details(profile, saved.id), {
    report: archived,
    markdown: 'Earlier.',
    diff: undefined,
  })
})

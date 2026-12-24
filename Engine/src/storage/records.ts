import { randomBytes } from 'node:crypto'
import {
  accessSync,
  closeSync,
  constants,
  fstatSync,
  fsyncSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readFileSync,
  realpathSync,
  renameSync,
  writeFileSync,
} from 'node:fs'
import { dirname, join } from 'node:path'

import { preferences, repository } from '../maintenance/policy.ts'
import { resetSchedule } from '../scheduling/utils/schedule.ts'
import { check, digest, object, uniqueRecord } from '../utils/core.ts'
import { requireSafe, ServiceError } from '../utils/errors.ts'

import type { Entry, Evidence, Pending, State, Summary } from './types/records.ts'
import type { Command, Selection } from './types/requests.ts'
import { parseCommand, scheduleSchema } from './utils/parseRequest.ts'
import { hash, pathName, id } from './utils/validation.ts'

export const token = () => {
  return randomBytes(32).toString('hex')
}

export const emptyState = (): State => {
  return {
    schedule: { frequency: 'quarterly', hour: 18, minute: 0 },
    trials: [],
    grants: [],
    reports: [],
  }
}

export const close = (entry: Entry, outcome: 'blocked' | 'skipped', summary: string) => {
  entry.report.outcome = outcome
  entry.report.summary = summary
  delete entry.report.hash
  delete entry.report.grant
  delete entry.pending
}

export const directory = (path: string, privateOnly = true) => {
  const stat = lstatSync(path)
  requireSafe(
    stat.isDirectory() &&
      realpathSync(path) === path &&
      stat.uid === process.getuid?.() &&
      (stat.mode & (privateOnly ? 0o077 : 0o022)) === 0,
    'Use a private local folder without links or shared write access.'
  )

  return `${stat.dev}:${stat.ino}:${stat.mode}`
}

export const revoked = (root: string, grant: string) => {
  directory(root)

  return lstatSync(join(root, `revoked-${hash(grant)}`), { throwIfNoEntry: false }) !== undefined
}

export const removeRevoked = (state: State, isRevoked: (grant: string) => boolean) => {
  const removed = new Set(
    state.grants.filter((item) => isRevoked(item.grant)).map((item) => item.grant)
  )

  if (!removed.size) {
    return false
  }

  state.grants = state.grants.filter((item) => !removed.has(item.grant))

  for (const entry of state.reports) {
    if (entry.pending && entry.report.grant && removed.has(entry.report.grant)) {
      close(entry, 'skipped', 'Maintenance was disabled. This proposal cannot publish.')
    }
  }

  return true
}

export const file = (path: string, limit: number, privateOnly = true) => {
  const descriptor = openSync(
    path,
    constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK
  )

  try {
    const stat = fstatSync(descriptor)
    check(
      stat.isFile() &&
        stat.nlink === 1 &&
        stat.uid === process.getuid?.() &&
        (stat.mode & (privateOnly ? 0o077 : 0o022)) === 0 &&
        stat.size <= limit &&
        realpathSync(path) === path,
      'Unsafe file'
    )

    return new TextDecoder('utf-8', { fatal: true }).decode(readFileSync(descriptor))
  } finally {
    closeSync(descriptor)
  }
}

export const binding = (selection: Selection) => {
  const { profile, project, repo, preset } = selection

  try {
    const directoryID = directory(profile, false)
    const settings = join(profile, 'Upkeep.json')
    const text = file(settings, 8_388_608, false)
    const guidance = preferences(text)({ id: repo, preset })
    const { projects } = uniqueRecord(text)
    check(Array.isArray(projects), 'Missing projects')
    const rows = projects.map(object)
    const ids = rows.map((row) => id(row.id))
    const row = rows.find((item) => item.id === project)
    check(
      new Set(ids).size === rows.length && row?.repository === repo && row.preset === preset,
      'Project changed'
    )
    const reports = join(profile, 'reports')
    const reportsID = directory(reports, false)
    accessSync(reports, constants.W_OK | constants.X_OK)

    return {
      folder: `${directoryID}:${reportsID}:${lstatSync(settings).mode}`,
      guidance,
      saved: digest(text),
      guidanceHash: digest(JSON.stringify(guidance ?? null)),
    }
  } catch {
    throw new ServiceError(
      'Check the saved project, project type and permissions for the profile and its reports folder.'
    )
  }
}

const syncDirectory = (path: string) => {
  const fd = openSync(path, constants.O_DIRECTORY | constants.O_RDONLY | constants.O_NOFOLLOW)

  try {
    fsyncSync(fd)
  } finally {
    closeSync(fd)
  }
}

const write = (path: string, text: string) => {
  writeFileSync(path, text, { flag: 'wx', mode: 0o600, flush: true })
}

export const saveState = (root: string, state: State) => {
  directory(root)
  const data = JSON.stringify(state)
  const text = JSON.stringify({ version: 2, checksum: digest(data), state })
  check(Buffer.byteLength(text) <= 32 * 1024 * 1024, 'Service state too large')
  const tmp = join(root, token())
  write(tmp, text)
  renameSync(tmp, join(root, 'state.json'))
  syncDirectory(root)
}

export const openRoot = (root: string, create: boolean) => {
  directory(dirname(root), false)

  if (!lstatSync(root, { throwIfNoEntry: false })) {
    if (!create) {
      return false
    }

    const tmp = mkdtempSync(`${root}-`)
    saveState(tmp, emptyState())
    renameSync(tmp, root)
    syncDirectory(dirname(root))
  }

  directory(root)

  return true
}

export const loadState = (root: string, locked = false, action?: Command['action']): State => {
  directory(root)
  const { version, checksum, state } = uniqueRecord(
    file(join(root, 'state.json'), 32 * 1024 * 1024)
  )
  check(
    (version === 1 || version === 2) && checksum === digest(JSON.stringify(state)),
    'Invalid service data'
  )
  const { trials, grants, reports, job, schedule: savedSchedule } = object(state)
  check(version !== 1 || savedSchedule === undefined, 'Invalid saved schedule')
  const schedule = version === 1 ? emptyState().schedule : scheduleSchema.parse(savedSchedule)
  check(Array.isArray(trials) && Array.isArray(grants) && Array.isArray(reports), 'Invalid state')

  for (const row of [...trials, ...grants]) {
    const item = object(row)

    if (version === 1) {
      const { frequency, hour, minute, ...plan } = object(item.plan)
      scheduleSchema.parse({ frequency, hour, minute })
      item.plan = plan
    }

    const command = parseCommand(JSON.stringify({ ...object(item.plan), action: 'trial' }))
    check(
      command.action === 'trial' &&
        JSON.stringify(command.plan) === JSON.stringify(item.plan) &&
        typeof item.folder === 'string' &&
        typeof item.minimumFiles === 'number' &&
        Number.isSafeInteger(item.minimumFiles) &&
        item.minimumFiles >= 0 &&
        typeof item.minimumTests === 'number' &&
        Number.isSafeInteger(item.minimumTests) &&
        item.minimumTests >= 0 &&
        (command.plan.policy === 'reports' || (item.minimumFiles > 0 && item.minimumTests > 0)),
      'Invalid plan'
    )
    hash(item.code)
    hash(item.checks)
    hash(item.pin)
  }

  for (const row of grants) {
    hash(row.grant)

    if (row.recovery !== undefined) {
      hash(row.recovery)
      check(
        row.interrupted &&
          reports.some(
            (entry) =>
              entry.report.id === row.recovery &&
              entry.report.outcome === 'blocked' &&
              entry.profile === row.plan.profile
          ),
        'Invalid recovery report'
      )
    }

    if (row.blocked !== undefined) {
      hash(row.blocked)
      check(
        reports.some(
          (entry) =>
            entry.report.id === row.blocked &&
            entry.profile === row.plan.profile &&
            entry.report.project === row.plan.project &&
            entry.report.outcome === 'blocked'
        ),
        'Invalid blocked report'
      )
    }

    check(
      Number.isSafeInteger(row.last) &&
        row.last > 0 &&
        (row.period === undefined || (Number.isSafeInteger(row.period) && row.period > 0)) &&
        (row.running === undefined || row.running === true) &&
        (row.interrupted === undefined || row.interrupted === true) &&
        (row.problem === undefined || typeof row.problem === 'string'),
      'Invalid activation'
    )
  }

  for (const row of trials) {
    hash(row.trial)
    hash(row.saved)
    hash(row.remote)
    check(
      row.workflow === undefined ||
        (typeof row.workflow === 'string' && /^[\w-]+\.ya?ml$/.test(row.workflow)),
      'Invalid workflow'
    )
    check(Number.isSafeInteger(row.expires) && /^[a-f0-9]{40}$/.test(row.base), 'Invalid trial')
  }

  for (const entry of reports) {
    pathName(entry.profile)
    hash(entry.files)
    hash(entry.report.id)
    id(entry.report.project)
    repository(entry.report.repo)
    check(
      typeof entry.report.owner === 'string' &&
        /^[a-z0-9][a-z0-9-]{0,38}$/i.test(entry.report.owner) &&
        Number.isSafeInteger(entry.report.date) &&
        typeof entry.report.summary === 'string' &&
        ['updated', 'review', 'blocked', 'current', 'skipped', 'preview', 'reported'].includes(
          entry.report.outcome
        ) &&
        typeof entry.hasDiff === 'boolean' &&
        Boolean(entry.pending) === (entry.report.outcome === 'review'),
      'Invalid record'
    )

    if (entry.pending) {
      hash(entry.report.hash)
      hash(entry.report.grant)
      hash(entry.pending.guidance)
      check(entry.hasDiff && /^[a-f0-9]{40}$/.test(entry.pending.base), 'Invalid review')
    }
  }

  const loaded: State = { schedule, trials, grants, reports }

  if (version === 1) {
    resetSchedule(loaded, schedule, Date.now())
  }

  if (job !== undefined) {
    const receipt = object(job)
    const app = pathName(receipt.app)
    check(app.endsWith('.app'), 'Invalid job path')
    loaded.job = {
      app,
      scripts: hash(receipt.scripts),
      node: pathName(receipt.node),
      nodeHash: hash(receipt.nodeHash),
    }
  }

  const removed = removeRevoked(loaded, (grant) => revoked(root, grant))

  if (locked && version === 1 && loaded.grants.length) {
    requireSafe(
      action === 'disable',
      'Disable the old automations in each profile before using the shared schedule. Then run new trials.'
    )
  } else if (locked && (removed || version === 1)) {
    saveState(root, loaded)
  }

  return loaded
}

export const record = (
  selection: Selection,
  date: number,
  outcome: Summary['outcome'],
  summary: string,
  evidence: Evidence,
  review?: Pending & { grant: string; hash: string }
): Entry => {
  const { profile, owner, repo, project } = selection
  const { diff, ...details } = evidence
  const report: Summary = { id: token(), owner, repo, project, date, outcome, summary }
  check((outcome === 'review') === Boolean(review), 'Missing review')

  if (review) {
    check(diff && review.base === evidence.base, 'Missing diff')
    report.grant = review.grant
    report.hash = review.hash
  }

  const json = JSON.stringify({ ...report, ...details }, null, 2) + '\n'
  const markdown =
    [
      `# ${owner}/${repo} · main`,
      summary,
      ...(details.base ? [`Base: ${details.base}`] : []),
      ...(details.sha ? [`Commit: ${details.sha}`] : []),
      ...(review ? [`Change: ${review.hash}`] : []),
      ...[
        ['Changes', details.changes],
        ['Checks', details.checks],
        ['Reasons', details.reasons],
      ].flatMap(([title, lines]) =>
        Array.isArray(lines) && lines.length
          ? [`## ${title}`, lines.map((line) => `- ${line}`).join('\n')]
          : []
      ),
      '## Next step',
      details.next,
    ].join('\n\n') + '\n'
  check(
    Buffer.byteLength(diff ?? '') <= 3_000_000 &&
      Buffer.byteLength(json) <= 512_000 &&
      Buffer.byteLength(markdown) <= 512_000 &&
      Buffer.byteLength(JSON.stringify({ report, markdown, diff })) < 8_000_000,
    'Report too large'
  )
  const reports = join(profile, 'reports')
  directory(profile, false)
  directory(reports, false)
  const folder = join(reports, `maintenance-${report.id}`)
  mkdirSync(folder, { mode: 0o700 })
  directory(folder)
  write(join(folder, 'report.json'), json)
  write(join(folder, 'report.md'), markdown)

  if (diff) {
    write(join(folder, 'change.diff'), diff)
  }

  syncDirectory(folder)
  syncDirectory(reports)

  return {
    profile,
    report,
    hasDiff: Boolean(diff),
    files: digest(JSON.stringify([json, markdown, diff])),
    pending: review && { base: review.base, guidance: review.guidance, family: review.family },
  }
}

export const details = (entry: Entry) => {
  const { profile, report } = entry
  const folder = join(profile, 'reports', `maintenance-${hash(report.id)}`)
  directory(folder)
  const json = file(join(folder, 'report.json'), 512_000)
  const markdown = file(join(folder, 'report.md'), 512_000)
  const diff = entry.hasDiff ? file(join(folder, 'change.diff'), 3_000_000) : undefined
  requireSafe(
    entry.files === digest(JSON.stringify([json, markdown, diff])),
    'The saved report changed. Do not approve it.'
  )

  return {
    report,
    markdown:
      report.outcome === 'skipped' ||
      (report.outcome === 'blocked' && entry.hasDiff && uniqueRecord(json).outcome === 'review')
        ? `${report.summary}\n\nOriginal report (closed):\n\n${markdown}`
        : markdown,
    diff,
  }
}

import { hash, randomBytes } from 'node:crypto'
import {
  accessSync,
  constants,
  lstatSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  realpathSync,
  writeFileSync,
} from 'node:fs'
import { join } from 'node:path'
import { isDeepStrictEqual } from 'node:util'

import { z } from 'zod'

import {
  approvalFiles,
  delivery,
  pullRequestTarget,
  report,
  runMode,
  validation,
  type Delivery,
  type Preview,
  type Report,
  type Review,
  type Validation,
} from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'

const profileFile = z.object({
  format: z.literal('Upkeep-1'),
  defaultRunMode: runMode.nullish(),
  dismissedReviewIDs: z.array(z.string()).nullish(),
  projects: z.array(
    z.object({
      id: z.string(),
      repository: z.string().nullish(),
      preset: z.string().nullish(),
      path: z.string().nullish(),
      runMode: runMode.nullish(),
    })
  ),
})

export const readReportFile = (path: string, limit: number) => {
  const stat = lstatSync(path)

  if (!stat.isFile() || stat.nlink !== 1 || stat.size > limit || realpathSync(path) !== path) {
    throw new PreviewError('Check the profile and report files.')
  }

  return readFileSync(path)
}

const reports = (profile: string) => {
  const folder = join(profile, 'reports')

  if (!lstatSync(folder).isDirectory() || realpathSync(folder) !== folder) {
    throw new PreviewError('Check that reports is a folder, not a link.')
  }

  return folder
}

const readProfile = (profile: string) =>
  profileFile.parse(JSON.parse(readReportFile(join(profile, 'Upkeep.json'), 8_388_608).toString()))

export const checkApproval = (
  profile: string,
  target: z.infer<typeof pullRequestTarget>,
  mode: Preview['runMode']
) => {
  if (mode === 'manualReview' || mode === 'reportOnly') {
    throw new PreviewError('This run cannot publish automatically.')
  }

  const path = join(profile, '..', approvalFiles[mode])

  try {
    const saved = JSON.parse(readReportFile(path, 1_048_576).toString())
    const approvals = z.array(pullRequestTarget).parse(saved)

    if (
      approvals.some(
        (item) =>
          item.owner === target.owner &&
          item.repo === target.repo &&
          item.ownerID === target.ownerID &&
          item.repositoryID === target.repositoryID
      )
    ) {
      return
    }
  } catch {
    throw new PreviewError('Could not read publishing approvals on this Mac.')
  }

  throw new PreviewError('Approve this publishing mode for the repository on this Mac.')
}

export const checkProject = ({
  profile,
  project,
  repo,
  preset,
  scheduledTarget,
  runMode,
}: Preview) => {
  const folder = reports(profile)

  try {
    accessSync(folder, constants.W_OK | constants.X_OK)
  } catch {
    throw new PreviewError('Upkeep needs write access to the reports folder.')
  }

  const { projects, defaultRunMode } = readProfile(profile)
  const selected = projects.find((item) => item.id === project)

  if (
    selected?.repository !== repo ||
    selected.preset !== preset ||
    (scheduledTarget && (selected.runMode ?? defaultRunMode ?? 'manualReview') !== runMode)
  ) {
    throw new PreviewError('The project changed. Open it again before starting a run.')
  }
}

const savedReport = report.omit({ validationStatus: true, delivery: true }).extend({
  hasDiff: z.boolean().optional(),
  patchSHA256: z.hash('sha256').optional().catch(undefined),
})

const readDelivery = (folder: string) => {
  const path = join(folder, 'delivery.json')

  try {
    if (!lstatSync(path, { throwIfNoEntry: false })) {
      return undefined
    }

    return delivery.parse(JSON.parse(readReportFile(path, 16_384).toString()))
  } catch {
    return {
      state: 'pending' as const,
      message: 'Check the destination. Upkeep could not read the result.',
    }
  }
}

const summary = (root: string, id: string) => {
  for (const prefix of ['preview', 'maintenance']) {
    const folder = join(root, `${prefix}-${id}`)

    try {
      const saved = JSON.parse(readReportFile(join(folder, 'report.json'), 512_000).toString())

      const archived = prefix === 'maintenance'

      const { hasDiff, patchSHA256, ...data } = savedReport.parse(
        archived ? { ...saved, outcome: 'archived' } : saved
      )

      if (data.id !== id || (!archived && data.outcome === 'archived')) {
        continue
      }

      const expectsDiff = archived
        ? saved.outcome === 'review' || saved.outcome === 'updated'
        : (hasDiff ?? (data.outcome === 'preview' && data.summary === 'Changes proposed'))

      const entry: Report = data
      let result: Validation | undefined

      if (expectsDiff && entry.outcome === 'preview' && entry.summary === 'Changes proposed') {
        result = validation.safeParse(saved.validation).data

        if (result?.status === 'passed' && !patchSHA256) {
          result = undefined
        }

        if (result) {
          entry.validationStatus = result.status
        }

        const outcome = entry.runMode === 'reportOnly' ? undefined : readDelivery(folder)

        if (outcome) {
          entry.delivery = outcome
        }
      }

      return { folder, report: entry, expectsDiff, result, patchSHA256 }
    } catch {
      // An unreadable preview must not hide an archived report with the same ID.
      continue
    }
  }
}

const allReports = (profile: string, project?: string) => {
  const root = reports(profile)

  const entries: Report[] = []
  const seen = new Set<string>()

  for (const name of readdirSync(root)) {
    const id = name.match(/^(?:preview|maintenance)-([a-f0-9]{64})$/)?.[1]

    if (!id || seen.has(id)) {
      continue
    }

    seen.add(id)

    const entry = summary(root, id)

    if (entry && (project === undefined || entry.report.project === project)) {
      entries.push(entry.report)
    }
  }

  return entries.sort((a, b) => b.date - a.date)
}

export const unresolvedWrite = ({ profile, owner, repo }: Preview) => {
  const { dismissedReviewIDs } = readProfile(profile)

  return allReports(profile).some((entry) => {
    if (entry.owner !== owner || entry.repo !== repo || dismissedReviewIDs?.includes(entry.id)) {
      return false
    }

    const result = entry.delivery

    return (
      result?.state === 'pending' ||
      (result?.state === 'failed' && !result.number && !result.beforeWrite)
    )
  })
}

export const history = (profile: string, project?: string) => {
  const entries = allReports(profile, project)

  if (entries.length <= 50) {
    return entries
  }

  const { projects } = readProfile(profile)
  const linked = new Map(projects.map(({ id, repository }) => [id, repository]))
  const recent = new Set<string>()
  const completed = new Set<string>()
  const failures = new Map<string, string>()
  const retained = new Set<string>()

  for (const entry of entries) {
    if (entry.outcome === 'archived' || linked.get(entry.project) !== entry.repo) {
      continue
    }

    if (entry.runMode === 'reportOnly') {
      if (project === undefined && !recent.has(entry.project)) {
        recent.add(entry.project)
        retained.add(entry.id)
      }

      continue
    }

    if (completed.has(entry.project)) {
      continue
    }

    if (entry.outcome === 'blocked') {
      if (!failures.has(entry.project)) {
        failures.set(entry.project, entry.id)
      }

      continue
    }

    completed.add(entry.project)

    if (
      entry.summary === 'Changes proposed' &&
      !['applied', 'opened', 'merged'].includes(entry.delivery?.state ?? '')
    ) {
      retained.add(entry.id)
      const failure = failures.get(entry.project)

      if (failure) {
        retained.add(failure)
      }
    }
  }

  return entries.filter((entry, index) => index < 50 || retained.has(entry.id))
}

export const details = (
  profile: string,
  id: string
): {
  report: Report
  markdown: string
  diff?: string | undefined
  validation?: Validation
  patchSHA256?: string | undefined
} => {
  const entry = summary(reports(profile), id)

  if (!entry) {
    throw new PreviewError('The saved report is unavailable.')
  }

  const { folder, report, expectsDiff } = entry

  const markdown = readReportFile(join(folder, 'report.md'), 512_000).toString()

  if (report.outcome === 'blocked') {
    return { report, markdown }
  }

  const patch = join(folder, 'change.diff')
  let bytes: Buffer | undefined

  try {
    if (expectsDiff || lstatSync(patch, { throwIfNoEntry: false })) {
      bytes = readReportFile(patch, 4_194_304)
    }
  } catch {
    throw new PreviewError(
      'The changes for this report are unavailable. Check change.diff in the reports folder.'
    )
  }

  if (
    entry.result?.status === 'passed' &&
    (!bytes || hash('sha256', bytes) !== entry.patchSHA256)
  ) {
    throw new PreviewError('The saved diff differs from the validated patch. Start a new run.')
  }

  const diff = bytes?.toString()

  if (diff !== undefined && !diff.trim()) {
    throw new PreviewError('The saved diff is empty.')
  }

  return {
    report,
    markdown,
    diff,
    ...(entry.result && { validation: entry.result }),
    ...(entry.patchSHA256 && { patchSHA256: entry.patchSHA256 }),
  }
}

export const currentReview = (request: Review, automatic?: Preview, reservation?: Delivery) => {
  const { profile, project, repo, owner, id, destination } = request
  const settings = readProfile(profile)
  const selected = settings.projects.find((item) => item.id === project)
  const latest = history(profile, project).find(
    (entry) => entry.repo === repo && entry.runMode !== 'reportOnly' && entry.outcome === 'preview'
  )

  if (
    selected?.repository !== repo ||
    !selected.preset ||
    !['react', 'expo', 'node', 'monorepo'].includes(selected.preset) ||
    latest?.id !== id ||
    latest.owner !== owner ||
    !isDeepStrictEqual(latest.delivery, reservation) ||
    settings.dismissedReviewIDs?.includes(id) ||
    (automatic ? latest.runMode !== automatic.runMode : latest.runMode === 'mergePullRequest') ||
    (latest.runMode === 'pullRequest' && destination !== 'pullRequest')
  ) {
    throw new PreviewError('This review is no longer available. Refresh and check the project.')
  }

  const { report: saved, validation: result, diff, patchSHA256 } = details(profile, id)

  if (
    !diff ||
    !isDeepStrictEqual(saved.delivery, reservation) ||
    saved.validationStatus !== 'passed' ||
    result?.baseSHA !== request.baseSHA ||
    patchSHA256 !== request.patchSHA256
  ) {
    throw new PreviewError('The patch must match a passing validation. Start a new run.')
  }

  const folder = join(reports(profile), `preview-${id}`)
  const checkout = destination === 'local' ? selected.path : undefined

  if (destination === 'local' && !checkout) {
    throw new PreviewError('Link a local folder before applying changes.')
  }

  return { folder, checkout, diff }
}

export const saveReport = (
  { profile, project, owner, repo, runMode }: Preview,
  outcome: 'preview' | 'blocked',
  title: string,
  markdown: string,
  diff?: string,
  result?: Validation
) => {
  const id = randomBytes(32).toString('hex')

  const entry = report.parse({
    id,
    project,
    owner,
    repo,
    date: Date.now(),
    outcome,
    runMode,
    summary: title,
    ...(result && { validationStatus: result.status }),
  })

  if (
    !markdown.trim() ||
    /[\u0000\p{Bidi_Control}]/u.test(markdown + (diff ?? '')) ||
    Buffer.byteLength(markdown) > 512_000 ||
    Buffer.byteLength(JSON.stringify({ report: entry, markdown, diff, validation: result })) >
      8_388_608
  ) {
    throw new PreviewError('The run output is too large or contains unsupported characters.')
  }

  const folder = join(reports(profile), `preview-${id}`)

  const write = (name: string, text: string) =>
    writeFileSync(join(folder, name), text, { flag: 'wx', mode: 0o600 })

  mkdirSync(folder, { mode: 0o700 })

  write('report.md', markdown)

  if (diff) {
    write('change.diff', diff)
  }

  const patchSHA256 = result?.status === 'passed' && diff ? hash('sha256', diff) : undefined
  const saved = { ...entry, hasDiff: Boolean(diff), validation: result, patchSHA256 }
  write('report.json', JSON.stringify(saved, null, 2) + '\n')

  return entry
}

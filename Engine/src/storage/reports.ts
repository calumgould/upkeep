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

import { z } from 'zod'

import {
  report,
  runMode,
  validation,
  type Preview,
  type Report,
  type Validation,
} from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'

const profileFile = z.object({
  format: z.literal('Upkeep-1'),
  projects: z.array(
    z.object({
      id: z.string(),
      repository: z.string().nullish(),
      preset: z.string().nullish(),
      runMode: runMode.nullish(),
    })
  ),
})

const read = (path: string, limit: number) => {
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
  profileFile.parse(JSON.parse(read(join(profile, 'Upkeep.json'), 8_388_608).toString()))

export const checkProject = ({ profile, project, repo, preset }: Preview) => {
  const folder = reports(profile)

  try {
    accessSync(folder, constants.W_OK | constants.X_OK)
  } catch {
    throw new PreviewError('Upkeep needs write access to the reports folder.')
  }

  const selected = readProfile(profile).projects.find((item) => item.id === project)

  if (selected?.repository !== repo || selected.preset !== preset) {
    throw new PreviewError('The project changed. Open it again before starting a run.')
  }
}

const savedReport = report.omit({ validationStatus: true }).extend({
  hasDiff: z.boolean().optional(),
  patchSHA256: z.hash('sha256').optional().catch(undefined),
})

const summary = (root: string, id: string) => {
  for (const prefix of ['preview', 'maintenance']) {
    const folder = join(root, `${prefix}-${id}`)

    try {
      const saved = JSON.parse(read(join(folder, 'report.json'), 512_000).toString())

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
      }

      return { folder, report: entry, expectsDiff, result, patchSHA256 }
    } catch {
      // An unreadable preview must not hide an archived report with the same ID.
      continue
    }
  }
}

export const history = (profile: string, project?: string) => {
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

  entries.sort((a, b) => b.date - a.date)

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

    if (entry.summary === 'Changes proposed') {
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
} => {
  const entry = summary(reports(profile), id)

  if (!entry) {
    throw new PreviewError('The saved report is unavailable.')
  }

  const { folder, report, expectsDiff } = entry

  const markdown = read(join(folder, 'report.md'), 512_000).toString()

  if (report.outcome === 'blocked') {
    return { report, markdown }
  }

  const patch = join(folder, 'change.diff')
  let bytes: Buffer | undefined

  try {
    if (expectsDiff || lstatSync(patch, { throwIfNoEntry: false })) {
      bytes = read(patch, 4_194_304)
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

  return { report, markdown, diff, ...(entry.result && { validation: entry.result }) }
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

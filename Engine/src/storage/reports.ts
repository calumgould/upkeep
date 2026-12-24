import { randomBytes } from 'node:crypto'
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

import { report, type Preview, type Report } from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'

const profileFile = z.object({
  format: z.literal('Upkeep-1'),
  projects: z.array(
    z.object({ id: z.string(), repository: z.string().nullish(), preset: z.string().nullish() })
  ),
})

const read = (path: string, limit: number) => {
  const stat = lstatSync(path)

  if (!stat.isFile() || stat.nlink !== 1 || stat.size > limit || realpathSync(path) !== path) {
    throw new PreviewError('Check the profile and report files.')
  }

  return readFileSync(path, 'utf8')
}

const reports = (profile: string) => {
  const folder = join(profile, 'reports')

  if (!lstatSync(folder).isDirectory() || realpathSync(folder) !== folder) {
    throw new PreviewError('Check that reports is a folder, not a link.')
  }

  return folder
}

const readProfile = (profile: string) =>
  profileFile.parse(JSON.parse(read(join(profile, 'Upkeep.json'), 8_388_608)))

export const checkProject = ({ profile, project, repo, preset }: Preview) => {
  const folder = reports(profile)

  try {
    accessSync(folder, constants.W_OK | constants.X_OK)
  } catch {
    throw new PreviewError('Upkeep needs write access to the reports folder.')
  }

  const selected = readProfile(profile).projects.find((item) => item.id === project)

  if (selected?.repository !== repo || selected.preset !== preset) {
    throw new PreviewError('The project changed. Open it again before starting a preview.')
  }
}

const savedReport = report.extend({ hasDiff: z.boolean().optional() })

const summary = (root: string, id: string) => {
  for (const prefix of ['preview', 'maintenance']) {
    const folder = join(root, `${prefix}-${id}`)

    try {
      const saved = JSON.parse(read(join(folder, 'report.json'), 512_000))

      const archived = prefix === 'maintenance'

      const { hasDiff, ...data } = savedReport.parse(
        archived ? { ...saved, outcome: 'archived' } : saved
      )

      if (data.id !== id || (!archived && data.outcome === 'archived')) {
        continue
      }

      const expectsDiff = archived
        ? saved.outcome === 'review' || saved.outcome === 'updated'
        : (hasDiff ?? (data.outcome === 'preview' && data.summary === 'Changes proposed'))

      return { folder, report: data, expectsDiff }
    } catch {
      // An unreadable preview must not hide an archived report with the same ID.
      continue
    }
  }
}

export const history = (profile: string) => {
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

    if (entry) {
      entries.push(entry.report)
    }
  }

  entries.sort((a, b) => b.date - a.date)

  if (entries.length <= 50) {
    return entries
  }

  const { projects } = readProfile(profile)
  const remaining = new Map(projects.map(({ id, repository }) => [id, repository]))
  const failures = new Map<string, string>()
  const reviews = new Set<string>()

  for (const entry of entries) {
    if (entry.outcome === 'archived' || remaining.get(entry.project) !== entry.repo) {
      continue
    }

    if (entry.outcome === 'blocked') {
      if (!failures.has(entry.project)) {
        failures.set(entry.project, entry.id)
      }

      continue
    }

    remaining.delete(entry.project)

    if (entry.summary === 'Changes proposed') {
      reviews.add(entry.id)
      const failure = failures.get(entry.project)

      if (failure) {
        reviews.add(failure)
      }
    }
  }

  return entries.filter((entry, index) => index < 50 || reviews.has(entry.id))
}

export const details = (profile: string, id: string) => {
  const entry = summary(reports(profile), id)

  if (!entry) {
    throw new PreviewError('The saved report is unavailable.')
  }

  const { folder, report, expectsDiff } = entry

  const markdown = read(join(folder, 'report.md'), 512_000)

  if (report.outcome === 'blocked') {
    return { report, markdown }
  }

  const patch = join(folder, 'change.diff')
  let diff: string | undefined

  try {
    if (expectsDiff || lstatSync(patch, { throwIfNoEntry: false })) {
      diff = read(patch, 4_194_304)
    }
  } catch {
    throw new PreviewError(
      'The changes for this report are unavailable. Check change.diff in the reports folder.'
    )
  }

  if (diff !== undefined && !diff.trim()) {
    throw new PreviewError('The saved diff is empty.')
  }

  return { report, markdown, diff }
}

export const saveReport = (
  { profile, project, owner, repo }: Preview,
  outcome: 'preview' | 'blocked',
  title: string,
  markdown: string,
  diff?: string
) => {
  const id = randomBytes(32).toString('hex')

  const entry = report.parse({
    id,
    project,
    owner,
    repo,
    date: Date.now(),
    outcome,
    summary: title,
  })

  if (
    !markdown.trim() ||
    /[\u0000\p{Bidi_Control}]/u.test(markdown + (diff ?? '')) ||
    Buffer.byteLength(markdown) > 512_000 ||
    Buffer.byteLength(JSON.stringify({ report: entry, markdown, diff })) > 8_388_608
  ) {
    throw new PreviewError('The preview output is too large or contains unsupported characters.')
  }

  const folder = join(reports(profile), `preview-${id}`)

  const write = (name: string, text: string) =>
    writeFileSync(join(folder, name), text, { flag: 'wx', mode: 0o600 })

  mkdirSync(folder, { mode: 0o700 })

  write('report.md', markdown)

  if (diff) {
    write('change.diff', diff)
  }

  write('report.json', JSON.stringify({ ...entry, hasDiff: Boolean(diff) }, null, 2) + '\n')

  return entry
}

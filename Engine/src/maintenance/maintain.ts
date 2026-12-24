import { join } from 'node:path'

import reviewer from '../agents/review.ts'
import { resolve, tools, validate } from '../integrations/docker.ts'
import { checkExpo, expoVersions } from '../integrations/expo.ts'
import { fingerprint } from '../integrations/github.ts'
import type github from '../integrations/github.ts'
import type { LocalTools } from '../integrations/types/tools.ts'
import { check, digest, read } from '../utils/core.ts'

import {
  candidate,
  discover,
  findings,
  lockfile,
  manifests,
  protectedPackage,
  resolutionFiles,
  rootPackage,
  security,
  select,
  settings,
  verifyRanges,
  writeFiles,
} from './dependencies.ts'
import { reviewTopics } from './policy.ts'
import type { Proposal, Snapshot, Update } from './types/inspection.ts'
import type { Guidance, Project } from './types/project.ts'

type Report = Record<string, unknown>

type Result = Proposal | { outcome: 'up to date' | 'updates deferred' | 'review' }

export const reasons = (
  project: Project,
  changes: Update[],
  baseline: Snapshot,
  updated: Snapshot,
  review: { verdict: string; reason: string }
) => {
  check(
    (review.verdict === 'approve' && review.reason === 'clear') ||
      (review.verdict === 'review' &&
        /^(coverage|compatibility|security|validation|uncertain)$/.test(review.reason)),
    'Independent review blocked publication'
  )
  const issues: string[] = []
  const before = baseline.checks.tests
  const after = updated.checks.tests
  const expected = project.pins?.minimumFiles ?? 1

  for (const [label, state] of [
    ['Baseline', baseline],
    ['Update', updated],
  ] as const) {
    if (state.checks.failed.length) {
      issues.push(`${label} failed: ${state.checks.failed.join(', ')}.`)
    }
  }

  if (
    !before ||
    !after ||
    !before.passed ||
    after.passed !== before.passed ||
    before.suite !== after.suite ||
    before.skipped ||
    after.skipped ||
    after.files < expected
  ) {
    issues.push('The automated suite is missing, incomplete or changed.')
  }

  if (updated.warnings.length || updated.checks.warnings.length) {
    issues.push('Check the dependency or build warnings.')
  }

  if (changes.some((item) => item.section === 'dependencies')) {
    issues.push(
      project.preset === 'expo'
        ? 'Check the affected flows on iOS or Android devices as applicable.'
        : 'Check runtime behaviour beyond the local suite.'
    )
  }

  if (
    changes.some(
      (item) =>
        item.section === 'devDependencies' &&
        !['lint', 'formatting', 'build and test'].includes(item.group)
    )
  ) {
    issues.push('Check the affected development tools outside the automated suite.')
  }

  if (changes.some((item) => item.major && !['lint', 'formatting'].includes(item.group))) {
    issues.push('Check breaking changes outside the tested lint and formatting tools.')
  }

  const existing = new Set(
    security(baseline.audit).flatMap((row) =>
      row.versions.map((version) => `${row.name}@${version}:${row.id}`)
    )
  )
  const outstanding = security(updated.audit).filter(
    (row) =>
      ['high', 'critical'].includes(row.severity) ||
      row.versions.some((version) => !existing.has(`${row.name}@${version}:${row.id}`)) ||
      changes.some((item) => item.name === row.name)
  )

  if (outstanding.length) {
    issues.push(
      `${outstanding.length} high, critical, new or directly affected security findings need review.`
    )
  }

  if (review.verdict === 'review') {
    issues.push(`Independent review flagged ${review.reason}.`)
  }

  return issues
}

const compare = (before: Map<string, string>, after: Map<string, string>) => {
  const added = [...after.keys()].filter((key) => !before.has(key))
  const removed = [...before.keys()].filter((key) => !after.has(key))
  const changed = [...after.keys()].filter(
    (key) => before.has(key) && before.get(key) !== after.get(key)
  )
  check(
    [...added, ...removed].every((key) => key.includes('@npm:')),
    'A patch or workspace resolution changed'
  )

  return { added, removed, changed }
}

export const additionalChecks = (
  review: ReturnType<typeof reviewer>,
  hash: string,
  evidence: unknown,
  guidance: Guidance | undefined,
  issues: string[]
) => {
  if (!guidance) {
    return
  }

  const extra = review(hash, evidence, guidance)
  check(extra.verdict !== 'block', 'Additional checks flagged unsafe content')

  if (extra.verdict === 'review') {
    issues.push(`Additional checks flagged ${extra.reason}.`)
  }
}

const inspect = (
  project: Project,
  scratch: string,
  pin: string,
  client: Pick<ReturnType<typeof github>, 'checkout'>,
  guidance: Guidance | undefined,
  report: Report,
  local: LocalTools,
  family?: string
): Result => {
  const { id: repo, preset } = project
  check(project.pins, 'Missing project checks')
  const review = reviewer(scratch, pin, local)
  const { base, source, tests } = client.checkout()
  report.base = base
  const tool = tools(project, scratch, source, local.runDocker)
  const extra = settings(project, source, tool.dir)
  const text = read(join(source, 'yarn.lock'))
  const name = rootPackage(source)
  const lock = lockfile(text, project, name, local.parseLock)
  const { files, deps } = manifests(project, source, tool.version, lock.versions)
  const versions = preset === 'expo' ? expoVersions() : undefined

  const validation = (
    phase: 'baseline' | 'candidate',
    manifest: string,
    installed: typeof deps
  ) => {
    const checks = validate(project, scratch, tool, source, tests, phase)

    if (!versions) {
      return checks
    }

    return checkExpo(versions, manifest, installed, checks)
  }

  const names = [...new Set(deps.map((dep) => dep.lookup))]
  const input = join(scratch, 'baseline')
  writeFiles(input, { ...resolutionFiles(files), ...extra, 'yarn.lock': text })
  const original = resolve(scratch, tool, input, names)
  check(original.lock === text, 'Baseline lock changed')
  const baseline = {
    audit: findings(original.audit),
    warnings: original.warnings,
    checks: validation('baseline', files['package.json'], deps),
  }
  const updates = discover(project, deps, original.latest)
  const selected = select(updates, baseline.audit, deps, original.recent)
  const { deferred } = selected
  const changes = selected.changes.filter((item) => !family || item.group === family)
  const refresh = !family || family === 'transitive refresh' ? selected.refresh : []
  Object.assign(report, {
    baseline,
    deferred,
    changes,
    refresh,
    dependenciesChecked: deps.length,
    unresolved: security(baseline.audit),
  })

  const unchanged = (): Result => {
    if (baseline.checks.failed.length || security(baseline.audit).length) {
      report.reasons = ['Check the baseline tests and unresolved security findings.']

      return { outcome: 'review' }
    }

    return { outcome: deferred.length ? 'updates deferred' : 'up to date' }
  }

  if (!changes.length && !refresh.length) {
    return unchanged()
  }

  const next = candidate(files, changes)
  const proposed = join(scratch, 'candidate')
  writeFiles(proposed, { ...resolutionFiles(next), ...extra, 'yarn.lock': text })
  const result = resolve(scratch, tool, proposed, [], refresh)

  if (!changes.length && result.lock === text) {
    return unchanged()
  }

  const newLock = lockfile(result.lock, project, name, local.parseLock)
  verifyRanges(lock.versions, newLock.versions)
  const delta = compare(lock.entries, newLock.entries)

  if (!changes.length) {
    check(
      delta.removed.some((key) => refresh.some((name) => key.startsWith(`${name}@npm:`))),
      'No affected transitive resolution changed'
    )
  }

  const publish = Object.fromEntries(
    Object.entries(next).filter(([path, value]) => value !== files[path])
  )
  check(result.lock !== text, 'No lock update')
  publish['yarn.lock'] = result.lock
  writeFiles(source, publish)
  const resolved = manifests(project, source, tool.version, newLock.versions).deps

  for (const dep of deps) {
    const match = (item: Update | typeof dep) =>
      item.path === dep.path && item.name === dep.name && item.section === dep.section
    const expected = changes.find(match)?.latest ?? dep.current
    check(resolved.find(match)?.current === expected, 'Unexpected direct resolution')
  }

  const hash = fingerprint(base, publish)
  const updated = {
    audit: findings(result.audit),
    warnings: result.warnings,
    checks: validation('candidate', next['package.json'], resolved),
  }
  const focus = reviewTopics(resolved.map((dependency) => dependency.name))
  const evidence = {
    repo,
    preset,
    focus,
    base,
    changes,
    refresh,
    lock: { before: digest(text), after: digest(result.lock), ...delta },
    baseline,
    updated,
  }
  Object.assign(report, {
    hash,
    updated,
    focus,
    lock: evidence.lock,
    unresolved: security(updated.audit),
  })
  const verdict = review(hash, evidence)
  report.review = verdict
  const issues = reasons(project, changes, baseline, updated, verdict)
  additionalChecks(review, hash, evidence, guidance, issues)

  if (refresh.length) {
    issues.push(`Check the security refresh for these transitive packages: ${refresh.join(', ')}.`)
  }

  if (
    [...delta.added, ...delta.removed, ...delta.changed].some((key) =>
      protectedPackage(key.slice(0, key.indexOf('@', 1)))
    )
  ) {
    issues.push('Check the affected authentication, deployment, storage or native dependencies.')
  }

  report.reasons = issues

  return { base, publish, hash, changes }
}

export default inspect

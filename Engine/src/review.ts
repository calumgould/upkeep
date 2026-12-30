import { hash, randomBytes } from 'node:crypto'
import { mkdtempDisposableSync, renameSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

import { applyToCheckout, checkCheckout } from '#src/integrations/checkout'
import { withWorkspace } from '#src/integrations/container'
import { openUpkeepPR, snapshot } from '#src/integrations/github'
import { squashMerge } from '#src/integrations/publish'
import {
  changedFiles,
  checkMain,
  createCommit,
  openPullRequest,
  pullRequestFiles,
} from '#src/integrations/pullRequest'
import {
  checkApproval,
  checkProject,
  currentReview,
  readReportFile,
  unresolvedWrite,
} from '#src/storage/reports'
import type { Delivery, Preview, Report, Review, Validation } from '#src/types/preview'
import { plan, type Change, type Plan } from '#src/types/review'
import { messageFor, PreviewError } from '#src/utils/errors'

import { validateProposal } from './validation.ts'

export class ScheduledSkip extends PreviewError {}

export const checkScheduledPublishing = (run: Preview) => {
  if (!run.scheduledTarget || !run.approval) {
    return
  }

  if (unresolvedWrite(run)) {
    throw new ScheduledSkip(
      'Check the previous action in History. Confirm the outcome before dismissing the review.'
    )
  }

  const number = openUpkeepPR(run.owner, run.repo, run.scheduledTarget.repositoryID)

  if (number) {
    throw new ScheduledSkip(
      `Upkeep pull request #${number} is still open. Merge or close it before the next run.`
    )
  }
}

const writeRecord = (path: string, data: string) => {
  const temporary = `${path}.${randomBytes(16).toString('hex')}`
  writeFileSync(temporary, data, { mode: 0o600, flag: 'wx' })
  renameSync(temporary, path)
}

const checkLocal = (prepared: Plan, diff: string) => {
  if (prepared.checkout) {
    checkCheckout(
      prepared.checkout,
      `${prepared.owner}/${prepared.repo}`,
      prepared.baseSHA,
      prepared.changes,
      diff
    )
  }
}

const proposal = (id: string, repo: string) => ({
  branch: `upkeep/dependencies-${id.slice(0, 16)}`,
  title: `Update dependencies for ${repo}`,
})

const prepare = (request: Review) => {
  const { owner, repo, destination, baseSHA, id, project, patchSHA256 } = request
  const { folder, checkout, diff } = currentReview(request)
  const { user, repositoryID, sha, archive } = snapshot(owner, repo)

  if (sha !== baseSHA) {
    throw new PreviewError('GitHub main has moved since this review. Start a new run.')
  }

  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-')
  let changes: Change[] = []
  const validation = validateProposal(
    baseSHA,
    diff,
    (task) => withWorkspace(scratch.path, archive, task),
    (workspace) => {
      changes = changedFiles(workspace)
    }
  )

  if (validation.status !== 'passed') {
    throw new PreviewError(`Validation did not pass. ${validation.reason ?? 'Start a new run.'}`)
  }

  const prepared = plan.parse({
    id,
    project,
    owner,
    repo,
    baseSHA,
    patchSHA256,
    destination,
    checkout,
    ownerID: user.id,
    repositoryID,
    validation,
    changes,
    ...proposal(id, repo),
    preparedAt: Date.now(),
  })
  checkMain(prepared)
  checkLocal(prepared, diff)

  if (currentReview(request).checkout !== checkout) {
    throw new PreviewError('The linked folder changed. Review the changes again.')
  }

  const record = JSON.stringify(prepared)
  writeRecord(join(folder, 'prepared.json'), record)

  return { plan: prepared, confirmation: hash('sha256', record) }
}

const confirm = (request: Extract<Review, { action: 'confirmReview' }>) => {
  const { folder, checkout, diff } = currentReview(request)
  const record = readReportFile(join(folder, 'prepared.json'), 1_048_576)
  const prepared = plan.parse(JSON.parse(record.toString()))
  const age = Date.now() - prepared.preparedAt

  if (
    hash('sha256', record) !== request.confirmation ||
    age < 0 ||
    age > 15 * 60_000 ||
    prepared.validation.status !== 'passed' ||
    prepared.validation.baseSHA !== request.baseSHA ||
    prepared.id !== request.id ||
    prepared.project !== request.project ||
    prepared.repo !== request.repo ||
    prepared.owner !== request.owner ||
    prepared.checkout !== checkout ||
    prepared.baseSHA !== request.baseSHA ||
    prepared.destination !== request.destination ||
    prepared.patchSHA256 !== request.patchSHA256
  ) {
    throw new PreviewError('The confirmation expired or changed. Review the changes again.')
  }

  return deliver(request, prepared, folder, diff)
}

const deliver = async (
  request: Review,
  prepared: Plan,
  folder: string,
  diff: string,
  automatic?: Preview
) => {
  const { checkout } = prepared
  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-')
  const files =
    prepared.destination === 'pullRequest'
      ? pullRequestFiles(prepared, diff, scratch.path)
      : undefined
  checkMain(prepared)

  const verifyTarget = (reservation?: Delivery) => {
    if (currentReview(request, automatic, reservation).checkout !== checkout) {
      throw new PreviewError('The linked folder changed. Review the changes again.')
    }

    if (automatic) {
      checkProject(automatic)
      checkApproval(automatic.profile, prepared, automatic.runMode)
    }
  }

  if (automatic) {
    checkScheduledPublishing(automatic)
  }

  verifyTarget()
  checkLocal(prepared, diff)
  const path = join(folder, 'delivery.json')
  let advice = files
    ? `Check GitHub for branch ${prepared.branch} and its pull request.`
    : 'Check your local changes with git status.'

  const pending: Delivery = { state: 'pending', message: `Outcome not confirmed. ${advice}` }

  // Reserve the review before the first write. Never repeat a write with an unknown outcome.
  try {
    writeFileSync(path, JSON.stringify(pending), { mode: 0o600, flag: 'wx' })
  } catch {
    throw new PreviewError('Could not reserve this review. Check its latest status in History.')
  }

  let result: Delivery
  let number: number | undefined

  try {
    if (files) {
      const sha = createCommit(prepared, files)
      const recheck = () => verifyTarget(pending)

      recheck()
      number = openPullRequest(prepared, sha)
      result = { state: 'opened', number }

      if (automatic?.runMode === 'mergePullRequest') {
        advice = `Check pull request #${number} on GitHub.`
        pending.number = number
        pending.message = `Merge not confirmed. ${advice}`
        writeRecord(path, JSON.stringify(pending))
        const merged = await squashMerge(prepared, number, sha, recheck)
        result = { state: 'merged', number, sha: merged }
      }
    } else if (checkout) {
      applyToCheckout(checkout, diff)
      result = { state: 'applied' }
    } else {
      throw new PreviewError('Link a local checkout.')
    }
  } catch (error) {
    result = { state: 'failed', number, message: `${messageFor(error)} ${advice}` }
  }

  try {
    writeRecord(path, JSON.stringify(result))
  } catch {
    throw new PreviewError(`Couldn’t save the outcome. ${advice}`)
  }

  return { delivery: result }
}

export const publishValidated = async (
  run: Preview,
  report: Report,
  result: { diff: string; validation: Validation | undefined; changes: Change[] }
): Promise<Report> => {
  const { approval, project, profile, owner, repo } = run
  const { diff, validation, changes } = result

  if (
    (run.runMode !== 'pullRequest' && run.runMode !== 'mergePullRequest') ||
    !approval ||
    !diff ||
    validation?.status !== 'passed'
  ) {
    return report
  }

  const request: Review = {
    action: 'prepareReview',
    destination: 'pullRequest',
    id: report.id,
    project,
    profile,
    owner,
    repo,
    baseSHA: validation.baseSHA,
    patchSHA256: hash('sha256', diff),
  }
  const { folder } = currentReview(request, run)
  const prepared = plan.parse({
    ...request,
    ...approval,
    ...proposal(report.id, repo),
    validation,
    changes,
    preparedAt: Date.now(),
  })

  try {
    return { ...report, ...(await deliver(request, prepared, folder, diff, run)) }
  } catch (error) {
    const delivery: Delivery = { state: 'failed', message: messageFor(error), beforeWrite: true }
    writeFileSync(join(folder, 'delivery.json'), JSON.stringify(delivery), {
      mode: 0o600,
      flag: 'wx',
    })

    return { ...report, delivery }
  }
}

const review = (request: Review) =>
  request.action === 'prepareReview' ? prepare(request) : confirm(request)

export default review

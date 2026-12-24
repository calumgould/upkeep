import type { Failure, Result } from '../maintenance/types/inspection.ts'
import { binding, close, details, record, removeRevoked, token } from '../storage/records.ts'
import type { Entry, Grant, State, Trial, Verification } from '../storage/types/records.ts'
import type { Command, Plan, Selection } from '../storage/types/requests.ts'
import { requireSafe, safeMessage, ServiceError } from '../utils/errors.ts'

import type { Runtime } from './types/runtime.ts'
import { periodFor, resetSchedule, scheduleBaseline, windowFor } from './utils/schedule.ts'

const sameTarget = (a: Selection, b: Selection) => {
  return (
    (a.profile === b.profile && a.project === b.project) ||
    (a.repo.toLowerCase() === b.repo.toLowerCase() &&
      a.owner.toLowerCase() === b.owner.toLowerCase())
  )
}

const status = (state: State, profile: string, runtime: Runtime) => {
  const hasGrants = state.grants.some((item) => item.plan.profile === profile)
  let versions: Set<string> | undefined
  let jobProblem: string | undefined

  if (hasGrants) {
    try {
      versions = runtime.codes()
      runtime.job(false)
    } catch (error) {
      jobProblem =
        error instanceof ServiceError
          ? error.message
          : 'Check the Upkeep job. Disable maintenance before setting it up again.'
    }
  }

  removeRevoked(state, runtime.revoked)
  const granted = state.grants.filter((item) => item.plan.profile === profile)
  const active = granted.some((item) => item.running) && runtime.running()
  const inProgress = new Set<string>()
  const now = runtime.now()
  let next: number | undefined
  const grants = granted.map((item) => {
    const { project, repo, preset, owner, policy } = item.plan
    const window = windowFor(state.schedule, Math.max(now, item.last), item.period)
    next = Math.min(next ?? window.next, window.next)
    let problem = item.problem ?? jobProblem

    if (item.running) {
      problem = active
        ? jobProblem
        : (item.problem ??
          'The last scheduled check did not finish. Preview updates before continuing.')

      if (active && item.recovery) {
        inProgress.add(item.recovery)
      }
    }

    if (versions && !versions.has(item.code)) {
      problem = 'Upkeep or a tool changed. Disable maintenance and run a new trial.'
    }

    return {
      project,
      repo,
      preset,
      owner,
      policy,
      grant: item.grant,
      problem,
      blocked: item.blocked,
    }
  })
  const reports = state.reports
    .filter((item) => item.profile === profile && !inProgress.has(item.report.id))
    .map((item) => item.report)
    .sort((a, b) => b.date - a.date)
  const blocked = new Set(grants.map((item) => item.blocked))
  let recent = 0

  return {
    schedule: state.schedule,
    ...(next === undefined ? {} : { next }),
    grants,
    reports: reports.filter(
      (item) => item.outcome === 'review' || blocked.has(item.id) || recent++ < 50
    ),
  }
}

const resultSummary = (result: Result) => {
  const { changes, reasons } = result.evidence

  if (!result.proposal) {
    return reasons[0] ?? 'No eligible updates found.'
  }

  const more = changes.length > 1 ? ` and ${changes.length - 1} more` : ''

  return `Checked ${changes[0] ?? 'the lockfile'}${more}.`
}

const automation = (state: State, runtime: Runtime) => {
  const { now, save, notify } = runtime
  const reports = state.reports
  const pending = (grant: Grant) =>
    reports.filter((item) => item.report.grant === grant.grant && item.pending)
  const add = (entry: Entry) => {
    reports.unshift(entry)
    save()

    return entry.report
  }

  const confirm = (
    plan: Selection,
    verified?: Pick<Verification, 'code' | 'pin' | 'folder'>,
    expectedGuidance?: string
  ) => {
    const profile = binding(plan)
    const code = runtime.code(verified?.code)
    requireSafe(
      !verified || (verified.code === code && verified.folder === profile.folder),
      'Upkeep, a tool or the profile changed. Disable maintenance and run a new trial.'
    )
    requireSafe(
      !expectedGuidance || expectedGuidance === profile.guidanceHash,
      'The review guidance changed. Check the saved settings.'
    )
    const { owner, pin } = runtime.identity()
    requireSafe(
      plan.owner === owner &&
        plan.account === pin.slice(0, 16) &&
        (!verified || pin === verified.pin),
      'The active GitHub or Codex account changed.'
    )

    return { ...profile, pin, code }
  }

  const preview = async (selection: Selection) => {
    const checked = confirm(selection)
    const failure: Failure = { families: [] }
    let result: Result | undefined

    try {
      await runtime.examine(
        { selection, publishing: false, pin: checked.pin, guidance: checked.guidance },
        failure,
        async (item) => {
          result = item
        }
      )
    } catch (error) {
      const evidence = failure.evidence ?? { changes: [], checks: [], reasons: [] }
      binding(selection)

      return {
        report: add(
          record(selection, now(), 'blocked', safeMessage(error), {
            ...evidence,
            next: 'Fix the problem and preview the updates again.',
          })
        ),
      }
    }

    requireSafe(result, 'No preview result. Check the project and try again.')
    confirm(selection, checked, checked.guidanceHash)

    return {
      report: add(
        record(selection, now(), 'preview', resultSummary(result), {
          ...result.evidence,
          diff: result.proposal?.diff,
          next: 'This preview cannot publish. Review the checks before enabling maintenance.',
        })
      ),
    }
  }

  const setup = async (plan: Plan, trialID?: string) => {
    const publishing = plan.policy !== 'reports'
    requireSafe(
      !state.grants.some((item) => sameTarget(item.plan, plan)),
      'Maintenance is already enabled for this project or repository. Disable it first.'
    )
    const trial = state.trials.find((item) => item.trial === trialID)
    state.trials = state.trials.filter(
      (item) => item.expires > now() && !sameTarget(item.plan, plan) && item.trial !== trialID
    )
    save()

    if (trialID) {
      const fresh = (item: Trial) => item.expires > now() && item.expires <= now() + 1_800_000
      requireSafe(
        trial && fresh(trial) && JSON.stringify(trial.plan) === JSON.stringify(plan),
        'The trial expired or the settings changed. Run a new trial.'
      )
      const { code, pin, folder, checks, minimumFiles, minimumTests } = trial
      const verified = { code, pin, folder, checks, minimumFiles, minimumTests }
      requireSafe(
        confirm(plan, verified).saved === trial.saved &&
          runtime.verifyHead(plan, trial.base, publishing, trial.workflow) === trial.remote,
        'The profile or repository changed. Run a new trial.'
      )
      requireSafe(
        confirm(plan, verified).saved === trial.saved && fresh(trial),
        'The trial is no longer current. Run a new trial.'
      )
      runtime.job(true)
      state.grants.push({
        ...verified,
        plan,
        grant: token(),
        ...scheduleBaseline(state.schedule, now()),
      })
      save()

      return { ok: true }
    }

    const checked = confirm(plan)
    const { code, pin, folder, saved, guidance } = checked
    let result: Result | undefined
    await runtime.examine(
      { selection: plan, publishing, pin, guidance },
      { families: [] },
      async (item) => {
        result = item
      }
    )
    requireSafe(
      result && confirm(plan, checked).saved === saved,
      'The profile changed during validation. Run a new trial.'
    )
    const { base, remote, checks, minimumFiles, minimumTests } = result
    requireSafe(
      !publishing || (minimumFiles > 0 && minimumTests > 0),
      'Use Reports only until the full suite passes.'
    )
    const key = token()
    state.trials.push({
      plan,
      trial: key,
      expires: now() + 1_800_000,
      code,
      pin,
      folder,
      saved,
      checks,
      base,
      remote,
      workflow: result.workflow,
      minimumFiles,
      minimumTests,
    })
    save()
    const caveat = publishing
      ? 'A push to main can trigger deployments or migrations.'
      : 'Reports only. No update can publish.'

    return {
      trial: key,
      schedule: state.schedule,
      summary: `${plan.owner}/${plan.repo} · main ${base.slice(0, 12)}. ${resultSummary(result)} ${result.evidence.checks.join(' ')} No browser or device checks ran. ${caveat}`,
    }
  }

  const run = async (grant: Grant, review?: Entry) => {
    const { plan, pin } = grant
    const publishing = plan.policy !== 'reports'
    const authorised = () =>
      requireSafe(
        !runtime.revoked(grant.grant),
        'Maintenance was disabled. Refresh the project history.'
      )
    authorised()
    const profile = confirm(plan, grant, review?.pending?.guidance)
    const guard = () => {
      runtime.job(false)
      confirm(plan, grant, profile.guidanceHash)

      if (review) {
        details(review)
      }

      authorised()
    }

    let head = review?.pending?.base
    const waiting: { result: Result; family?: string }[] = []
    const blocked = (failure: Failure, message: string) => {
      const evidence = failure.evidence ?? { checks: [], reasons: [], changes: [] }
      const entry = record(plan, now(), 'blocked', message, {
        ...evidence,
        next: evidence.reasons[0]
          ? `${evidence.reasons[0]} Correct the problem and preview updates again.`
          : `${message} Preview updates again before you continue.`,
      })
      grant.blocked = entry.report.id
      add(entry)
    }

    const publish = async (
      proposal: NonNullable<Result['proposal']>,
      evidence: Result['evidence']
    ) => {
      let commit: string | undefined
      const replace = (entry: Entry) => {
        const previous = grant.recovery ?? review?.report.id
        const index = reports.findIndex((item) => item.report.id === previous)

        if (index >= 0) {
          reports.splice(index, 1)
        }

        if (entry.report.outcome === 'blocked') {
          grant.recovery = entry.report.id
          grant.interrupted = true
          grant.running = true
          grant.problem = entry.report.summary
        } else {
          delete grant.recovery
          delete grant.interrupted
          delete grant.problem

          if (review) {
            delete grant.running
          }
        }

        add(entry)
      }

      const snapshot = (summary: string) =>
        replace(
          record(plan, now(), 'blocked', summary, {
            ...evidence,
            sha: commit,
            diff: proposal.diff,
            next: 'Do not retry this push. Check main and deployment status on GitHub. Disable maintenance before a new trial.',
          })
        )

      snapshot('Upkeep prepared a main update. Check GitHub if publication did not finish.')

      try {
        const { sha, deployment } = await proposal.push(guard, (known) => {
          commit = known
          snapshot('Upkeep created a commit. Check GitHub for the push and deployment result.')
        })
        requireSafe(commit === sha, 'Check the commit and deployment on GitHub.')
        head = sha
        replace(
          record(plan, now(), 'updated', 'Published the checked changes to main.', {
            ...evidence,
            sha,
            diff: proposal.diff,
            checks: [...evidence.checks, deployment],
            next: 'Check the affected flows on a device or in a browser.',
          })
        )
      } catch (error) {
        const message =
          error instanceof ServiceError
            ? error.message
            : commit
              ? 'Upkeep could not confirm the push. Check the commit and deployment on GitHub.'
              : 'Upkeep could not confirm the commit. Check main on GitHub.'
        snapshot(message)
        delete grant.running
        save()
        throw error
      }
    }

    const checkFamily = async (family?: string, split = false, reviewOnly = false) => {
      authorised()

      if (family) {
        guard()
      }

      const failure: Failure = { families: [] }
      let accepted = false
      let groups: string[] = []

      try {
        await runtime.examine(
          {
            selection: plan,
            publishing,
            pin,
            guidance: profile.guidance,
            family,
            verified: grant,
            expectedBase: head,
          },
          failure,
          async (result) => {
            accepted = true
            requireSafe(
              (!head || head === result.base) && result.checks === grant.checks,
              'Main or the approved checks changed. Run a new trial.'
            )
            head = result.base
            guard()
            const { proposal, evidence } = result

            if (review) {
              requireSafe(
                proposal &&
                  publishing &&
                  proposal.hash === review.report.hash &&
                  proposal.diff === details(review).diff &&
                  review.pending?.base === result.base,
                'The proposal changed. Review a new proposal before publishing.'
              )
            }

            if (!proposal || !publishing) {
              add(
                record(
                  plan,
                  now(),
                  proposal || evidence.reasons.length ? 'reported' : 'current',
                  resultSummary(result),
                  {
                    ...evidence,
                    diff: proposal?.diff,
                    next: evidence.reasons.length
                      ? 'Review the listed reasons before changing these dependencies. Nothing was published.'
                      : proposal
                        ? 'Compare the diff with main. Reports only cannot publish these changes.'
                        : 'No action is needed. Check again at the next scheduled run.',
                  }
                )
              )

              return
            }

            if (
              split &&
              plan.policy === 'automatic' &&
              !proposal.automatic &&
              result.families.length > 1
            ) {
              groups = result.families

              return
            }

            if (!review && (reviewOnly || plan.policy === 'review' || !proposal.automatic)) {
              waiting.push({ result, family })

              return
            }

            await publish(proposal, evidence)
          }
        )
        requireSafe(accepted, 'The project check did not finish.')
      } catch (error) {
        if (accepted || review || grant.interrupted) {
          throw error
        }

        if (split && failure.evidence?.base && failure.families.length > 1) {
          head = failure.evidence.base
          groups = failure.families
        } else {
          blocked(failure, safeMessage(error))
        }
      }

      for (const group of groups) {
        await checkFamily(group)
      }
    }

    await checkFamily(review?.pending?.family, !review)

    for (const { result, family } of waiting) {
      if (result.base !== head) {
        await checkFamily(family, false, true)
        continue
      }

      const { proposal } = result
      requireSafe(proposal, 'Check the proposed update.')
      guard()
      add(
        record(
          plan,
          now(),
          'review',
          `${resultSummary(result)} Review before pushing to main.`,
          {
            ...result.evidence,
            diff: proposal.diff,
            next: 'Check the diff and any device or browser risks. Approve this exact change or skip it.',
          },
          {
            grant: grant.grant,
            hash: proposal.hash,
            family,
            base: result.base,
            guidance: profile.guidanceHash,
          }
        )
      )
    }
  }

  const app = async (command: Command) => {
    if (command.action === 'identity') {
      const { owner, pin } = runtime.identity()

      return { owner, account: pin.slice(0, 16) }
    }

    if (command.action === 'status') {
      return status(state, command.profile, runtime)
    }

    if (command.action === 'setSchedule') {
      const { schedule } = command
      const { frequency, hour, minute } = state.schedule

      if (
        schedule.frequency !== frequency ||
        schedule.hour !== hour ||
        schedule.minute !== minute
      ) {
        resetSchedule(state, schedule, now())
        save()
      }

      return { ok: true }
    }

    if (command.action === 'trial' || command.action === 'enable') {
      return await setup(command.plan, command.action === 'enable' ? command.trial : undefined)
    }

    if (command.action === 'preview') {
      return await preview(command.selection)
    }

    if (command.action === 'disable') {
      const grant = state.grants.find(
        (item) =>
          item.grant === command.grant &&
          item.plan.profile === command.profile &&
          item.plan.project === command.project
      )
      requireSafe(grant, 'Refresh the project status before disabling maintenance.')

      removeRevoked(state, (id) => id === grant.grant)
      save()

      return { ok: true }
    }

    const entry = reports.find(
      (item) => item.profile === command.profile && item.report.id === command.id
    )
    requireSafe(entry, 'Refresh the project history and select a saved report.')

    if (command.action === 'details') {
      return details(entry)
    }

    const { report } = entry
    const grant = state.grants.find(
      (item) =>
        item.grant === command.grant &&
        item.plan.profile === command.profile &&
        item.plan.project === report.project &&
        item.plan.owner === report.owner &&
        item.plan.repo === report.repo
    )
    requireSafe(
      grant &&
        grant.plan.policy !== 'reports' &&
        entry.pending &&
        report.outcome === 'review' &&
        report.hash === command.hash &&
        report.grant === grant.grant,
      'This proposal is not available for review. Refresh the history.'
    )

    if (command.action === 'skip') {
      close(entry, 'skipped', 'You skipped this proposal. No changes were published.')
      save()

      return { ok: true }
    }

    requireSafe(
      !grant.interrupted,
      'Check the previous push and deployment before enabling maintenance again.'
    )

    try {
      details(entry)
      await run(grant, entry)

      for (const sibling of pending(grant)) {
        close(
          sibling,
          'blocked',
          'Main changed after another approval. This proposal needs new checks.'
        )
        grant.blocked = sibling.report.id
      }

      save()

      return { ok: true }
    } catch (error) {
      if (runtime.revoked(grant.grant)) {
        removeRevoked(state, runtime.revoked)
        save()
        throw new ServiceError(
          'Maintenance was disabled. Check the latest report before continuing.'
        )
      }

      const message = grant.interrupted ? grant.problem : safeMessage(error)
      close(entry, 'blocked', message ?? 'Check the previous push before continuing.')

      if (reports.includes(entry)) {
        grant.blocked = entry.report.id
        save()
      }

      throw new ServiceError(entry.report.summary)
    }
  }

  const tick = async () => {
    for (const grant of state.grants) {
      const { due } = windowFor(state.schedule, now())
      const period = periodFor(due)

      if (
        due <= grant.last ||
        period <= (grant.period ?? 0) ||
        grant.interrupted ||
        pending(grant).length ||
        runtime.revoked(grant.grant)
      ) {
        continue
      }

      grant.last = due
      grant.period = period
      grant.running = true
      delete grant.problem
      save()
      const previousBlock = grant.blocked
      delete grant.blocked

      try {
        runtime.job(false)
        await run(grant)
      } catch (error) {
        grant.blocked ??= previousBlock

        if (!grant.interrupted) {
          grant.problem = safeMessage(error)
        }
      }

      delete grant.running
      save()

      if (grant.problem || grant.blocked || pending(grant).length) {
        notify()
      }
    }
  }

  return { app, tick }
}

export default automation

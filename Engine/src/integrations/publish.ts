import { setTimeout as wait } from 'node:timers/promises'

import { z } from 'zod'

import { gitSHA, type Plan } from '#src/types/review'
import { PreviewError } from '#src/utils/errors'

import { githubJSON } from './github.ts'
import { checkMain } from './pullRequest.ts'

const mergeQuery = `query UpkeepMerge($owner: String!, $repo: String!, $number: Int!) {
  viewer { login }
  repository(owner: $owner, name: $repo) {
    nameWithOwner squashMergeAllowed
    pullRequest(number: $number) {
      state isDraft baseRefName baseRefOid headRefName headRefOid
      mergeable mergeStateStatus reviewDecision viewerCanMergeAsAdmin
      statusCheckRollup { state }
    }
  }
}`

const mergeStatus = z.object({
  errors: z.never().optional(),
  data: z.object({
    viewer: z.object({ login: z.string() }),
    repository: z.object({
      nameWithOwner: z.string(),
      squashMergeAllowed: z.boolean(),
      pullRequest: z.object({
        state: z.string(),
        isDraft: z.boolean(),
        baseRefName: z.string(),
        headRefName: z.string(),
        baseRefOid: gitSHA,
        headRefOid: gitSHA,
        mergeable: z.string(),
        mergeStateStatus: z.string(),
        reviewDecision: z.enum(['APPROVED', 'CHANGES_REQUESTED', 'REVIEW_REQUIRED']).nullable(),
        viewerCanMergeAsAdmin: z.boolean(),
        statusCheckRollup: z.object({ state: z.string() }).nullable(),
      }),
    }),
  }),
})

const protectedMain = (plan: Plan) => {
  const branch = z
    .object({ name: z.literal('main'), protected: z.boolean(), commit: z.object({ sha: gitSHA }) })
    .parse(githubJSON(`repos/${plan.owner}/${plan.repo}/branches/main`))

  if (branch.commit.sha !== plan.baseSHA) {
    throw new PreviewError('GitHub main moved. Start a new run.')
  }

  return branch.protected
}

export const mergeReadiness = (
  plan: Pick<Plan, 'owner' | 'repo' | 'baseSHA' | 'branch'>,
  sha: string,
  response: unknown
) => {
  const { owner, repo } = plan
  const parsed = mergeStatus.safeParse(response)

  if (!parsed.success) {
    throw new PreviewError('GitHub did not confirm the checks and reviews.')
  }

  const { viewer, repository } = parsed.data.data
  const pull = repository.pullRequest

  if (
    viewer.login !== owner ||
    repository.nameWithOwner !== `${owner}/${repo}` ||
    pull.baseRefName !== 'main' ||
    pull.baseRefOid !== plan.baseSHA ||
    pull.headRefName !== plan.branch ||
    pull.headRefOid !== sha
  ) {
    throw new PreviewError('The account, repository, main or pull request changed. Check GitHub.')
  }

  if (!repository.squashMergeAllowed || pull.state !== 'OPEN' || pull.isDraft) {
    throw new PreviewError(
      'GitHub requires an open, ready-for-review PR with squash merging enabled.'
    )
  }

  if (pull.mergeable === 'CONFLICTING' || ['DIRTY', 'BEHIND'].includes(pull.mergeStateStatus)) {
    throw new PreviewError('The pull request conflicts with main or is out of date.')
  }

  if (pull.reviewDecision === 'CHANGES_REQUESTED') {
    throw new PreviewError('A reviewer requested changes.')
  }

  const checks = pull.statusCheckRollup?.state

  if (checks === 'FAILURE' || checks === 'ERROR') {
    throw new PreviewError('GitHub checks failed.')
  }

  if (
    pull.mergeable !== 'MERGEABLE' ||
    pull.mergeStateStatus !== 'CLEAN' ||
    pull.reviewDecision === 'REVIEW_REQUIRED' ||
    (checks !== undefined && checks !== 'SUCCESS')
  ) {
    return 'wait'
  }

  return pull.viewerCanMergeAsAdmin ? 'checkProtection' : 'ready'
}

export const squashMerge = async (
  plan: Plan,
  number: number,
  sha: string,
  checkApproval: () => void
) => {
  const deadline = Date.now() + 15 * 60_000
  let ready = false

  while (Date.now() < deadline) {
    if (ready) {
      checkMain(plan)
    }

    // Allow time for GitHub to register checks before accepting a clean PR.
    const variables = { owner: plan.owner, repo: plan.repo, number }
    const status = mergeReadiness(
      plan,
      sha,
      githubJSON('graphql', { query: mergeQuery, variables })
    )

    if (status !== 'wait' && ready) {
      if (status === 'checkProtection' && protectedMain(plan)) {
        throw new PreviewError('Upkeep won’t use administrator access to bypass branch protection.')
      }

      checkApproval()

      if (Date.now() >= deadline) {
        break
      }

      const result = githubJSON(
        `repos/${plan.owner}/${plan.repo}/pulls/${number}/merge`,
        {
          sha,
          merge_method: 'squash',
        },
        'PUT'
      )

      return z.object({ merged: z.literal(true), sha: gitSHA }).parse(result).sha
    }

    ready = status !== 'wait'
    await wait(Math.min(10_000, Math.max(0, deadline - Date.now())))
  }

  throw new PreviewError(
    'GitHub didn’t clear the PR for merging within 15 minutes. Check the required reviews and checks.'
  )
}

export const checkDirectPush = (plan: Plan) => {
  if (protectedMain(plan)) {
    throw new PreviewError('Upkeep won’t push directly to protected main.')
  }
}

export const pushToMain = (plan: Plan, sha: string, checkApproval: () => void) => {
  checkMain(plan)
  checkDirectPush(plan)
  checkApproval()
  const result = githubJSON(
    `repos/${plan.owner}/${plan.repo}/git/refs/heads/main`,
    { sha, force: false },
    'PATCH'
  )
  z.object({ ref: z.literal('refs/heads/main'), object: z.object({ sha: z.literal(sha) }) }).parse(
    result
  )
}

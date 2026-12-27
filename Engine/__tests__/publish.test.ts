import assert from 'node:assert/strict'
import test from 'node:test'

import { mergeReadiness } from '#src/integrations/publish'

const plan = {
  owner: 'example',
  repo: 'app',
  baseSHA: 'a'.repeat(40),
  branch: 'upkeep/dependencies',
}
const sha = 'b'.repeat(40)

const response = (changes: Record<string, unknown>) => ({
  data: {
    viewer: { login: 'example' },
    repository: {
      nameWithOwner: 'example/app',
      squashMergeAllowed: true,
      pullRequest: {
        state: 'OPEN',
        isDraft: false,
        baseRefName: 'main',
        baseRefOid: plan.baseSHA,
        headRefName: plan.branch,
        headRefOid: sha,
        mergeable: 'MERGEABLE',
        mergeStateStatus: 'CLEAN',
        reviewDecision: 'APPROVED',
        viewerCanMergeAsAdmin: false,
        statusCheckRollup: { state: 'SUCCESS' },
        ...changes,
      },
    },
  },
})

test('a clean PR still needs passing checks and required approvals', () => {
  const check = (changes: Record<string, unknown>) => mergeReadiness(plan, sha, response(changes))

  assert.equal(check({}), 'ready')
  assert.equal(check({ reviewDecision: null, statusCheckRollup: null }), 'ready')
  assert.equal(check({ viewerCanMergeAsAdmin: true }), 'checkProtection')
  assert.equal(check({ reviewDecision: 'REVIEW_REQUIRED' }), 'wait')
  assert.equal(check({ mergeStateStatus: 'BLOCKED', viewerCanMergeAsAdmin: true }), 'wait')
  assert.equal(check({ statusCheckRollup: { state: 'PENDING' } }), 'wait')
  assert.throws(() => check({ statusCheckRollup: { state: 'FAILURE' } }))
  assert.throws(() => check({ reviewDecision: 'CHANGES_REQUESTED' }))
})

test('a changed PR or incomplete GitHub result cannot authorise a merge', () => {
  for (const changes of [
    { state: 'CLOSED' },
    { isDraft: true },
    { baseRefName: 'other' },
    { baseRefOid: sha },
    { headRefOid: plan.baseSHA },
    { headRefName: 'other' },
    { statusCheckRollup: undefined },
  ]) {
    assert.throws(() => mergeReadiness(plan, sha, response(changes)))
  }

  assert.throws(() =>
    mergeReadiness(plan, sha, { ...response({}), errors: [{ message: 'Partial result' }] })
  )
})

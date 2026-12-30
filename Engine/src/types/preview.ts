import { resolve } from 'node:path'

import { z } from 'zod'

export const ownerName = z.string().regex(/^(?!.*--)[a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?$/i)

const id = z
  .string()
  .regex(/^[a-z0-9][a-z0-9._-]{0,99}$/i)
  .refine(
    (value) =>
      !value.includes('..') && !/^(personal|credentials|auth|secrets|enabled)$/i.test(value)
  )

export const repositoryName = z
  .string()
  .regex(/^[a-z0-9._-]{1,100}$/i)
  .refine((name) => name !== '.' && name !== '..' && !/\.git$/i.test(name))

const profile = z
  .string()
  .refine(
    (path) => path !== '/' && path === resolve(path) && path.isWellFormed() && !/\p{Cc}/u.test(path)
  )

const reportID = z.string().regex(/^[a-f0-9]{64}$/)

const text = z
  .string()
  .refine((value) => value.trim() !== '' && !/[\u0000\p{Bidi_Control}]/u.test(value))

const target = { project: id, owner: ownerName, repo: repositoryName }

export const providerID = z.string().regex(/^[a-z0-9][a-z0-9._-]{0,99}$/)

export const modelID = z
  .string()
  .max(512)
  .regex(/^[a-z0-9~][a-z0-9@._~+-]*(?:[/:][a-z0-9@~][a-z0-9@._~+-]*)*$/i)
  .refine((value) => !/:(?:off|minimal|low|medium|high|xhigh|max)$/i.test(value))

export const thinking = z.enum(['off', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'])

export const runMode = z.enum(['reportOnly', 'manualReview', 'pullRequest', 'mergePullRequest'])

export const approvalFiles = {
  pullRequest: 'approved-pull-requests.json',
  mergePullRequest: 'approved-merges.json',
}

export const runModeTitle = {
  reportOnly: 'Report only',
  manualReview: 'Manual review',
  pullRequest: 'Open Pull Request',
  mergePullRequest: 'Open and merge PR',
}

export const pullRequestTarget = z.strictObject({
  owner: ownerName,
  repo: repositoryName,
  ownerID: z.int().positive(),
  repositoryID: z.int().positive(),
})

const review = {
  profile,
  ...target,
  id: reportID,
  baseSHA: z.string().regex(/^[a-f0-9]{40}$/),
  patchSHA256: z.hash('sha256'),
  destination: z.enum(['local', 'pullRequest']),
}

export const delivery = z.discriminatedUnion('state', [
  z.object({ state: z.literal('pending'), message: text, number: z.int().positive().optional() }),
  z.object({
    state: z.literal('failed'),
    message: text,
    number: z.int().positive().optional(),
    beforeWrite: z.literal(true).optional(),
  }),
  z.object({
    state: z.literal('merged'),
    number: z.int().positive(),
    sha: z.string().regex(/^[a-f0-9]{40}$/),
  }),
  z.object({ state: z.literal('applied') }),
  z.object({ state: z.literal('opened'), number: z.int().positive() }),
])

export const request = z.discriminatedUnion('action', [
  z.strictObject({ action: z.literal('piModels') }),
  z.strictObject({ action: z.literal('checkSetup') }),
  z.strictObject({ action: z.literal('buildImage') }),
  z.strictObject({ action: z.literal('githubOwner') }),
  z.strictObject({
    action: z.literal('pullRequestTarget'),
    owner: ownerName,
    repo: repositoryName,
  }),
  z.strictObject({ action: z.literal('repositories') }),
  z.strictObject({ action: z.literal('status'), profile, project: id.optional() }),
  z.strictObject({ action: z.literal('details'), profile, id: reportID }),
  z.strictObject({ action: z.literal('prepareReview'), ...review }),
  z.strictObject({ action: z.literal('confirmReview'), ...review, confirmation: z.hash('sha256') }),
  z
    .strictObject({
      action: z.literal('preview'),
      profile,
      ...target,
      provider: providerID,
      model: modelID,
      thinking,
      runMode,
      approval: pullRequestTarget.optional(),
      scheduledTarget: pullRequestTarget.optional(),
      preset: z.enum(['react', 'expo', 'node', 'monorepo']),
      prompt: text.refine((value) => Buffer.byteLength(value) <= 8192),
    })
    .refine(({ runMode, owner, repo, approval, scheduledTarget }) => {
      if (scheduledTarget && (scheduledTarget.owner !== owner || scheduledTarget.repo !== repo)) {
        return false
      }

      if (!(runMode in approvalFiles)) {
        return approval === undefined
      }

      return (
        approval?.owner === owner &&
        approval.repo === repo &&
        (!scheduledTarget ||
          (approval.ownerID === scheduledTarget.ownerID &&
            approval.repositoryID === scheduledTarget.repositoryID))
      )
    }),
])

const scriptName = z.string().regex(/^[a-zA-Z0-9][a-zA-Z0-9:._-]{0,63}$/)
const validationStatus = z.enum(['notValidated', 'failed', 'passed'])
const step = z.enum(['skipped', 'failed', 'passed'])

export const validation = z
  .object({
    baseSHA: z.string().regex(/^[a-f0-9]{40}$/),
    status: validationStatus,
    manager: z.enum(['npm', 'yarn', 'pnpm']).optional(),
    install: step,
    checks: z
      .array(z.object({ name: scriptName, status: step }))
      .max(20)
      .refine((checks) => new Set(checks.map((check) => check.name)).size === checks.length),
    reason: text.max(1024).optional(),
    diagnostics: text.max(20_480).optional(),
  })
  .refine(({ status, manager, install, checks, reason, diagnostics }) => {
    if (status !== 'passed') {
      return Boolean(reason)
    }

    return (
      manager !== undefined &&
      install === 'passed' &&
      checks.length > 0 &&
      checks.every((check) => check.status === 'passed') &&
      !reason &&
      !diagnostics
    )
  })

export const report = z.object({
  ...target,
  id: reportID,
  date: z.int().positive().max(253402300799999),
  summary: text.max(4096),
  outcome: z.enum(['preview', 'blocked', 'archived']),
  runMode: runMode.optional(),
  validationStatus: validationStatus.optional(),
  delivery: delivery.optional(),
})

export type Review = Extract<z.infer<typeof request>, { action: 'prepareReview' | 'confirmReview' }>
export type Delivery = z.infer<typeof delivery>
export type Preview = Extract<z.infer<typeof request>, { action: 'preview' }>
export type Report = z.infer<typeof report>
export type Validation = z.infer<typeof validation>

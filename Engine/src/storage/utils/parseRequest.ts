import { z } from 'zod'

import { check, uniqueRecord } from '../../utils/core.ts'

import { hash, id, pathName, repositoryName } from './validation.ts'

const profile = z.string().transform(pathName)
const project = z.string().transform(id)
const digest = z.string().transform(hash)
const owner = z.string().regex(/^[a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?$/i)

export const scheduleSchema = z.strictObject({
  frequency: z.enum(['weekly', 'monthly', 'quarterly']),
  hour: z.int().min(0).max(23),
  minute: z.int().min(0).max(59),
})

// Saved plans are compared as JSON, so field order is part of the format.
const selection = {
  profile,
  project,
  owner,
  account: z.string().regex(/^[a-f0-9]{16}$/),
  preset: z.enum(['react', 'expo']),
  repo: z.string().transform(repositoryName),
}
const plan = { ...selection, policy: z.enum(['reports', 'review', 'automatic']) }

export const requestSchema = z.discriminatedUnion('action', [
  z.strictObject({ action: z.literal('identity') }),
  z.strictObject({ action: z.literal('githubOwner') }),
  z.strictObject({
    action: z.literal('repositories'),
    owner: owner.refine((name) => !name.includes('--')),
    page: z.int().min(1).max(20),
  }),
  z
    .strictObject({ action: z.literal('setSchedule'), ...scheduleSchema.shape })
    .transform(({ action, ...schedule }) => ({ action, schedule })),
  z.strictObject({ action: z.literal('status'), profile }),
  z.strictObject({ action: z.literal('details'), profile, id: digest }),
  z.strictObject({
    action: z.enum(['approve', 'skip']),
    profile,
    id: digest,
    grant: digest,
    hash: digest,
  }),
  z.strictObject({ action: z.literal('disable'), profile, project, grant: digest }),
  z
    .strictObject({ action: z.literal('preview'), ...selection })
    .transform(({ action, ...selection }) => ({ action, selection })),
  z
    .strictObject({ action: z.literal('trial'), ...plan })
    .transform(({ action, ...plan }) => ({ action, plan })),
  z
    .strictObject({ action: z.literal('enable'), ...plan, trial: digest })
    .transform(({ action, trial, ...plan }) => ({ action, plan, trial })),
])

const parseRequest = (text: string) => requestSchema.parse(uniqueRecord(text))

export const parseCommand = (text: string) => {
  const command = parseRequest(text)
  check(
    command.action !== 'githubOwner' && command.action !== 'repositories',
    'Not a maintenance command'
  )

  return command
}

export default parseRequest

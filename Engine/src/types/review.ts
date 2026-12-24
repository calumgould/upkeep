import { z } from 'zod'

import { ownerName, repositoryName, validation } from './preview.ts'

export const gitSHA = z.string().regex(/^[a-f0-9]{40}$/)

const safePath = z
  .string()
  .min(1)
  .max(1024)
  .refine((path) => {
    if (/[\\:\p{Cc}\p{Bidi_Control}\uFFFD]/u.test(path)) {
      return false
    }

    return path
      .split('/')
      .every(
        (part) =>
          part.length > 0 &&
          !part.endsWith('.') &&
          !part.endsWith(' ') &&
          !/^(?:\.git|\.gitmodules|\.github|\.ssh|\.aws|\.npmrc|\.netrc|\.env(?:\..*)?|node_modules|.*\.(?:pem|key))$/i.test(
            part
          )
      )
  })

export const change = z.object({
  path: safePath,
  kind: z.enum(['A', 'M', 'D']),
  before: gitSHA,
  after: gitSHA,
  mode: z.enum(['100644', '100755']),
})

export const plan = z.object({
  id: z.hash('sha256'),
  project: z.string(),
  owner: ownerName,
  repo: repositoryName,
  ownerID: z.int().positive(),
  repositoryID: z.int().positive(),
  destination: z.enum(['local', 'pullRequest']),
  checkout: z.string().optional(),
  branch: z.string(),
  title: z.string(),
  baseSHA: gitSHA,
  patchSHA256: z.hash('sha256'),
  changes: z.array(change).min(1).max(100),
  validation,
  preparedAt: z.int().positive(),
})

export type Change = z.infer<typeof change>
export type Plan = z.infer<typeof plan>

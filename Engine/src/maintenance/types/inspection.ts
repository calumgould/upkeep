import type { Checks } from '../../integrations/types/tools.ts'
import type { Evidence, Verification } from '../../storage/types/records.ts'
import type { Selection } from '../../storage/types/requests.ts'
import type { findings } from '../dependencies.ts'

import type { Guidance } from './project.ts'

export type Dependency = {
  path: string
  section: string
  name: string
  spec: string
  current: string
  lookup: string
}

export type Update = Dependency & { latest: string; major: boolean; group: string }

export type Snapshot = { checks: Checks; warnings: string[]; audit: ReturnType<typeof findings> }

export type Proposal = {
  base: string
  publish: Record<string, string>
  hash: string
  changes: Update[]
}

export type Inspection = {
  base?: string
  baseline?: Snapshot
  updated?: Snapshot
  changes?: Update[]
  refresh?: string[]
  deferred?: (Update & { reason: string })[]
  reasons?: string[]
  review?: { verdict: string; reason: string }
  focus?: string[]
}

export type Result = {
  base: string
  remote: string
  workflow?: string
  checks: string
  families: string[]
  minimumTests: number
  minimumFiles: number
  evidence: Omit<Evidence, 'next'>
  proposal?: {
    hash: string
    diff: string
    automatic: boolean
    push: (
      guard: () => void,
      committed: (sha: string) => void
    ) => Promise<{ sha: string; deployment: string }>
  }
}

export type Attempt = {
  selection: Selection
  publishing: boolean
  pin: string
  guidance?: Guidance
  family?: string
  verified?: Verification
  expectedBase?: string
}

export type Failure = { families: string[]; evidence?: Omit<Evidence, 'next'> }

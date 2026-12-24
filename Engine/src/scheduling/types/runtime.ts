import type { identity } from '../../maintenance/projects.ts'
import type { Attempt, Failure, Result } from '../../maintenance/types/inspection.ts'
import type { Selection } from '../../storage/types/requests.ts'

export type Runtime = {
  now: () => number
  codes: () => Set<string>
  code: (expected?: string) => string
  job: (install: boolean) => void
  notify: () => void
  running: () => boolean
  revoked: (grant: string) => boolean
  identity: typeof identity
  verifyHead: (plan: Selection, expected: string, publishing: boolean, workflow?: string) => string
  examine: (
    attempt: Attempt,
    failure: Failure,
    accept: (result: Result) => Promise<void>
  ) => Promise<void>
  save: () => void
}

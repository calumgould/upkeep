import type { toolChoices } from '../tools.ts'

export type LocalTools = ReturnType<ReturnType<typeof toolChoices>['select']>

export type Checks = {
  failed: string[]
  passed: string[]
  warnings: string[]
  tests?: { files: number; total: number; passed: number; skipped: number; suite: string }
}

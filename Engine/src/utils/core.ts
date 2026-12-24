import { spawnSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFileSync, renameSync, writeFileSync } from 'node:fs'
import { userInfo } from 'node:os'

type Options = {
  cwd?: string
  env?: Record<string, string>
  input?: string
  seconds?: number
  codes?: number[]
}

export const home = userInfo().homedir
export const node = process.execPath
export const packageName = /^(?:@[a-z0-9][a-z0-9._-]{0,63}\/)?[a-z0-9][a-z0-9._-]{0,127}$/i

export class Blocked extends Error {}

export const check: (condition: unknown, reason: string) => asserts condition = (
  condition,
  reason
) => {
  if (!condition) {
    throw new Blocked(reason)
  }
}

export const object = (value: unknown): Record<string, unknown> => {
  check(typeof value === 'object' && value !== null && !Array.isArray(value), 'Expected a record')

  return value as Record<string, unknown>
}

export const json = (text: string) => {
  try {
    return object(JSON.parse(text))
  } catch {
    throw new Blocked('Invalid JSON record')
  }
}

/** JSON.parse silently discards earlier values when a key occurs twice. */
const uniqueKeys = <T>(text: string, value: T) => {
  let count = 0
  const pending: unknown[] = [value]

  while (pending.length) {
    const item = pending.pop()

    if (item !== null && typeof item === 'object') {
      if (!Array.isArray(item)) {
        count += Object.keys(item).length
      }

      for (const child of Object.values(item)) {
        pending.push(child)
      }
    }
  }

  const strings = text.matchAll(/"(?:[^"\\]|\\.)*"\s*(:)?/g)
  let keys = 0

  for (const match of strings) {
    if (match[1]) {
      keys++
    }
  }

  check(keys === count, 'Duplicate JSON key')

  return value
}

export const uniqueRecord = (text: string) => {
  return uniqueKeys(text, json(text))
}

export const recordArray = (text: string) => {
  const rows: unknown = JSON.parse(text)
  check(Array.isArray(rows), 'Expected an array')

  return uniqueKeys(text, rows.map(object))
}

export const read = (path: string) => {
  return readFileSync(path, 'utf8')
}

export const save = (path: string, value: unknown) => {
  writeFileSync(`${path}.tmp`, JSON.stringify(value, null, 2) + '\n', { mode: 0o600, flush: true })
  renameSync(`${path}.tmp`, path)
}

export const digest = (bytes: string | Buffer) => {
  return createHash('sha256').update(bytes).digest('hex')
}

/** Never include child output, arguments or environment values in diagnostics. */
export const run = (step: string, file: string, args: string[], options: Options = {}) => {
  const result = spawnSync(file, args, {
    cwd: options.cwd ?? '/',
    env: { HOME: home, PATH: '/usr/bin:/bin:/usr/sbin:/sbin', LANG: 'en_US.UTF-8', ...options.env },
    input: options.input ?? '',
    encoding: 'utf8',
    timeout: (options.seconds ?? 90) * 1000,
    killSignal: 'SIGKILL',
    maxBuffer: 12 * 1024 * 1024,
  })

  check(!result.error && result.status !== null, `${step}: timeout or process failure`)
  check((options.codes ?? [0]).includes(result.status), `${step}: exit ${result.status}`)

  return { stdout: result.stdout, stderr: result.stderr, status: result.status }
}

import { lstatSync, readFileSync } from 'node:fs'
import { join } from 'node:path'

import { discoverTools, toolChoices } from './integrations/tools.ts'
import type { LocalTools } from './integrations/types/tools.ts'
import examine, { browseGitHub, identity, verifyHead } from './maintenance/projects.ts'
import parseLock from './maintenance/utils/parseLock.ts'
import automation from './scheduling/automation.ts'
import { busy, installation, launchJob, lock, notify, running } from './scheduling/jobs.ts'
import { emptyState, file, loadState, openRoot, revoked, saveState } from './storage/records.ts'
import type { State } from './storage/types/records.ts'
import parseRequest from './storage/utils/parseRequest.ts'
import { home } from './utils/core.ts'
import { requireSafe, safeMessage, ServiceError } from './utils/errors.ts'

const request = async () => {
  const chunks: Buffer[] = []
  let size = 0

  for await (const chunk of process.stdin) {
    size += chunk.length
    requireSafe(size <= 32_768, 'The Upkeep request is too large.')
    chunks.push(chunk)
  }

  try {
    return parseRequest(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)))
  } catch {
    throw new ServiceError('Check the selected project and maintenance settings in Upkeep.')
  }
}

const main = async () => {
  process.umask(0o077)
  const mode = process.argv[2]

  if (mode === '--parse-lock' && process.argv.length === 3) {
    process.stdout.write(parseLock(readFileSync(0, 'utf8')))

    return
  }

  requireSafe(
    process.argv.length === 3 && (mode === '--app' || mode === '--tick'),
    'Use the installed Upkeep app.'
  )
  const command = mode === '--app' ? await request() : undefined
  const current = installation()

  if (command?.action === 'githubOwner' || command?.action === 'repositories') {
    process.stdout.write(JSON.stringify(browseGitHub(command)))

    return
  }

  const root = join(home, 'Library/Application Support/Upkeep Service')
  const readOnly =
    command?.action === 'identity' || command?.action === 'status' || command?.action === 'details'
  const exists =
    command?.action !== 'identity' &&
    openRoot(
      root,
      command?.action === 'trial' ||
        command?.action === 'preview' ||
        command?.action === 'setSchedule'
    )

  if (!exists && !command) {
    return
  }

  requireSafe(
    exists || command?.action === 'identity' || command?.action === 'status',
    'Check the Upkeep service and refresh its status.'
  )
  let db: ReturnType<typeof lock> | undefined

  if (!readOnly) {
    const path = join(root, 'batch.lock')

    if (lstatSync(path, { throwIfNoEntry: false })) {
      file(path, 64 * 1024)
    }

    try {
      db = lock(root)
    } catch (error) {
      if (!busy(error)) {
        throw error
      }

      if (!command) {
        return
      }

      throw new ServiceError(
        'Another maintenance check may be running. Wait for it to finish and try again.'
      )
    }
  }

  const isRevoked = (grant: string) => revoked(root, grant)
  let loaded: State | undefined
  let response: string | undefined

  try {
    const active = exists && command?.action === 'status' && running(root)
    const state = exists ? loadState(root, Boolean(db), command?.action) : emptyState()
    loaded = state
    const save = () => saveState(root, state)
    let tools: LocalTools | undefined
    const choices = () => {
      requireSafe(
        JSON.stringify(current) === JSON.stringify(installation()),
        'Upkeep changed. Reopen the installed app.'
      )

      return toolChoices(current, discoverTools())
    }

    const verifiedTools = () => {
      requireSafe(tools, 'Check the installed maintenance tools.')

      return tools
    }

    const service = automation(state, {
      now: Date.now,
      save,
      revoked: isRevoked,
      running: () => active || running(root),
      codes: () => choices().codes,
      code: (expected) => {
        tools = choices().select(expected)

        return tools.code
      },
      job: (install) => launchJob(install, state, current, save),
      identity,
      examine: async (...args) => await examine(verifiedTools(), ...args),
      verifyHead: (...args) => verifyHead(verifiedTools(), ...args),
      notify,
    })

    if (!command) {
      await service.tick()

      return
    }

    response = JSON.stringify(await service.app(command))
    requireSafe(
      Buffer.byteLength(response) < 8 * 1024 * 1024,
      'The Upkeep response is too large. Check the local reports.'
    )
  } finally {
    try {
      if (db && loaded?.grants.some((item) => isRevoked(item.grant))) {
        loadState(root, true)
      }
    } finally {
      db?.close()
    }
  }

  process.stdout.write(response)
}

try {
  await main()
} catch (error) {
  if (process.argv[2] === '--tick') {
    notify()
  } else if (process.argv[2] !== '--parse-lock') {
    process.stdout.write(JSON.stringify({ error: safeMessage(error) }))
  }

  process.exitCode = 1
}

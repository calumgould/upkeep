import { execFileSync } from 'node:child_process'
import {
  lstatSync,
  mkdtempDisposableSync,
  readFileSync,
  realpathSync,
  writeFileSync,
} from 'node:fs'
import { join } from 'node:path'

import { z } from 'zod'

import { piModels } from '#src/agents/piModels'
import { containerCLI, image } from '#src/integrations/container'
import { githubOwner } from '#src/integrations/github'
import { PreviewError } from '#src/utils/errors'
import { findTool } from '#src/utils/tools'

const inspect = (...args: string[]) =>
  execFileSync(containerCLI, args, {
    cwd: '/',
    env: { HOME: '/', PATH: '/usr/bin:/bin' },
    stdio: ['ignore', 'pipe', 'pipe'],
    encoding: 'utf8',
    timeout: 5000,
    killSignal: 'SIGKILL',
    maxBuffer: 1024 * 1024,
  })

const succeeds = (check: () => unknown) => {
  try {
    check()

    return true
  } catch {
    return false
  }
}

const checkPi = () => {
  let piVersion

  try {
    const pi = findTool('pi')
    piVersion = pi.version

    const catalog = piModels(pi.path)

    return { piVersion, catalog }
  } catch (error) {
    const piError = error instanceof PreviewError ? error.message : 'Couldn’t check the Pi catalog.'

    return { piVersion, piError }
  }
}

export const buildImage = () => {
  const source = join(import.meta.dirname, '../Setup/Containerfile')
  const stat = lstatSync(source)

  if (realpathSync(source) !== source || !stat.isFile() || stat.nlink !== 1 || stat.size > 65_536) {
    throw new PreviewError('Reinstall Upkeep to restore the bundled Containerfile.')
  }

  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-build-')
  const file = join(scratch.path, 'Containerfile')
  writeFileSync(file, readFileSync(source), { flag: 'wx', mode: 0o600 })

  try {
    execFileSync(
      containerCLI,
      ['build', '--progress', 'plain', '--tag', image, '--file', file, scratch.path],
      {
        cwd: scratch.path,
        env: { HOME: scratch.path, PATH: '/usr/bin:/bin' },
        stdio: 'ignore',
        timeout: 15 * 60_000,
        killSignal: 'SIGKILL',
      }
    )
    inspect('image', 'inspect', image)
  } catch {
    throw new PreviewError(
      'Couldn’t build the image. Check Apple Container, your connection and available disk space.'
    )
  }

  return { image: true }
}

const checkSetup = () => {
  const githubInstalled = succeeds(() => findTool('gh'))
  const github = githubInstalled && succeeds(() => githubOwner(10_000))
  const containerInstalled = succeeds(() => inspect('--version'))

  const container = succeeds(() => {
    const status = inspect('system', 'status', '--format', 'json')

    z.object({ status: z.literal('running') }).parse(JSON.parse(status))
  })

  const localImage = succeeds(() => inspect('image', 'inspect', image))

  return {
    node: process.version,
    githubInstalled,
    github,
    containerInstalled,
    container,
    image: localImage,
    ...checkPi(),
  }
}

export default checkSetup

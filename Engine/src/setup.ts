import { execFileSync } from 'node:child_process'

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

const checkSetup = () => {
  const github = succeeds(() => githubOwner(10_000))

  const container = succeeds(() => {
    const status = inspect('system', 'status', '--format', 'json')

    z.object({ status: z.literal('running') }).parse(JSON.parse(status))
  })

  const localImage = succeeds(() => inspect('image', 'inspect', image))

  return { node: process.version, github, container, image: localImage, ...checkPi() }
}

export default checkSetup

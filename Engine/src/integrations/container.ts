import { execFileSync } from 'node:child_process'
import { randomUUID } from 'node:crypto'

import { messageFor, PreviewError } from '#src/utils/errors'

export const containerCLI = '/usr/local/bin/container'
export const image = 'node:26-bookworm'

// The archive goes over stdin. The container has no host mounts or credentials.
const previewInContainer = <T>(scratch: string, archive: Buffer, task: (name: string) => T) => {
  const name = `upkeep-${randomUUID()}`

  const run = (args: string[], input?: Buffer) => {
    try {
      return execFileSync(containerCLI, args, {
        env: { HOME: scratch, PATH: '/usr/bin:/bin' },
        cwd: scratch,
        input,
        stdio: ['pipe', 'pipe', 'pipe'],
        encoding: 'utf8',
        timeout: 90_000,
        maxBuffer: 4 * 1024 * 1024,
      })
    } catch {
      if (args[0] === 'image') {
        throw new PreviewError(
          `Check Apple Container. Run container system start and container image pull ${image}.`
        )
      }

      throw new PreviewError(
        'Apple Container could not run the preview. Check the service and project size.'
      )
    }
  }

  const exec = ['exec', '-w', '/tmp/work', name]

  const git = (...args: string[]) =>
    run([...exec, 'git', '-c', 'core.hooksPath=/dev/null', ...args])

  run(['image', 'inspect', image])

  let started = false
  let result

  const remove = (failure?: string) => {
    try {
      run(['delete', '--force', name])
    } catch {
      if (started) {
        const warning = `Upkeep couldn’t remove ${name}. Check Apple Container.`

        throw new PreviewError(failure ? `${failure} ${warning}` : warning)
      }
    }
  }

  try {
    run([
      'run',
      '--progress',
      'none',
      '--rm',
      '--detach',
      '--name',
      name,
      '--user',
      'node',
      '--cap-drop',
      'ALL',
      '--init',
      '--cpus',
      '6',
      '--memory',
      '6G',
      '--ulimit',
      'nproc=512',
      '-e',
      'CI=1',
      '-e',
      'PATH=/home/node/.local/bin:/usr/local/bin:/usr/bin:/bin',
      '-e',
      'COREPACK_ENABLE_AUTO_PIN=0',
      '-e',
      'COREPACK_ENABLE_DOWNLOAD_PROMPT=0',
      '-e',
      'EXPO_NO_TELEMETRY=1',
      image,
      'sleep',
      '1800',
    ])

    started = true

    run([
      'exec',
      '-w',
      '/home/node',
      name,
      'sh',
      '-c',
      'timeout 60s npm install --global --prefix /home/node/.local --ignore-scripts --no-fund --no-audit --fetch-retries 1 corepack@0.37.0 && corepack enable || true',
    ])

    run(['exec', name, 'mkdir', '/tmp/work'])

    run(
      [
        'exec',
        '-i',
        '-w',
        '/tmp/work',
        name,
        'tar',
        '-xzf',
        '-',
        '--strip-components=1',
        '--no-same-owner',
        '--exclude=.git',
        '--exclude=node_modules',
        '--exclude=.env',
        '--exclude=.env.*',
        '--exclude=.npmrc',
        '--exclude=.netrc',
        '--exclude=.ssh',
        '--exclude=.aws',
        '--exclude=*.pem',
        '--exclude=*.key',
      ],
      archive
    )

    git('init', '--quiet', '--initial-branch=main')
    git('add', '--force', '--all')

    git(
      '-c',
      'user.name=Upkeep',
      '-c',
      'user.email=upkeep@example.invalid',
      'commit',
      '--quiet',
      '--allow-empty',
      '-m',
      'chore: record preview baseline'
    )

    const base = git('rev-parse', 'HEAD').trim()

    run([...exec, 'sh', '-c', 'echo node_modules/ >> .git/info/exclude'])

    const response = task(name)

    git('add', '--all')

    const diff = git('diff', '--cached', '--no-ext-diff', '--no-textconv', '--no-color', base, '--')

    result = { response, diff }
  } catch (error) {
    remove(messageFor(error))
    throw error
  }

  remove()

  return result
}

export default previewInContainer

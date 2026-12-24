import { randomUUID } from 'node:crypto'
import { chmodSync, copyFileSync, existsSync, mkdirSync, readFileSync } from 'node:fs'
import { join } from 'node:path'
import { stripVTControlCharacters } from 'node:util'

import { yarnPin } from '../maintenance/dependencies.ts'
import type { Project } from '../maintenance/types/project.ts'
import type { Run } from '../types/run.ts'
import { check, digest, home, json, object, read, uniqueRecord } from '../utils/core.ts'

import type { Checks, LocalTools } from './types/tools.ts'

type Docker = LocalTools['runDocker']

type Box = (step: string, args: string[], codes?: number[]) => ReturnType<Run>

const context = ['--context', 'desktop-linux']
const yarn = '/tools/yarn'

export const manualChecks = (project: Project, scripts: Record<string, unknown>) => {
  const names = ['typecheck', 'lint', 'format:check', 'test']

  if (project.preset === 'react') {
    names.push('build')
  }

  const available = names.filter(
    (name) => typeof scripts[name] === 'string' && scripts[name].trim()
  )
  check(available.length || project.preset === 'expo', 'No supported project checks')

  return available
}

export const toolchain = (project: Project, source: string) => {
  const { pins } = project
  const nvmrc = join(source, '.nvmrc')
  const manifest = join(source, 'package.json')
  check(
    existsSync(nvmrc) && existsSync(manifest) && existsSync(join(source, 'yarn.lock')),
    'Expected .nvmrc, package.json and yarn.lock'
  )
  const node = read(nvmrc).trim()
  const { packageManager: manager, scripts } = uniqueRecord(read(manifest))
  check(
    /^(24(?:\.21\.0)?|26(?:\.15\.1)?)$/.test(node) && (!pins || node === pins.node),
    'Expected a supported Node 24 or 26 pin'
  )
  const { version, hash } = yarnPin(project, manager)
  const image = node.startsWith('26')
    ? 'node@sha256:46b1474ea201f33d5e7e48161021d9951de265d886ec0e638ebfb430ac3e84be'
    : 'node@sha256:3d27e5c11e5786e309ec3e03f93ae536eb36e6e5eb3714d5eb3300a36157add0'
  const checks = pins?.fullSuite ? [] : manualChecks(project, object(scripts ?? {}))

  return { version, hash, image, checks }
}

const verifyDocker = (docker: Docker) => {
  const config = join(home, '.docker/config.json')
  check(!existsSync(config) || !json(read(config)).proxies, 'Docker would inject proxy settings')
  const endpoint = docker('Docker context', [
    ...context,
    'context',
    'inspect',
    'desktop-linux',
    '--format',
    '{{.Endpoints.docker.Host}}',
  ])
  check(
    endpoint.stdout.trim() === `unix://${home}/.docker/run/docker.sock`,
    'Expected local Docker Desktop'
  )
}

export const tools = (project: Project, scratch: string, source: string, docker: Docker) => {
  const { version, hash, image, checks } = toolchain(project, source)
  const dir = join(scratch, 'tools')
  mkdirSync(dir)
  copyFileSync(join(home, `.cache/node/corepack/v1/yarn/${version}/yarn.js`), join(dir, 'yarn'))
  check(digest(readFileSync(join(dir, 'yarn'))) === hash, 'Unexpected Yarn binary')
  chmodSync(join(dir, 'yarn'), 0o755)

  verifyDocker(docker)

  return { dir, image, version, checks, docker }
}

export const dockerReady = (docker: Docker) => {
  verifyDocker(docker)
  docker('Docker Desktop readiness', [...context, 'info', '--format', '{{.ServerVersion}}'], {
    seconds: 20,
  })
}

/** Only the script-free resolver can write the cache. The build gets a new container and no network. */
const container = <T>(
  scratch: string,
  tool: ReturnType<typeof tools>,
  input: string,
  phase: 'baseline' | 'candidate',
  online: boolean,
  task: (box: Box) => T
) => {
  const { docker } = tool
  const id = `upkeep-${randomUUID()}`
  const cache = join(scratch, `${phase}-cache`)
  mkdirSync(cache, { recursive: true })
  const mounts = [
    '--mount',
    `type=bind,src=${tool.dir},dst=/tools,readonly`,
    '--mount',
    `type=bind,src=${input},dst=/input,readonly`,
    '--mount',
    `type=bind,src=${cache},dst=/cache${online ? '' : ',readonly'}`,
  ]

  const env = [
    'HOME=/tmp/home',
    'CI=1',
    'PATH=/tools:/usr/local/bin:/usr/bin:/bin',
    'NO_COLOR=1',
    'YARN_IGNORE_PATH=1',
    'YARN_RC_FILENAME=.maintenance.yml',
    'YARN_ENABLE_TELEMETRY=0',
    'YARN_ENABLE_GLOBAL_CACHE=0',
    'YARN_CACHE_FOLDER=/cache',
    'YARN_ENABLE_MIRROR=0',
    `YARN_ENABLE_NETWORK=${online ? 1 : 0}`,
    `YARN_ENABLE_SCRIPTS=${online ? 0 : 1}`,
    'npm_config_nodedir=/usr/local',
    'EXPO_OFFLINE=1',
    'EXPO_NO_TELEMETRY=1',
  ]

  const exec: Box = (step, args, codes) =>
    docker(step, [...context, 'exec', '-w', '/tmp/work', id, ...args], { seconds: 600, codes })

  try {
    docker('Start isolated container', [
      ...context,
      'run',
      '--name',
      id,
      '--pull=never',
      '--detach',
      '--init',
      '--rm',
      '--network',
      online ? 'bridge' : 'none',
      '--user',
      'node',
      '--cap-drop=ALL',
      '--security-opt=no-new-privileges',
      '--pids-limit=512',
      '--memory=6g',
      '--cpus=6',
      ...mounts,
      ...env.flatMap((value) => ['-e', value]),
      tool.image,
      'sleep',
      '2400',
    ])
    const info = json(
      docker('Check container isolation', [...context, 'inspect', '--format', '{{json .}}', id])
        .stdout
    )
    const host = object(info.HostConfig)
    const config = object(info.Config)
    check(
      config.User === 'node' &&
        host.Privileged === false &&
        host.NetworkMode === (online ? 'bridge' : 'none'),
      'Docker isolation failed'
    )
    check(
      Array.isArray(host.CapDrop) &&
        host.CapDrop.includes('ALL') &&
        Array.isArray(host.SecurityOpt) &&
        host.SecurityOpt.includes('no-new-privileges'),
      'Docker restrictions missing'
    )
    check(
      Array.isArray(info.Mounts) && info.Mounts.length === mounts.length / 2,
      'Unexpected Docker mounts'
    )

    for (const mount of info.Mounts.map(object)) {
      check(
        mount.Type === 'bind' && mount.RW === (online && mount.Destination === '/cache'),
        'Unexpected writable mount'
      )
    }

    docker('Create disposable working copy', [
      ...context,
      'exec',
      id,
      'cp',
      '-R',
      '/input',
      '/tmp/work',
    ])
    exec('Use trusted Yarn settings', ['cp', '/tools/settings', '/tmp/.maintenance.yml'])
    check(
      exec('Yarn version', [yarn, '--version']).stdout.trim() === tool.version,
      'Wrong Yarn version'
    )

    return task(exec)
  } finally {
    docker('Remove owned container', [...context, 'rm', '-f', id], { seconds: 45 })
  }
}

export const warningsFor = (name: string, output: string) => {
  const lines = stripVTControlCharacters(output).split(/[\r\n]+/)

  return lines
    .filter((line) => /warn(?:ing)?s?\b|deprecated|YN00(?:02|60|66|86)|⚠/i.test(line))
    .map((line) => {
      const code = line.match(/YN\d{4}/)?.[0] ?? 'warning'

      return `${name}:${code}:${digest(line.trim())}`
    })
}

export const resolve = (
  scratch: string,
  tool: ReturnType<typeof tools>,
  input: string,
  names: string[],
  refresh: string[] = []
) => {
  const baseline = names.length > 0
  const phase = baseline ? 'baseline' : 'candidate'

  return container(scratch, tool, input, phase, true, (exec) => {
    const warnings: string[] = []

    if (refresh.length) {
      check(!baseline, 'Cannot refresh the baseline')
      const update = exec('Refresh affected ranges', [
        yarn,
        'up',
        '-R',
        '--mode=skip-build',
        ...refresh,
      ])
      warnings.push(...warningsFor('refresh', `${update.stdout}\n${update.stderr}`))
    }

    const install = exec('Resolve dependencies', [
      yarn,
      'install',
      baseline ? '--immutable' : '--no-immutable',
      '--mode=skip-build',
      '--json',
    ])
    const installWarnings = install.stdout
      .trim()
      .split('\n')
      .map(json)
      .filter((line) => line.type === 'warning')
      .map((line) => {
        check(
          typeof line.displayName === 'string' && /^YN\d{4}$/.test(line.displayName),
          'Invalid Yarn warning'
        )
        check(typeof line.data === 'string', 'Invalid Yarn diagnostic')

        return `${line.displayName}:${digest(line.data)}`
      })
    warnings.push(...installWarnings, ...warningsFor('resolver', install.stderr))
    const lock = exec('Read resolved lock', ['/bin/cat', 'yarn.lock']).stdout
    const audit = exec(
      'Yarn audit',
      [yarn, 'npm', 'audit', '--all', '--recursive', '--json'],
      [0, 1]
    )
    const latest = new Map<string, string>()
    const recent = new Set<string>()

    if (baseline) {
      const result = exec('Find public releases', [
        yarn,
        'npm',
        'info',
        ...names.map((name) => `${name}@latest`),
        '--fields',
        'version,time',
        '--json',
      ])

      for (const line of result.stdout.trim().split('\n').map(json)) {
        check(
          typeof line.name === 'string' &&
            names.includes(line.name) &&
            typeof line.version === 'string' &&
            /^\d+\.\d+\.\d+$/.test(line.version),
          'Invalid public release'
        )
        const published = object(line.time)[line.version]
        check(
          typeof published === 'string' && Number.isFinite(Date.parse(published)),
          'Missing release date'
        )

        if (Date.now() - Date.parse(published) < 24 * 60 * 60 * 1000) {
          recent.add(line.name)
        }

        latest.set(line.name, line.version)
      }

      check(latest.size === names.length, 'Incomplete release lookup')
    }

    return { lock, warnings, audit, latest, recent }
  })
}

// Keep script output on stderr. Docker must succeed and the wrapper must report the exit code.
export const projectCheck = (exec: Box, name: string, args: string[]) => {
  const { stdout, stderr, status } = exec(name, [
    '/bin/sh',
    '-c',
    '"$@" >&2; printf "%s" "$?"',
    'check',
    ...args,
  ])
  check(
    status === 0 && /^\d{1,3}$/.test(stdout) && Number(stdout) <= 255,
    'Missing project check result'
  )

  return { status: Number(stdout), stdout: '', stderr }
}

export const validate = (
  project: Project,
  scratch: string,
  tool: ReturnType<typeof tools>,
  source: string,
  files: string[],
  phase: 'baseline' | 'candidate'
) => {
  return container(scratch, tool, source, phase, false, (exec) => {
    const result: Checks = { failed: [], passed: [], warnings: [] }
    const native = project.preset === 'expo'
    const execute = (name: string, args: string[]) => {
      const { status, stdout, stderr } =
        project.pins?.fullSuite || name === 'immutable install'
          ? exec(name, args, [0, 1, 2])
          : projectCheck(exec, name, args)
      const ok = status === 0
      const list = ok ? result.passed : result.failed
      list.push(name)

      result.warnings.push(...warningsFor(name, `${stdout}\n${stderr}`))

      return ok
    }

    check(
      execute('immutable install', [yarn, 'install', '--immutable', '--immutable-cache']),
      'Offline immutable install failed'
    )

    if (!project.pins?.fullSuite) {
      for (const name of tool.checks) {
        execute(name, [yarn, 'run', name])
      }

      if (native) {
        execute('offline Expo compatibility', [yarn, 'run', '-B', 'expo', 'install', '--check'])
      }

      return result
    }

    for (const name of ['typecheck', 'lint', 'format:check']) {
      execute(name, [yarn, name])
    }

    const options = native ? ['--runInBand', '--json'] : ['--reporter=json']

    if (execute('test', [yarn, 'test', ...options, '--outputFile=/tmp/tests.json'])) {
      const tests = json(exec('Read test results', ['/bin/cat', '/tmp/tests.json']).stdout)
      const { numTotalTests: total, numPassedTests: passed, testResults } = tests
      check(
        typeof total === 'number' && typeof passed === 'number' && Array.isArray(testResults),
        'Missing test summary'
      )

      const assertions = testResults.map(object).flatMap(({ status, assertionResults }) => {
        check(
          status === 'passed' && Array.isArray(assertionResults) && assertionResults.length,
          'Incomplete test file'
        )

        return assertionResults.map(object)
      })
      check(
        assertions.length === total && assertions.every((item) => item.status === 'passed'),
        'Incomplete test results'
      )

      const names = testResults
        .map((item) => {
          const { name } = object(item)
          check(typeof name === 'string', 'Missing test path')

          return name.replace(/^\/tmp\/work\//, '')
        })
        .sort()
      result.tests = {
        files: names.length,
        total,
        passed,
        skipped: total - passed,
        suite: digest(JSON.stringify(names)),
      }

      if (
        passed < 1 ||
        total !== passed ||
        tests.success !== true ||
        JSON.stringify(names) !== JSON.stringify(files)
      ) {
        result.failed.push('test coverage')
      }
    }

    if (project.pins.databaseCheck) {
      execute('db:check', [yarn, 'db:check'])
    }

    if (native) {
      execute('offline Expo compatibility', [yarn, 'run', '-B', 'expo', 'install', '--check'])
    } else {
      execute('build', [yarn, 'build'])
    }

    return result
  })
}

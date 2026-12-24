import { createHash } from 'node:crypto'
import { accessSync, constants, lstatSync, readFileSync, readdirSync, realpathSync } from 'node:fs'
import type { Stats } from 'node:fs'
import { dirname, join } from 'node:path'

import type { JobReceipt } from '../storage/types/records.ts'
import type { Run } from '../types/run.ts'
import { check, digest, home, node, object, read, run, uniqueRecord } from '../utils/core.ts'
import { requireSafe, ServiceError } from '../utils/errors.ts'
import stableVersion from '../utils/stableVersion.ts'

type Locations = { root: string; home: string }

type Candidates = ReturnType<typeof discoverTools>

type Binary = ReturnType<typeof executable>

type Options = Parameters<Run>[3]

const system = { root: '/', home }
const prefixes = ['opt/homebrew', 'usr/local']
const stable = /^(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)\.(?:0|[1-9]\d*)$/

const trusted = (stat: Stats, adminDirectory = false) => {
  const admin = adminDirectory && stat.isDirectory() && stat.gid === 80
  check(
    (stat.uid === 0 || stat.uid === process.getuid?.()) &&
      (stat.mode & (admin ? 0o002 : 0o022)) === 0 &&
      (!stat.isFile() || (stat.mode & 0o6000) === 0),
    'Unsafe tool permissions'
  )
}

const directory = (path: string, { root }: Locations) => {
  check(path === root || path.startsWith(join(root, '/')), 'Unexpected tool path')
  let current = path

  while (true) {
    const stat = lstatSync(current)
    check(stat.isDirectory(), 'Unexpected tool directory')
    const brew = prefixes.some(
      (prefix) => current === join(root, prefix) || current.startsWith(join(root, prefix, '/'))
    )
    trusted(stat, brew || (stat.uid === 0 && current === join(root, 'Applications')))

    if (current === root) {
      return
    }

    current = dirname(current)
  }
}

// launchd and Git can start a tool later, outside the process that verified it.
export const binaryPreflight = [
  '[ -f "$toolPath" ] && [ -x "$toolPath" ] && [ ! -L "$toolPath" ]',
  'dir="${toolPath%/*}"',
  '(cd "$dir" && [ "$(pwd -P)" = "$dir" ])',
  'user=$(/usr/bin/id -u)',
  [
    'while :; do',
    '[ -d "$dir" ] && [ ! -L "$dir" ] || exit 1;',
    'owner=$(/usr/bin/stat -f %u "$dir") || exit 1;',
    '[ "$owner" = 0 ] || [ "$owner" = "$user" ] || exit 1;',
    'mode=$(/usr/bin/stat -f %Lp "$dir") || exit 1;',
    'mask=022;',
    'case "$dir" in',
    '/opt/homebrew|/opt/homebrew/*|/usr/local|/usr/local/*)',
    '[ "$(/usr/bin/stat -f %g "$dir")" = 80 ] && mask=002;;',
    'esac;',
    '[ "$((0$mode & mask))" -eq 0 ] || exit 1;',
    '[ "$dir" = / ] && break;',
    'dir="${dir%/*}"; dir="${dir:-/}";',
    'done',
  ].join(' '),
  'owner=$(/usr/bin/stat -f %u "$toolPath")',
  '{ [ "$owner" = 0 ] || [ "$owner" = "$user" ]; }',
  'mode=$(/usr/bin/stat -f %Lp "$toolPath") && [ "$((0$mode & 06022))" -eq 0 ]',
  'binary=$(/usr/bin/shasum -a 256 < "$toolPath")',
  '[ "${binary%% *}" = "$expected" ]',
].join(' && ')

const regular = (path: string) => {
  const stat = lstatSync(path)
  trusted(stat)
  check(stat.isFile() && stat.size > 0 && stat.size <= 512 * 1024 * 1024, 'Invalid tool file')
}

const nvm = (locations: Locations) => {
  const folder = join(locations.home, '.nvm/versions/node')

  try {
    directory(folder, locations)

    return readdirSync(folder)
      .filter((name) => name.startsWith('v') && stable.test(name.slice(1)))
      .sort((a, b) => b.localeCompare(a, 'en', { numeric: true }))
      .map((name) => join(folder, name))
  } catch {
    return []
  }
}

const approved = (path: string, name: string, locations: Locations) => {
  const { root } = locations

  if (path === join(root, 'usr/bin', name)) {
    return true
  }

  if (
    name === 'docker' &&
    path === join(root, 'Applications/Docker.app/Contents/Resources/bin/docker')
  ) {
    return true
  }

  if (name === 'node' && nvm(locations).some((prefix) => path === join(prefix, 'bin/node'))) {
    return true
  }

  return prefixes.some((prefix) => {
    if (path === join(root, prefix, 'bin', name)) {
      return true
    }

    const cellar = join(root, prefix, 'Cellar', '/')
    const [formula, version] = path.slice(cellar.length).split('/')
    const names = name === 'node' ? ['node', 'node@24', 'node@26'] : [name]

    return (
      names.includes(formula) &&
      /^\d+\.\d+\.\d+(?:_\d+)?$/.test(version) &&
      path === join(cellar, formula, version, 'bin', name)
    )
  })
}

const executable = (path: string, name: string, locations: Locations) => {
  directory(dirname(path), locations)
  const file = realpathSync(path)
  check(approved(file, name, locations), 'Unexpected tool location')
  directory(dirname(file), locations)
  regular(file)
  accessSync(file, constants.X_OK)

  return { path: file, hash: digest(readFileSync(file)) }
}

export const hostNode = (path = node, version = process.versions.node, locations = system) => {
  try {
    const { major, minor } = stableVersion(version)
    check((major === 24 && minor >= 12) || major === 26, 'Unsupported Node version')
    const binary = executable(path, 'node', locations)
    check(binary.path === path, 'Expected the resolved Node executable')

    return binary
  } catch {
    throw new ServiceError(
      'Use a stable Node 24.12 or later in the 24 series, or Node 26. Check its location and permissions.'
    )
  }
}

const first = <T>(paths: string[], verify: (path: string) => T, message: string) => {
  for (const path of paths) {
    try {
      return verify(path)
    } catch {
      // Other standard locations can contain a compatible installation.
    }
  }

  throw new ServiceError(message)
}

const binaries = (name: 'gh' | 'docker', locations: Locations) => {
  const paths = [...prefixes, 'usr'].map((prefix) => join(locations.root, prefix, 'bin', name))

  if (name === 'docker') {
    paths.unshift(join(locations.root, 'Applications/Docker.app/Contents/Resources/bin/docker'))
    paths.push(join(locations.home, '.docker/bin/docker'))
  }

  const found = new Map<string, ReturnType<typeof executable>>()

  for (const path of paths) {
    try {
      const binary = executable(path, name, locations)
      found.set(binary.path, binary)
    } catch {
      continue
    }
  }

  requireSafe(
    found.size,
    name === 'gh'
      ? 'Install GitHub CLI 2.40 or later in the 2 series. Check its location and permissions.'
      : 'Install Docker Desktop with Docker CLI 24 or later. Check its location and permissions.'
  )

  return [...found.values()]
}

const piPackage = (path: string, name: string, locations: Locations) => {
  directory(path, locations)
  const file = join(path, 'package.json')
  regular(file)
  const pkg = uniqueRecord(read(file))
  check(pkg.name === name && typeof pkg.version === 'string', 'Unexpected Pi package')
  const { major, minor } = stableVersion(pkg.version)

  return { version: pkg.version, major, minor, bin: pkg.bin }
}

// Include imported code, not just the version printed by the CLI.
const packageDigest = (root: string) => {
  const hash = createHash('sha256')
  const visit = (dir: string) => {
    for (const name of readdirSync(dir).sort()) {
      if (name === '.bin') {
        continue
      }

      const path = join(dir, name)
      const stat = lstatSync(path)
      trusted(stat)

      if (stat.isDirectory()) {
        visit(path)
      } else {
        check(stat.isFile(), 'Unexpected Pi package link')

        if (/\.(?:[cm]?js|json|node|wasm)$/.test(name)) {
          hash.update(path + '\0' + digest(readFileSync(path)))
        }
      }
    }
  }

  visit(root)

  return hash.digest('hex')
}

export const piInstallation = (locations = system) => {
  const roots = [...prefixes.map((prefix) => join(locations.root, prefix)), ...nvm(locations)]

  return first(
    roots,
    (prefix) => {
      const dir = join(prefix, 'lib/node_modules/@earendil-works/pi-coding-agent')
      const agent = piPackage(dir, '@earendil-works/pi-coding-agent', locations)
      const modules = join(dir, 'node_modules')
      const sdk = join(modules, '@earendil-works/pi-ai')
      const ai = piPackage(sdk, '@earendil-works/pi-ai', locations)
      const entry = object(agent.bin).pi
      check(
        agent.major === 1 &&
          agent.minor === 11 &&
          ai.version === agent.version &&
          typeof entry === 'string' &&
          /^(?:\.\/)?dist\/(?:bundle\/)?cli\.js$/.test(entry),
        'Unsupported Pi version'
      )
      const cli = join(dir, entry)
      const dist = join(sdk, 'dist')

      for (const file of [
        cli,
        ...['api/openai-codex-responses.js', 'providers/all.js', 'utils/transcript.js'].map(
          (name) => join(dist, name)
        ),
      ]) {
        directory(dirname(file), locations)
        regular(file)
      }

      accessSync(cli, constants.X_OK)

      return { cli, dist, version: agent.version, hash: packageDigest(dir) }
    },
    'Install Pi 1.11.x globally with npm, including the matching pi-ai module. Check the installation permissions.'
  )
}

export const discoverTools = (locations = system) => {
  const gh = binaries('gh', locations)
  const docker = binaries('docker', locations)
  const pi = piInstallation(locations)

  return { gh, docker, pi, locations }
}

const verifyBinary = (name: 'gh' | 'docker' | 'node', expected: Binary, locations: Locations) => {
  try {
    const actual = executable(expected.path, name, locations)
    check(actual.path === expected.path && actual.hash === expected.hash, 'Tool changed')
  } catch {
    throw new ServiceError(
      `The ${name} executable changed. Check its installation and run a new trial.`
    )
  }
}

const compatible = (name: 'gh' | 'docker', tools: Binary[], locations: Locations, command: Run) => {
  const message =
    name === 'gh'
      ? 'Use GitHub CLI 2.40 or later in the 2 series.'
      : 'Use Docker Desktop with Docker CLI 24 or later.'

  for (const tool of tools) {
    verifyBinary(name, tool, locations)

    try {
      const { stdout, status } = command('Check tool version', tool.path, ['--version'], {
        seconds: 10,
        env: {
          HOME: '/var/empty',
          GH_CONFIG_DIR: '/var/empty',
          DOCKER_CONFIG: '/var/empty',
          GH_NO_UPDATE_NOTIFIER: '1',
          GH_PROMPT_DISABLED: '1',
        },
      })
      const pattern =
        name === 'gh' ? /^gh version ([\d.]+)(?: |\n|$)/ : /^Docker version ([\d.]+)(?:,|\n|$)/
      const { major, minor } = stableVersion(stdout.match(pattern)?.[1] ?? '')

      if (status === 0 && (name === 'gh' ? major === 2 && minor >= 40 : major >= 24)) {
        return tool
      }
    } catch {
      continue
    } finally {
      verifyBinary(name, tool, locations)
    }
  }

  throw new ServiceError(message)
}

export const checkVersions = (tools: Candidates, command: Run = run) => {
  return {
    gh: compatible('gh', tools.gh, tools.locations, command),
    docker: compatible('docker', tools.docker, tools.locations, command),
  }
}

export const githubReader = (command: Run = run, locations = system) => {
  const gh = compatible('gh', binaries('gh', locations), locations, command)
  const github: Run = (step, file, args, options) => {
    verifyBinary('gh', gh, locations)
    requireSafe(file === gh.path, 'Check the GitHub CLI installation.')

    return command(step, file, args, options)
  }

  return { gh, github }
}

export const toolChoices = (receipt: JobReceipt, candidates: Candidates) => {
  const { locations, pi } = candidates
  const inventory = digest(JSON.stringify([receipt, candidates]))
  const codeFor = (gh: Binary, docker: Binary) => digest(JSON.stringify([inventory, gh, docker]))
  const choices = new Map<string, Candidates>()

  // Status can recognise each trial's exact pair without executing any candidate.
  for (const gh of candidates.gh) {
    for (const docker of candidates.docker) {
      choices.set(codeFor(gh, docker), { ...candidates, gh: [gh], docker: [docker] })
    }
  }

  const select = (expected?: string, command: Run = run) => {
    const available = expected === undefined ? candidates : choices.get(expected)
    requireSafe(available, 'Upkeep or a tool changed. Disable maintenance and run a new trial.')
    const { gh, docker } = checkVersions(available, command)
    const github: Run = (step, file, args, options) => {
      verifyBinary('gh', gh, locations)

      if (file === '/usr/bin/git') {
        requireSafe(options?.env?.UPKEEP_GH === gh.path, 'Check the GitHub credential helper.')

        return command(step, file, args, {
          ...options,
          env: { ...options.env, UPKEEP_GH_HASH: gh.hash },
        })
      }

      requireSafe(file === gh.path, 'Check the GitHub CLI installation.')

      return command(step, file, args, options)
    }

    const runDocker = (step: string, args: string[], options?: Options) => {
      verifyBinary('docker', docker, locations)

      return command(step, docker.path, args, options)
    }

    // Keep untrusted YAML parsing under the command timeout and output limit.
    const parseLock = (input: string) => {
      verifyBinary('node', { path: receipt.node, hash: receipt.nodeHash }, locations)
      const entry = join(import.meta.dirname, 'index.mjs')

      return command('Parse Yarn lock', receipt.node, [entry, '--parse-lock'], { input }).stdout
    }

    const runPi = (step: string, entry: 'cli' | 'review', args: string[], options?: Options) => {
      const actual = piInstallation(locations)
      requireSafe(
        actual.hash === pi.hash,
        'Pi changed. Check its installation and run a new trial.'
      )
      const path = entry === 'review' ? join(import.meta.dirname, 'codex.mjs') : pi.cli
      verifyBinary('node', { path: receipt.node, hash: receipt.nodeHash }, locations)

      return command(step, receipt.node, [path, ...args], options)
    }

    return { code: codeFor(gh, docker), gh, github, runDocker, parseLock, runPi, pi }
  }

  return { codes: new Set(choices.keys()), select }
}

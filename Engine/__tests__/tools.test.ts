import assert from 'node:assert/strict'
import {
  chmodSync,
  chownSync,
  mkdirSync,
  mkdtempSync,
  realpathSync,
  renameSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs'
import { tmpdir, userInfo } from 'node:os'
import { dirname, join } from 'node:path'
import test from 'node:test'
import type { TestContext } from 'node:test'

import github from '../src/integrations/github.ts'
import {
  checkVersions,
  discoverTools,
  githubReader,
  hostNode,
  piInstallation,
  toolChoices,
} from '../src/integrations/tools.ts'
import { browseGitHub, personalCommands } from '../src/maintenance/projects.ts'
import parseRequest, { parseCommand } from '../src/storage/utils/parseRequest.ts'
import type { Run } from '../src/types/run.ts'
import { digest, run } from '../src/utils/core.ts'

const fixture = (t: TestContext) => {
  const root = mkdtempSync(join(realpathSync(tmpdir()), 'upkeep-install-'))
  t.after(() => rmSync(root, { recursive: true, force: true }))
  const home = join(root, 'Users/example')
  const locations = { root, home }
  const write = (path: string, content = 'synthetic') => {
    mkdirSync(dirname(path), { recursive: true })
    writeFileSync(path, content, { mode: 0o700 })

    return path
  }

  const version = join(home, '.nvm/versions/node/v24.15.2')
  const node = write(join(version, 'bin/node'))
  const gh = write(join(root, 'opt/homebrew/Cellar/gh/2.65.0_1/bin/gh'))
  const bin = join(root, 'opt/homebrew/bin')
  mkdirSync(bin)
  symlinkSync('../Cellar/gh/2.65.0_1/bin/gh', join(bin, 'gh'))
  const docker = write(join(root, 'Applications/Docker.app/Contents/Resources/bin/docker'))
  const dir = join(version, 'lib/node_modules/@earendil-works/pi-coding-agent')
  const sdk = join(dir, 'node_modules/@earendil-works/pi-ai')
  const agent = {
    name: '@earendil-works/pi-coding-agent',
    version: '1.11.4',
    bin: { pi: 'dist/bundle/cli.js' },
  }
  write(join(dir, 'package.json'), JSON.stringify(agent))
  write(join(dir, agent.bin.pi))
  write(
    join(sdk, 'package.json'),
    JSON.stringify({ name: '@earendil-works/pi-ai', version: agent.version })
  )

  for (const name of ['api/openai-codex-responses.js', 'providers/all.js', 'utils/transcript.js']) {
    write(join(sdk, 'dist', name))
  }

  const receipt = {
    node,
    nodeHash: digest('synthetic'),
    app: '/Fixture.app',
    scripts: digest('scripts'),
  }

  return { locations, write, node, gh, docker, dir, sdk, agent, receipt }
}

test('host Node must be a resolved supported installation, not a link, project path or prerelease', (t) => {
  const { locations, write, node } = fixture(t)
  const other = write(join(locations.root, 'opt/homebrew/Cellar/node@26/26.4.0/bin/node'))
  const link = join(locations.root, 'opt/homebrew/bin/node')
  symlinkSync(other, link)
  const project = write(join(locations.home, 'project/node_modules/.bin/node'))
  assert.deepEqual(hostNode(node, '24.12.0', locations), { path: node, hash: digest('synthetic') })
  assert.equal(hostNode(other, '26.4.0', locations).path, other)
  assert.throws(() => hostNode(link, '26.4.0', locations))
  assert.throws(() => hostNode(project, '24.15.2', locations))

  for (const version of ['24.11.9', '25.1.0', '26.2.0-rc.1', '27.0.0', '24.01.0']) {
    assert.throws(() => hostNode(node, version, locations))
  }

  // macOS clears setgid when the fixture inherits a group the user doesn't belong to.
  chownSync(node, -1, userInfo().gid)

  for (const mode of [0o600, 0o770, 0o707, 0o4700, 0o2700]) {
    chmodSync(node, mode)
    assert.throws(() => hostNode(node, '24.15.2', locations), `mode ${mode.toString(8)}`)
  }
})

test('tools resolve through trusted links only and a changed installation changes its fingerprint', (t) => {
  const { locations, gh, docker, write } = fixture(t)
  const initial = discoverTools(locations)
  assert.equal(initial.gh[0].path, gh)
  assert.equal(initial.docker[0].path, docker)
  write(gh, 'updated')
  assert.notDeepEqual(discoverTools(locations), initial)
  chmodSync(dirname(gh), 0o777)
  assert.throws(() => discoverTools(locations), /GitHub CLI/)
  chmodSync(dirname(gh), 0o755)
  chmodSync(gh, 0o777)
  assert.throws(() => discoverTools(locations), /GitHub CLI/)
  chmodSync(gh, 0o755)
  renameSync(docker, `${docker}.saved`)
  const untrusted = write(join(locations.home, 'project/docker'))
  symlinkSync(untrusted, docker)
  assert.throws(() => discoverTools(locations), /Docker Desktop/)
})

test('version probes use fixed arguments and reject unsupported or ambiguous versions', (t) => {
  const { locations, write, gh, docker } = fixture(t)
  const alternate = write(join(locations.root, 'usr/local/bin/gh'))
  const tools = discoverTools(locations)
  const probe =
    (version: string, engine = '27.4.0'): Run =>
    (_step, file, args, options) => {
      assert.deepEqual(args, ['--version'])
      assert.equal(options?.env?.HOME, '/var/empty')
      const stdout =
        file === docker
          ? `Docker version ${engine}, build example`
          : `gh version ${file === gh ? '2.39.0' : version} (sample)`

      return { status: 0, stdout, stderr: '' }
    }

  assert.equal(checkVersions(tools, probe('2.40.0')).gh.path, alternate)

  for (const version of ['2.39.9', '2.40.0-rc.1', '3.0.1', 'none']) {
    assert.throws(() => checkVersions(tools, probe(version)), /GitHub CLI/)
  }

  for (const version of ['23.1.0', '24.0.0-rc', 'unknown']) {
    assert.throws(() => checkVersions(tools, probe('2.45.0', version)), /Docker/)
  }
})

test('only initial discovery can skip broken CLIs and the trial binds the exact working pair', (t) => {
  const { locations, write, gh, docker, receipt } = fixture(t)
  const otherGh = write(join(locations.root, 'usr/local/bin/gh'))
  const otherDocker = write(join(locations.root, 'usr/local/bin/docker'))
  const choices = toolChoices(receipt, discoverTools(locations))
  const calls: string[] = []
  let broken = true
  const probe: Run = (_step, file) => {
    calls.push(file)

    if (broken && file === gh) {
      throw new Error('failed probe')
    }

    const version = file.endsWith('/gh') ? 'gh version 2.55.0' : 'Docker version 24.1.0'
    const stdout = broken && file === docker ? 'unrecognised' : version

    return { stdout, status: 0, stderr: '' }
  }

  const trial = choices.select(undefined, probe)
  assert.deepEqual(calls, [gh, otherGh, docker, otherDocker])
  assert(choices.codes.has(trial.code))
  broken = false
  calls.length = 0
  assert.equal(choices.select(trial.code, probe).code, trial.code)
  assert.deepEqual(calls, [otherGh, otherDocker])
  const first = choices.select(undefined, probe)
  assert.notEqual(first.code, trial.code)

  broken = true
  calls.length = 0
  assert.throws(() => choices.select(first.code, probe), /GitHub CLI/)
  assert.deepEqual(calls, [gh])

  calls.length = 0
  write(gh, 'changed')
  assert.throws(() => choices.select(undefined, probe), /executable changed/)
  const changed = toolChoices(receipt, discoverTools(locations))
  assert(!changed.codes.has(first.code))
  assert.throws(() => changed.select(first.code, probe), /new trial/)
  assert.deepEqual(calls, [])
})

test('replacement during a failed probe cannot trigger fallback', (t) => {
  const { locations, gh, write } = fixture(t)
  write(join(locations.root, 'usr/local/bin/gh'))
  const calls: string[] = []

  assert.throws(
    () =>
      checkVersions(discoverTools(locations), (_step, path) => {
        calls.push(path)
        write(path, 'changed')
        throw new Error('failed probe')
      }),
    /executable changed/
  )
  assert.deepEqual(calls, [gh])
})

test('browsing starts with only the local login and cannot carry maintenance permissions', () => {
  const request = parseRequest('{"action":"githubOwner"}')
  assert(request.action === 'githubOwner')
  const account = browseGitHub(
    request,
    () => 'sample',
    () => assert.fail('Unexpected tool probe')
  )
  assert.deepEqual(account, { owner: 'sample' })

  const page = { action: 'repositories', owner: 'sample', page: 1 }
  assert.deepEqual(parseRequest(JSON.stringify(page)), page)
  assert.throws(() => parseCommand(JSON.stringify(page)))
  assert.throws(() => parseCommand(JSON.stringify(request)))
  assert.throws(() => parseRequest('{"action":"githubOwner","owner":"other"}'))

  for (const fields of [
    { page: 0 },
    { page: 21 },
    { page: 1.5 },
    { owner: 'bad--name' },
    { profile: '/tmp' },
    { policy: 'automatic' },
  ]) {
    assert.throws(() => parseRequest(JSON.stringify({ ...page, ...fields })))
  }
})

test('the repository reader needs only verified gh and filters each page after checking the user', (t) => {
  const { locations, gh, docker, dir } = fixture(t)
  renameSync(docker, `${docker}.saved`)
  renameSync(dir, `${dir}.saved`)
  const user = { type: 'User', login: 'sample', id: 1 }
  const repo = (name: string) => ({
    owner: user,
    name,
    full_name: `sample/${name}`,
    default_branch: 'main',
    archived: false,
    disabled: false,
    fork: false,
    private: false,
  })
  const rows = [
    repo('one'),
    { ...repo('two'), private: true, visibility: 'private' },
    { ...repo('company'), owner: { ...user, type: 'Organization' } },
    { ...repo('copy'), fork: true },
    { ...repo('old'), archived: true },
    { ...repo('off'), disabled: true },
    { ...repo('alternate'), default_branch: 'other' },
    { ...repo('internal'), visibility: 'internal' },
    repo('auth'),
    repo('bad.git'),
  ]
  const endpoints: string[] = []
  const command: Run = (_step, file, args, options) => {
    assert.equal(file, gh)

    if (args[0] === '--version') {
      assert.equal(options?.env?.GH_CONFIG_DIR, '/var/empty')

      return { stdout: 'gh version 2.55.0', status: 0, stderr: '' }
    }

    assert.deepEqual(args.slice(0, -1), ['api', '--hostname', 'github.com', '--method', 'GET'])
    assert.equal(options?.env?.GH_PROMPT_DISABLED, '1')
    assert.equal(options?.env?.GH_NO_UPDATE_NOTIFIER, '1')
    assert(options?.env?.GH_CONFIG_DIR.endsWith('/.config/gh'))
    endpoints.push(args[5])
    const result = args[5] === 'user' ? user : rows

    return { stdout: JSON.stringify(result), status: 0, stderr: '' }
  }

  const read = (page: number) =>
    browseGitHub(
      { action: 'repositories', owner: 'sample', page },
      () => 'sample',
      () => githubReader(command, locations)
    )

  rows.push(...Array.from({ length: 90 }, (_, i) => ({ ...repo(`fork-${i}`), fork: true })))
  assert.deepEqual(read(1), { owner: 'sample', repositories: ['one', 'two'], more: true })

  rows.length = 0
  assert.deepEqual(read(2), { owner: 'sample', repositories: [], more: false })
  assert.deepEqual(endpoints, [
    'user',
    'user/repos?affiliation=owner&visibility=all&per_page=100&page=1',
    'user',
    'user/repos?affiliation=owner&visibility=all&per_page=100&page=2',
  ])
})

test('an account or executable change and inconsistent GitHub data fail the entire page', (t) => {
  const { locations, gh, write } = fixture(t)
  const request = { action: 'repositories', owner: 'sample', page: 1 } as const
  const user = { type: 'User', login: 'sample', id: 1 }
  let active = 'sample'
  let authenticated = user
  let rows = '[]'
  let change: (() => void) | undefined
  let reads = 0
  const command: Run = (_step, _file, args) => {
    let stdout = 'gh version 2.55.0'

    if (args[0] === 'api') {
      reads++
      stdout = args.includes('user') ? JSON.stringify(authenticated) : rows
      change?.()
    }

    return { stdout, status: 0, stderr: '' }
  }

  const read = () =>
    browseGitHub(
      request,
      () => active,
      () => githubReader(command, locations)
    )

  authenticated = { ...user, login: 'other' }
  assert.throws(read, /active GitHub account/)
  assert.equal(reads, 1)

  authenticated = user
  change = () => {
    active = 'other'
  }

  assert.throws(read, /account changed/)
  assert.equal(reads, 2)

  const noProbe = () => assert.fail('The login changed before discovery')
  assert.throws(() => browseGitHub(request, () => active, noProbe), /account changed/)

  active = 'sample'
  change = undefined
  rows = JSON.stringify([{ name: 'repo', full_name: 'sample/repo', owner: { ...user, id: 2 } }])
  assert.throws(read, /active GitHub account/)

  rows = JSON.stringify([{ name: 'repo', full_name: 'other/repo', owner: user }])
  assert.throws(read, /active GitHub account/)

  rows = '[{"owner":"private output","owner":{}}]'
  assert.throws(read, /^Error: Couldn’t load repositories/)

  change = () => write(gh, 'changed')
  assert.throws(read, /gh executable changed/)
})

test('the credential helper checks gh again when Git requests credentials', (t) => {
  const { locations, write, gh, receipt } = fixture(t)
  const owner = { type: 'User', login: 'sample' }
  let helper = ''
  let env: Record<string, string> = {}
  const command: Run = (_step, file, args, options) => {
    let stdout = file === gh ? 'gh version 2.55.0' : 'Docker version 24.1.0'

    if (args.includes('ls-remote')) {
      helper = args.find((item) => item.startsWith('credential.helper=!')) ?? ''
      env = options?.env ?? {}
      stdout = `${'a'.repeat(40)}\trefs/heads/main`
    } else if (args[0] === 'api') {
      stdout = JSON.stringify(
        args.includes('user') ? owner : { owner, full_name: 'sample/shop', default_branch: 'main' }
      )
    }

    return { stdout, status: 0, stderr: '' }
  }

  const tools = toolChoices(receipt, discoverTools(locations)).select(undefined, command)
  github('sample', { id: 'shop', preset: 'react' }, '/unused', tools.github, gh).ready()
  assert(helper.endsWith('"$UPKEEP_GH" auth git-credential'))
  assert(!helper.includes(gh))
  const script = helper
    .slice('credential.helper=!'.length)
    .replace('[ "$dir" = / ]', '[ "$dir" = "$1" ]')
    .replace('"$UPKEEP_GH" auth git-credential', 'printf %s')
  const simulate = () =>
    run('Synthetic helper', '/bin/sh', ['-c', `${script} get`, 'fixture', locations.root], {
      env,
      codes: [0, 1],
    }).stdout

  assert.equal(simulate(), 'get')
  write(gh, 'changed')
  assert.equal(simulate(), '')
})

test('authenticated commands, Docker, lock parsing and review recheck the trial files on each use', (t) => {
  const { locations, write, gh, docker, receipt, node, sdk } = fixture(t)
  const calls: string[] = []
  const command: Run = (step, file, args, options) => {
    calls.push(file)

    if (step === 'Parse Yarn lock') {
      assert.match(args[0], /\/index\.mjs$/)
      assert.deepEqual(args.slice(1), ['--parse-lock'])
      assert.deepEqual(options, { input: 'fixture' })
    }

    const version = file === gh ? 'gh version 2.55.0' : 'Docker version 24.1.0'

    return { stdout: args[0] === '--version' ? version : '{}', status: 0, stderr: '' }
  }

  const tools = toolChoices(receipt, discoverTools(locations)).select(undefined, command)
  const authenticated = personalCommands('sample', () => 'sample', tools.github)
  calls.length = 0
  authenticated('GitHub API', gh, ['api', 'user'])
  tools.runDocker('Docker context', ['context', 'inspect'])
  assert.equal(tools.parseLock('fixture'), '{}')
  tools.runPi('Review', 'review', [])
  assert.deepEqual(calls, [gh, docker, node, node])
  calls.length = 0

  write(gh, 'changed')
  assert.throws(() => authenticated('GitHub API', gh, ['api', 'user']), /gh executable changed/)
  assert.throws(() => authenticated('Git', '/usr/bin/git', ['ls-remote']), /gh executable changed/)
  chmodSync(dirname(docker), 0o777)
  assert.throws(() => tools.runDocker('Docker exec', ['exec']), /docker executable changed/)
  write(join(sdk, 'dist/providers/all.js'), 'changed')
  assert.throws(() => tools.runPi('Review', 'review', []), /Pi changed/)
  write(join(sdk, 'dist/providers/all.js'))
  write(tools.pi.cli, 'changed')
  assert.throws(() => tools.runPi('OAuth', 'cli', []), /Pi changed/)
  write(tools.pi.cli)
  write(node, 'changed')
  assert.throws(() => tools.parseLock('fixture'), /node executable changed/)
  assert.throws(() => tools.runPi('OAuth', 'cli', []), /node executable changed/)
  assert.throws(() => tools.runPi('Review', 'review', []), /node executable changed/)
  assert.deepEqual(calls, [])
})

test('Pi must have matching compatible packages and verified local modules, including transitive code', (t) => {
  const { locations, dir, write, agent, sdk } = fixture(t)
  const initial = piInstallation(locations)
  assert.equal(initial.cli, join(dir, agent.bin.pi))
  write(join(sdk, 'dist/helpers.js'), 'new content')
  assert.notEqual(piInstallation(locations).hash, initial.hash)

  for (const fields of [
    { name: 'other' },
    { version: '1.11.5' },
    { version: '1.12.0' },
    { bin: { pi: '../other.js' } },
  ]) {
    write(join(dir, 'package.json'), JSON.stringify({ ...agent, ...fields }))
    assert.throws(() => piInstallation(locations), /Install Pi/)
  }

  write(join(dir, 'package.json'), JSON.stringify(agent))
  const module = join(sdk, 'dist/providers/all.js')
  chmodSync(module, 0o666)
  assert.throws(() => piInstallation(locations), /Install Pi/)
  chmodSync(module, 0o600)
  renameSync(module, `${module}.other`)
  assert.throws(() => piInstallation(locations), /Install Pi/)
  symlinkSync(`${module}.other`, module)
  assert.throws(() => piInstallation(locations), /Install Pi/)
})

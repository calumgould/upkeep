import { mkdtempSync, rmSync } from 'node:fs'
import { join } from 'node:path'

import { account } from '../agents/review.ts'
import { dockerReady, toolchain } from '../integrations/docker.ts'
import github, { fingerprint, repositoryPage } from '../integrations/github.ts'
import { githubReader } from '../integrations/tools.ts'
import type { LocalTools } from '../integrations/types/tools.ts'
import { file } from '../storage/records.ts'
import type { Evidence, Verification } from '../storage/types/records.ts'
import type { BrowserRequest, Selection } from '../storage/types/requests.ts'
import type { Run } from '../types/run.ts'
import { check, digest, home, object, packageName, read, uniqueRecord } from '../utils/core.ts'
import { requireSafe, ServiceError } from '../utils/errors.ts'

import { rootPackage, security, validationHash, yarnSettings } from './dependencies.ts'
import inspect from './maintain.ts'
import type { Attempt, Failure, Inspection, Proposal, Result } from './types/inspection.ts'
import type { Project, Workspaces } from './types/project.ts'

type Client = ReturnType<typeof github>

type Source = ReturnType<Client['checkout']>

type Remote = ReturnType<Client['repository']>

const patchPin = (source: Source, dependencies: Record<string, unknown>) => {
  const paths = source.paths.filter((path) => path.startsWith('.yarn/patches/'))

  if (!paths.length) {
    return undefined
  }

  check(paths.length === 1, 'Review patches')
  const file = paths[0].slice('.yarn/patches/'.length)
  check(/^[\w.-]+\.patch$/.test(file), 'Invalid patch')
  const [name, spec] =
    Object.entries(dependencies).find(
      ([, value]) => typeof value === 'string' && value.startsWith('patch:')
    ) ?? []
  const version = typeof spec === 'string' && spec.match(/@npm%3A(\d+\.\d+\.\d+)#/)?.[1]
  check(
    name &&
      packageName.test(name) &&
      version &&
      spec === `patch:${name}@npm%3A${version}#~/${paths[0]}`,
    'Check local Yarn patch'
  )
  const prefix = `${name}@${spec}::version=${version}&hash=`
  const lockHash = read(join(source.source, 'yarn.lock')).split(prefix)[1]?.slice(0, 6)
  check(lockHash && /^[a-f0-9]{6}$/.test(lockHash), 'Missing patch resolution')

  return {
    path: paths[0],
    name,
    spec,
    resolution: prefix + lockHash,
    hash: digest(read(join(source.source, paths[0]))),
  }
}

const workspaceLayout = (
  source: Source,
  patterns: unknown,
  root: string,
  build: unknown
): { layout: Workspaces; singleApp: boolean } | undefined => {
  if (patterns === undefined) {
    return undefined
  }

  check(
    Array.isArray(patterns) &&
      patterns.length &&
      patterns.every(
        (item) =>
          typeof item === 'string' && /^[a-z0-9][a-z0-9_-]*\/(?:\*|[a-z0-9][a-z0-9_-]*)$/.test(item)
      ),
    'Use simple workspace paths'
  )
  const paths = source.paths.filter((path) => path.endsWith('/package.json')).sort()
  const names = new Set([root.toLowerCase()])
  const used = new Set<string>()
  const links = new Map<string, string[]>()
  let singleApp = true
  let target: string | undefined
  const members = paths.map((path) => {
    const dir = path.slice(0, -'/package.json'.length)
    const matching = patterns.filter(
      (pattern) => pattern === dir || pattern === `${dir.split('/')[0]}/*`
    )
    check(
      /^[a-z0-9][a-z0-9_-]*\/[a-z0-9][a-z0-9_-]*$/.test(dir) && matching.length === 1,
      'Unexpected workspace path'
    )
    used.add(matching[0])
    const manifest = uniqueRecord(read(join(source.source, path)))
    const { name } = manifest
    check(
      typeof name === 'string' &&
        packageName.test(name) &&
        name === name.toLowerCase() &&
        !names.has(name) &&
        manifest.private === true &&
        manifest.workspaces === undefined,
      'Expected unique private workspaces'
    )
    names.add(name)

    const scripts = object(manifest.scripts ?? {})
    const dependencies = object(manifest.dependencies ?? {})
    const devDependencies = object(manifest.devDependencies ?? {})
    links.set(
      name,
      Object.keys(dependencies).filter((key) => dependencies[key] === 'workspace:*')
    )

    if (build === `yarn workspace ${name} build`) {
      check(scripts.build === 'vite build', 'Review the workspace build')
      target = name
    } else if (
      ['build', 'start', 'dev', 'preview'].some((key) => Object.hasOwn(scripts, key)) ||
      'vite' in dependencies ||
      'vite' in devDependencies
    ) {
      singleApp = false
    }

    return { dir, name }
  })
  check(target && used.size === patterns.length, 'Check the workspace build and paths')
  const reachable = new Set([target])

  for (const name of reachable) {
    for (const dependency of links.get(name) ?? []) {
      reachable.add(dependency)
    }
  }

  return {
    layout: { patterns, members, build: target },
    singleApp: singleApp && members.every(({ name }) => reachable.has(name)),
  }
}

const supportedScripts = (
  scripts: Record<string, unknown>,
  native: boolean,
  workspace?: string
) => {
  const matches = (name: string, pattern: RegExp) =>
    typeof scripts[name] === 'string' && pattern.test(scripts[name])

  return (
    matches('typecheck', /^(?:tsc|tsgo)(?: --noEmit| -b(?: --noEmit)?)$/) &&
    matches('lint', /^eslint (?:\.|src)(?: --max-warnings(?:=| )0)?$/) &&
    matches('format:check', /^prettier (?:--check (?:\.|src)|(?:\.|src) --check)$/) &&
    matches('test', native ? /^jest(?: --runInBand)?$/ : /^vitest run$/) &&
    (scripts['db:check'] === undefined || scripts['db:check'] === 'drizzle-kit check') &&
    (native ||
      (workspace
        ? scripts.build === `yarn workspace ${workspace} build`
        : matches('build', /^(?:(?:tsc|tsgo) -b && )?vite build$/)))
  )
}

export const configure = (
  selection: Selection,
  source: Source,
  remote: Remote,
  publishing: boolean
) => {
  const { preset, repo: id } = selection
  const native = preset === 'expo'
  const path = (name: string) => join(source.source, name)
  const raw = (name: string) => read(path(name))
  const manifest = uniqueRecord(raw('package.json'))
  const name = rootPackage(source.source)
  const scripts = object(manifest.scripts ?? {})
  const workspace = workspaceLayout(source, manifest.workspaces, name, scripts.build)
  const workspaces = workspace?.layout
  requireSafe(
    !publishing || !workspace || workspace.singleApp,
    'Use Reports only. Publishing supports one Vite app and its linked libraries without separate builds.'
  )
  const version = toolchain({ id, preset }, source.source).version
  check(!workspaces || !native, 'Use a standalone Expo project')
  const configHash = yarnSettings(raw('.yarnrc.yml'), version, Boolean(workspaces))
  const workflows = source.paths.filter((item) => item.startsWith('.github/workflows/'))
  check(
    workflows.length <= 1 &&
      workflows.every((path) => /^\.github\/workflows\/[\w-]+\.ya?ml$/.test(path)) &&
      !(workflows.length && remote.vercel.length) &&
      new Set(remote.vercel).size === remote.vercel.length &&
      remote.vercel.every((name) => /^[\w.-]+$/.test(name)),
    'Check deployment configuration'
  )
  const workflow = workflows.length
    ? { name: workflows[0].slice('.github/workflows/'.length), hash: digest(raw(workflows[0])) }
    : undefined
  const patch = patchPin(source, {
    ...object(manifest.dependencies ?? {}),
    ...object(manifest.devDependencies ?? {}),
  })
  const fullSuite =
    (!workspace || workspace.singleApp) &&
    source.tests.length > 0 &&
    supportedScripts(scripts, native, workspaces?.build)
  requireSafe(
    !publishing || fullSuite,
    'Use Reports only. Publishing needs supported scripts, a full Jest or Vitest suite and a web build or Expo checks.'
  )
  const pins = {
    name,
    fullSuite,
    node: raw('.nvmrc').trim(),
    yarn: version,
    minimumFiles: Math.max(1, source.tests.length),
    scriptsHash: validationHash(scripts),
    configHash,
    workspaces,
    databaseCheck: scripts['db:check'] === 'drizzle-kit check' ? true : undefined,
    workflow,
    vercel: remote.vercel.length ? remote.vercel : undefined,
    patch,
  }
  const project: Project = { id, preset, pins }
  const controls = source.paths
    .filter((item) =>
      /(?:^|\/)(?:tsconfig[^/]*\.json|(?:jest|vitest|vite|eslint|prettier|babel|metro|app|drizzle)\.config\.[^/]+|app\.json|eas\.json|vercel\.json|\.prettier[^/]*|\.eslint[^/]*)$/.test(
        item
      )
    )
    .sort()
    .map((item) => [item, digest(raw(item))])
  const manifests = [
    'package.json',
    ...source.paths.filter((item) => item.endsWith('/package.json')).sort(),
  ].map((item) => {
    const { dependencies, devDependencies, ...settings } =
      item === 'package.json' ? manifest : uniqueRecord(raw(item))

    return [item, settings]
  })
  const checks = digest(
    JSON.stringify([remote, manifests, controls, { ...pins, minimumFiles: undefined }])
  )

  return { project, checks, fullSuite }
}

const judgement =
  /^Check (?:the affected flows on iOS or Android devices as applicable|runtime behaviour beyond the local suite|the affected development tools outside the automated suite|the dependency or build warnings)\.$/

export const eligibility = (
  report: Inspection,
  verification: Pick<Verification, 'minimumFiles' | 'minimumTests'>,
  publishing: boolean,
  candidate: boolean,
  project: Project
) => {
  const { baseline, updated, review } = report
  requireSafe(baseline && (!candidate || updated), 'The validation evidence is incomplete.')
  const tests = baseline.checks.tests

  for (const snapshot of [baseline, ...(updated ? [updated] : [])]) {
    const { checks, warnings } = snapshot
    const suite = checks.tests
    requireSafe(
      !checks.failed.length && checks.passed.includes('immutable install'),
      checks.failed.length
        ? `${snapshot === baseline ? 'Baseline' : 'Update'} failed: ${checks.failed.join(', ')}. Fix these checks and preview again.`
        : 'The immutable install did not pass. Check the Yarn lockfile.'
    )
    requireSafe(
      ![...warnings, ...checks.warnings].some((warning) => warning.includes('YN0066')),
      'Check the dependency patch before publishing.'
    )

    if (publishing) {
      const required =
        project.preset === 'react'
          ? ['build']
          : ['offline Expo compatibility', 'live Expo compatibility']

      if (project.pins?.databaseCheck) {
        required.push('db:check')
      }

      requireSafe(
        suite &&
          tests &&
          Number.isSafeInteger(suite.passed) &&
          suite.passed >= Math.max(1, verification.minimumTests) &&
          suite.files >= Math.max(1, verification.minimumFiles) &&
          suite.skipped === 0 &&
          suite.passed === suite.total &&
          suite.suite === tests.suite &&
          suite.passed === tests.passed &&
          ['typecheck', 'lint', 'format:check', 'test', ...required].every((item) =>
            checks.passed.includes(item)
          ),
        'The full suite did not pass or test coverage changed. Use Reports only until you resolve this.'
      )
    }
  }

  if (!candidate) {
    requireSafe(
      !security(baseline.audit).length,
      'The audit found unresolved security issues. Check the dependencies.'
    )

    return false
  }

  requireSafe(
    review && review.verdict !== 'block' && updated,
    'Independent review did not finish safely.'
  )

  if (!publishing) {
    return false
  }

  requireSafe(
    review.verdict === 'approve' && review.reason === 'clear' && report.reasons,
    'Independent review did not approve this change. Check it manually.'
  )
  requireSafe(
    !security(updated.audit).length,
    'Resolve the remaining security findings before publishing.'
  )
  const before = new Set([...baseline.warnings, ...baseline.checks.warnings])
  requireSafe(
    [...updated.warnings, ...updated.checks.warnings].every((warning) => before.has(warning)),
    'The update introduced warnings. Check the build and dependencies.'
  )
  requireSafe(
    report.reasons.every((reason) => judgement.test(reason)),
    'Check compatibility, security and protected packages manually.'
  )

  return report.reasons.length === 0
}

const describe = (report: Inspection): Omit<Evidence, 'next'> => {
  const checks: string[] = []
  const reasons = [...(report.reasons ?? [])]

  for (const [name, snapshot] of [
    ['Baseline', report.baseline],
    ['Update', report.updated],
  ] as const) {
    if (!snapshot) {
      continue
    }

    const { passed, failed, tests } = snapshot.checks
    checks.push(
      `${name} passed: ${passed.join(', ')}.`,
      tests
        ? `${tests.passed} of ${tests.total} tests passed across ${tests.files} files.`
        : 'No full test suite verified.'
    )

    if (failed.length) {
      reasons.push(`${name} failed: ${failed.join(', ')}.`)
    }

    for (const row of security(snapshot.audit)) {
      reasons.push(`${name} audit: ${row.name} (${row.severity}, advisory ${row.id}).`)
    }
  }

  if (report.review) {
    if (report.focus?.length) {
      checks.push(`Review focus: ${report.focus.join(', ')}.`)
    }

    checks.push(
      `Independent review: ${report.review.verdict === 'approve' ? 'approved' : 'not approved'} (${report.review.reason}).`
    )
  }

  const changes = (report.changes ?? []).map(
    (item) => `${item.path}: ${item.name} ${item.current} → ${item.latest} (${item.group})`
  )

  for (const name of report.refresh ?? []) {
    changes.push(`Refresh ${name} within existing ranges.`)
  }

  for (const item of report.deferred ?? []) {
    reasons.push(`Deferred ${item.name}: ${item.reason}.`)
  }

  return { base: report.base, changes, checks, reasons }
}

const ghConfig = join(home, '.config/gh')

// Accept only the simple, keychain-backed hosts.yml shape written by GitHub CLI.
export const activeLogin = (text: string) => {
  const lines = text.split(/\r?\n/).filter(Boolean)
  const error = 'Check the active GitHub CLI account'
  check(lines.shift() === 'github.com:', error)
  const users = new Set<string>()
  const fields = new Set<string>()
  let owner: string | undefined
  let listing = false

  for (const line of lines) {
    const account = line.match(/^ {8}([a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?):(?: \{\})?$/i)?.[1]

    if (listing && account) {
      check(
        !account.includes('--') &&
          ![...users].some((name) => name.toLowerCase() === account.toLowerCase()),
        error
      )
      users.add(account)
      continue
    }

    const match = line.match(/^ {4}(user|git_protocol|users):(.*)$/)
    check(match && !fields.has(match[1]), error)
    fields.add(match[1])
    listing = match[1] === 'users'

    if (listing) {
      check(match[2] === '', error)
    } else if (match[1] === 'git_protocol') {
      check(/^ (https|ssh)$/.test(match[2]), error)
    } else {
      owner = match[2].match(/^ ([a-z0-9](?:[a-z0-9-]{0,37}[a-z0-9])?)$/i)?.[1]
      check(owner, error)
    }
  }

  check(owner && users.has(owner), error)

  return owner
}

const localOwner = () => {
  return activeLogin(file(join(ghConfig, 'hosts.yml'), 64 * 1024))
}

export const personalCommands = (owner: string, login: () => string, command: Run): Run => {
  return (step, path, args, options) => {
    requireSafe(login() === owner, 'The active GitHub account changed.')

    return command(step, path, args, {
      ...options,
      env: { ...options?.env, GH_CONFIG_DIR: ghConfig },
    })
  }
}

export const browseGitHub = (
  request: BrowserRequest,
  login = localOwner,
  reader = githubReader
) => {
  try {
    const owner = login()

    if (request.action === 'githubOwner') {
      return { owner }
    }

    const changed = 'The active GitHub account changed.'
    requireSafe(owner === request.owner, changed)
    const { gh, github } = reader()
    const page = repositoryPage(
      owner,
      request.page,
      personalCommands(owner, login, github),
      gh.path
    )
    requireSafe(login() === owner, changed)

    return page
  } catch (error) {
    if (error instanceof ServiceError) {
      throw error
    }

    throw new ServiceError(
      request.action === 'githubOwner'
        ? 'Check the active github.com account in GitHub CLI.'
        : 'Couldn’t load repositories. Check your connection and GitHub CLI sign-in.'
    )
  }
}

export const identity = () => {
  try {
    return { owner: localOwner(), pin: account() }
  } catch {
    throw new ServiceError(
      'Check the active github.com login in GitHub CLI, macOS Keychain and the Codex OAuth sign-in in Pi.'
    )
  }
}

export const verifyHead = (
  tools: LocalTools,
  plan: Selection,
  expected: string,
  publishing: boolean,
  workflow?: string
) => {
  const scratch = mkdtempSync('/private/tmp/upkeep-')

  try {
    return digest(
      JSON.stringify(
        github(
          plan.owner,
          { id: plan.repo, preset: plan.preset },
          scratch,
          personalCommands(plan.owner, localOwner, tools.github),
          tools.gh.path
        ).repository(expected, publishing, workflow)
      )
    )
  } catch {
    throw new ServiceError(
      'Check the active GitHub account, main commit and successful deployment checks. Then run a new trial.'
    )
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
}

export const pushMain = async (
  client: Pick<Client, 'commit' | 'push' | 'monitor'>,
  proposal: Proposal,
  tree: string,
  guard: () => void,
  committed: (sha: string) => void
) => {
  const { base, publish, hash } = proposal
  check(fingerprint(base, publish) === hash, 'Reviewed files changed')
  guard()
  const sha = client.commit(base, tree)
  committed(sha)
  client.push(base, sha, guard)

  try {
    const deployment = await client.monitor(sha)
    check(!deployment.startsWith('Release not confirmed'), 'Check the deployment')

    return { sha, deployment }
  } catch {
    throw new ServiceError(
      'GitHub accepted the push, but Upkeep could not confirm the deployment. Check the commit and release before continuing.'
    )
  }
}

const families = (report: Inspection) => {
  const names = [...new Set((report.changes ?? []).map((item) => item.group))]

  if (report.refresh?.length) {
    names.push('transitive refresh')
  }

  return names
}

export const retryFamilies = (report: Inspection) => {
  const { baseline, updated, review, reasons } = report

  const validationOnly = review?.verdict === 'review' && review.reason === 'validation'

  if (
    !baseline ||
    !updated ||
    !report.base ||
    baseline.checks.failed.length ||
    !updated.checks.failed.length ||
    security(baseline.audit).length ||
    security(updated.audit).length ||
    (!validationOnly && (review?.verdict !== 'approve' || review.reason !== 'clear')) ||
    !reasons ||
    reasons.some(
      (reason) =>
        !judgement.test(reason) &&
        !reason.startsWith('Update failed:') &&
        reason !== 'The automated suite is missing, incomplete or changed.' &&
        reason !== 'Independent review flagged validation.'
    )
  ) {
    return []
  }

  return families(report)
}

const examine = async (
  tools: LocalTools,
  attempt: Attempt,
  failure: Failure,
  accept: (result: Result) => Promise<void>
) => {
  const { selection, pin, publishing, verified, expectedBase, guidance, family } = attempt
  const scratch = mkdtempSync('/private/tmp/upkeep-')
  const report: Inspection = {}
  let stage = 'Check Docker Desktop, the pinned tools and access to the main branch.'

  try {
    dockerReady(tools.runDocker)
    const command = personalCommands(selection.owner, localOwner, tools.github)
    const origin = github(
      selection.owner,
      { id: selection.repo, preset: selection.preset },
      scratch,
      command,
      tools.gh.path
    )
    origin.ready()
    const source = origin.checkout()
    requireSafe(
      !expectedBase || source.base === expectedBase,
      'Main changed. Check the latest version before you continue.'
    )
    stage = 'Check main, repository permissions and the latest deployment statuses on GitHub.'
    const remote = origin.repository(source.base, publishing)
    stage = 'Check the supported Node, Yarn, workspace, deployment and project settings.'
    const { project, checks } = configure(selection, source, remote, publishing)
    requireSafe(
      !verified || verified.checks === checks,
      'The repository, validation settings or deployment changed. Disable maintenance and run a new trial.'
    )
    const client = github(selection.owner, project, scratch, command, tools.gh.path)
    const workflow = project.pins?.workflow?.name
    const verify = () => {
      try {
        requireSafe(
          JSON.stringify(origin.repository(source.base, publishing, workflow)) ===
            JSON.stringify(remote),
          'The target or deployment changed. Check main again.'
        )
      } catch {
        throw new ServiceError(
          publishing && workflow
            ? `Check that ${workflow} is active and passed on a push to this exact main commit.`
            : 'Check the active GitHub account, main branch and deployment statuses on GitHub.'
        )
      }
    }

    if (publishing && workflow) {
      verify()
    }

    stage = 'Check the lockfile, isolated installs, audit, test suite and independent review.'
    const result = inspect(
      project,
      scratch,
      pin,
      { checkout: () => source },
      guidance,
      report,
      tools,
      family
    )
    const minimumTests = report.baseline?.checks.tests?.passed ?? 0
    const minimumFiles = report.baseline?.checks.tests?.files ?? 0
    const automatic = eligibility(
      report,
      verified ?? { minimumTests, minimumFiles },
      publishing,
      'publish' in result,
      project
    )
    const evaluation: Result = {
      base: source.base,
      remote: digest(JSON.stringify(remote)),
      workflow,
      checks,
      families: families(report),
      minimumTests,
      minimumFiles,
      evidence: describe(report),
    }

    if (project.pins?.workspaces) {
      evaluation.evidence.checks.push(`The build targets only ${project.pins.workspaces.build}.`)
    }

    if (workflow) {
      evaluation.evidence.checks.push(
        publishing
          ? `${workflow} passed on a push to the current main commit.`
          : `Workflow: ${workflow}. This check does not verify a deployment.`
      )
    } else if (project.pins?.vercel) {
      evaluation.evidence.checks.push(
        `After a push, check ${project.pins.vercel.length} Vercel deployments.`
      )
    }

    if ('publish' in result) {
      stage = 'Check the staged files and compare them with main.'
      check(result.hash === fingerprint(result.base, result.publish), 'Candidate changed')
      const tree = client.validate(result.base, result.publish, result.changes)
      const diff = client.diff(result.base)
      evaluation.proposal = {
        hash: result.hash,
        diff,
        automatic,
        push: async (guard, committed) => {
          requireSafe(publishing && verified, 'This check cannot publish.')

          return await pushMain(
            client,
            result,
            tree,
            () => {
              verify()
              guard()
            },
            committed
          )
        },
      }
    }

    verify()
    await accept(evaluation)
  } catch (error) {
    failure.evidence = describe(report)
    failure.families = retryFamilies(report)

    if (report.review?.verdict === 'block') {
      throw new ServiceError(
        'Independent review marked the proposal unsafe. Check the changes manually. Upkeep cannot publish them.'
      )
    }

    throw error instanceof ServiceError ? error : new ServiceError(stage)
  } finally {
    rmSync(scratch, { recursive: true, force: true })
  }
}

export default examine

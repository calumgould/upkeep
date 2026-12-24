import { mkdirSync, writeFileSync } from 'node:fs'
import { dirname, join } from 'node:path'

import semver from 'semver'

import type { Run } from '../types/run.ts'
import {
  Blocked,
  check,
  digest,
  json,
  object,
  packageName,
  read,
  uniqueRecord,
} from '../utils/core.ts'
import stableVersion from '../utils/stableVersion.ts'

import type { Dependency, Update } from './types/inspection.ts'
import type { Project } from './types/project.ts'

const release = /^\d+\.\d+\.\d+$/

const workspaces = (project: Project, rootName: string) => {
  const names = new Map([['.', rootName]])

  for (const { dir, name } of project.pins?.workspaces?.members ?? []) {
    names.set(dir, name)
  }

  return names
}

export const writeFiles = (dir: string, files: Record<string, string>) => {
  for (const [path, contents] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true })
    writeFileSync(join(dir, path), contents)
  }
}

const yarnPins = [
  {
    version: '4.18.1',
    hash: 'a28ad591febb769f939c11f82f89bacad0b0fac0c884d3b78fa2aaaee970907e',
    sha224: '065c7650cf11cb01e21cefe2398a1c8a70a13bd04136056722763046',
    sha512:
      'b2e1e7524f654f2749d32b4ebcb4622473cb5bcbc485df2007e12a154e50162a4d795526768bc5f5b8f81717bfd79deb2472813d86fb5ae2eb551fa9c872b08f',
  },
  {
    version: '4.19.0',
    hash: '070ffef2a2b6877cd871864c16e29e8dd64a1a69cb493aaf4836c9d53c143163',
    sha224: '7c7b647034fc301880fd77a79fdde08096c017d18e9aaff6aa182bad',
    sha512:
      '2cb9e5a36f7f11f2bc6ff444830d87368d419e0d83b6a0fb6077d3e6fed0f476c9514dff4ba4d84b049bd34ef32954e550f264ad2fbbfebcba6c89e869530bba',
  },
]

export const yarnPin = ({ pins }: Project, manager: unknown) => {
  for (const pin of yarnPins) {
    const plain = `yarn@${pin.version}`

    if (manager === plain && (!pins || pin.version === pins.yarn)) {
      return pin
    }

    if (
      (!pins || pin.version === pins.yarn) &&
      (manager === `${plain}+sha224.${pin.sha224}` || manager === `${plain}+sha512.${pin.sha512}`)
    ) {
      return pin
    }
  }

  throw new Blocked('Expected a supported Yarn 4.18.1 or 4.19.0 pin')
}

export const yarnSettings = (config: string, version: string, workspace: boolean) => {
  const lines = config.split(/\r?\n/).filter((line) => line.trim() && !line.trim().startsWith('#'))
  check(lines.includes('nodeLinker: node-modules'), 'Set nodeLinker: node-modules in .yarnrc.yml')
  check(
    (!workspace || lines.includes('nmHoistingLimits: workspaces')) &&
      new Set(lines).size === lines.length &&
      lines.every(
        (line) =>
          /^(?:nodeLinker: node-modules|enableGlobalCache: false|enableScripts: true)$/.test(
            line
          ) ||
          line === `yarnPath: .yarn/releases/yarn-${version}.cjs` ||
          (workspace && line === 'nmHoistingLimits: workspaces')
      ),
    'Unsupported Yarn configuration. Use public npm and no plugins.'
  )

  return digest(config)
}

export const settings = ({ pins }: Project, source: string, tool: string) => {
  const extra: Record<string, string> = {}
  check(
    pins && digest(read(join(source, '.yarnrc.yml'))) === pins.configHash,
    'Yarn configuration changed'
  )

  if (pins.patch) {
    const { path, hash } = pins.patch
    extra[path] = read(join(source, path))
    check(digest(extra[path]) === hash, 'Dependency patch changed')
  }

  writeFileSync(
    join(tool, 'settings'),
    `nodeLinker: node-modules
approvedGitRepositories: []
npmRegistryServer: https://registry.npmjs.org
networkSettings:
  '*':
    enableNetwork: false
  registry.npmjs.org:
    enableNetwork: true
${pins.workspaces ? 'nmHoistingLimits: workspaces\n' : ''}`
  )

  return extra
}

const npmRange = (spec: string) => {
  const at = spec.lastIndexOf('@')

  return (
    (at < 0 || packageName.test(spec.slice(0, at))) && /^[\w.+*~^<>= |-]+$/.test(spec.slice(at + 1))
  )
}

const lockMetadata = (entry: Record<string, unknown>) => {
  const fields = [
    'version',
    'resolution',
    'dependencies',
    'peerDependencies',
    'dependenciesMeta',
    'peerDependenciesMeta',
    'bin',
    'linkType',
    'languageName',
    'checksum',
    'conditions',
  ]
  const { checksum, conditions, linkType, languageName } = entry
  check(
    Object.keys(entry).every((key) => fields.includes(key)) &&
      (checksum === undefined ||
        (typeof checksum === 'string' && /^[a-f0-9]+\/[a-f0-9]{128}$/.test(checksum))) &&
      (conditions === undefined ||
        (typeof conditions === 'string' && /^[\w=()& |!-]+$/.test(conditions))) &&
      (linkType === 'soft' || linkType === 'hard') &&
      (languageName === 'node' || languageName === 'unknown'),
    'Unsupported lock metadata'
  )

  for (const [name, spec] of Object.entries(object(entry.peerDependencies ?? {}))) {
    check(
      packageName.test(name) && typeof spec === 'string' && npmRange(spec),
      'Unapproved peer dependency'
    )
  }

  for (const meta of [entry.dependenciesMeta, entry.peerDependenciesMeta]) {
    for (const [name, item] of Object.entries(object(meta ?? {}))) {
      const row = object(item)
      check(
        packageName.test(name) &&
          Object.keys(row).length === 1 &&
          typeof row.optional === 'boolean',
        'Unsupported dependency metadata'
      )
    }
  }

  for (const [name, path] of Object.entries(object(entry.bin ?? {}))) {
    check(
      /^[\w.-]+$/.test(name) &&
        typeof path === 'string' &&
        /^(?:\.\/)?[\w-][\w./-]*$/.test(path) &&
        !path.includes('..'),
      'Invalid package binary'
    )
  }
}

export const lockfile = (
  text: string,
  project: Project,
  rootName: string,
  parseLock: (text: string) => string
) => {
  const patch = project.pins?.patch
  const spaces = workspaces(project, rootName)
  const workspace = new Set([...spaces].map(([path, name]) => `${name}@workspace:${path}`))
  const members = new Set(project.pins?.workspaces?.members.map((member) => member.name))
  check(
    text.length < 4_000_000 &&
      !/(?:^|["@ ])(?:https?:|git[:+]|file:|portal:|link:)|__archiveUrl|\\/.test(text),
    'Unexpected lock source'
  )
  const parsed = uniqueRecord(parseLock(text))
  const entries = new Map<string, string>()
  const versions = new Map<string, string>()
  const metadata = object(parsed.__metadata)
  check(
    metadata.version === 10 && metadata.cacheKey === '10c0' && Object.keys(metadata).length === 2,
    'Unsupported lock format'
  )

  for (const [key, value] of Object.entries(parsed)) {
    if (key === '__metadata') {
      continue
    }

    const entry = object(value)
    const { resolution, version } = entry
    check(
      typeof resolution === 'string' &&
        typeof version === 'string' &&
        /^\d+\.\d+\.\d+[\w.+-]*$/.test(version),
      'Invalid lock entry'
    )
    lockMetadata(entry)
    const builtin =
      /^(resolve|fsevents|typescript)@patch:(?:@typescript\/typescript6|resolve|fsevents|typescript)@npm%3A[\w.-]+#optional!builtin<compat\/\1>::version=[\w.-]+&hash=[a-f0-9]+$/
    const name = resolution.split('@npm:')[0]
    const registry = packageName.test(name) && resolution === `${name}@npm:${version}`
    check(
      registry ||
        (workspace.has(resolution) && version === '0.0.0-use.local') ||
        builtin.test(resolution) ||
        resolution === patch?.resolution,
      'Unapproved resolution'
    )

    for (const [dep, spec] of Object.entries(object(entry.dependencies ?? {}))) {
      check(
        packageName.test(dep) &&
          typeof spec === 'string' &&
          ((spec.startsWith('npm:') && npmRange(spec.slice(4))) ||
            (workspace.has(resolution) &&
              members.has(dep) &&
              spec === 'workspace:*' &&
              !resolution.startsWith(`${dep}@workspace:`)) ||
            (dep === patch?.name && spec === patch.spec)),
        'Unapproved transitive source'
      )
    }

    for (const descriptor of key.split(', ')) {
      const [dep, range, ...extra] = descriptor.split('@npm:')
      const compat = descriptor.match(
        /^(resolve|fsevents|typescript)@patch:\1@npm%3A(.+)#optional!builtin<compat\/\1>$/
      )
      const lookup = range?.includes('@') ? range.slice(0, range.lastIndexOf('@')) : dep
      check(
        !versions.has(descriptor) &&
          ((registry &&
            name === lookup &&
            packageName.test(dep) &&
            !extra.length &&
            range &&
            npmRange(range)) ||
            (workspace.has(resolution) &&
              (descriptor === resolution ||
                (descriptor.endsWith('@workspace:*') &&
                  members.has(descriptor.slice(0, -'@workspace:*'.length)) &&
                  resolution.startsWith(descriptor.slice(0, -1))))) ||
            (compat && builtin.test(resolution) && npmRange(compat[2])) ||
            (patch &&
              resolution === patch.resolution &&
              descriptor === `${patch.name}@${patch.spec}`)),
        'Unapproved lock descriptor'
      )
      versions.set(descriptor, version)
    }

    check(!entries.has(resolution), 'Duplicate lock resolution')
    entries.set(resolution, digest(JSON.stringify([key, entry])))
  }

  check(
    [...workspace].every((key) => entries.has(key)),
    'Missing workspace resolution'
  )

  return { entries, versions }
}

export const rootPackage = (source: string) => {
  const { name } = uniqueRecord(read(join(source, 'package.json')))
  check(typeof name === 'string' && packageName.test(name), 'Expected an npm package name')

  return name
}

export const validationHash = (scripts: Record<string, unknown>) => {
  const checks = ['build', 'typecheck', 'lint', 'test', 'check', 'format:check', 'db:check']

  return digest(JSON.stringify(checks.map((key) => scripts[key])))
}

export const manifests = (
  project: Project,
  source: string,
  yarn: string,
  versions: Map<string, string>
) => {
  const { pins } = project
  const spaces = workspaces(project, rootPackage(source))
  const files: Record<string, string> = {}
  const deps: Dependency[] = []

  for (const [dir, name] of spaces) {
    const path = join(dir, 'package.json')
    const text = read(join(source, path))
    const manifest = uniqueRecord(text)
    check(
      manifest.name === name &&
        text === JSON.stringify(manifest, null, 2) + '\n' &&
        manifest.private === true,
      'Unexpected manifest format'
    )
    check(
      ![
        'resolutions',
        'optionalDependencies',
        'peerDependencies',
        'dependenciesMeta',
        'installConfig',
        'publishConfig',
        'peerDependenciesMeta',
        'bundledDependencies',
        'bundleDependencies',
        'overrides',
      ].some((key) => key in manifest),
      'Unreviewed dependency controls'
    )
    const workspaces = path === 'package.json' ? pins?.workspaces?.patterns : undefined
    check(
      JSON.stringify(manifest.workspaces) === JSON.stringify(workspaces),
      'Unexpected workspaces'
    )
    check(
      path !== 'package.json' ||
        ((!pins || manifest.name === pins.name) &&
          yarnPin(project, manifest.packageManager).version === yarn),
      'Unexpected app or Yarn version'
    )

    if (pins && path === 'package.json') {
      const scripts = object(manifest.scripts)
      check(validationHash(scripts) === pins.scriptsHash, 'Review changed validation scripts')
    }

    if (name === pins?.workspaces?.build) {
      check(object(manifest.scripts).build === 'vite build', 'Review the web build command')
    }

    files[path] = text

    for (const section of ['dependencies', 'devDependencies']) {
      for (const [name, spec] of Object.entries(object(manifest[section] ?? {}))) {
        check(packageName.test(name) && typeof spec === 'string', 'Invalid dependency')

        if (spec === 'workspace:*') {
          check(
            pins?.workspaces?.members.some(
              (member) => member.name === name && member.dir !== dir
            ) && versions.get(`${name}@workspace:*`) === '0.0.0-use.local',
            'Unknown workspace dependency'
          )
          continue
        }

        check(![...spaces.values()].includes(name), 'Expected an explicit workspace dependency')

        const alias = spec.match(/^npm:(typescript|@typescript\/typescript6)@[~^]?\d+\.\d+\.\d+$/)
        check(
          !alias ||
            ['typescript', 'typescript7', '@typescript/native', '@typescript/old'].includes(name),
          'Unsupported package alias'
        )
        const patched = name === pins?.patch?.name && spec === pins.patch.spec
        check(alias || patched || /^[~^]?\d+(?:\.\d+\.\d+)?$/.test(spec), 'Non-registry dependency')
        const current = versions.get(`${name}@${alias || patched ? spec : `npm:${spec}`}`)
        check(current && release.test(current), 'Missing direct resolution')
        deps.push({ path, section, name, spec, current, lookup: alias?.[1] ?? name })
      }
    }
  }

  const names = new Set(deps.map((dep) => dep.name))

  if (pins?.patch) {
    check(
      deps.some((dep) => dep.spec === pins.patch?.spec),
      'Missing dependency patch'
    )
  }

  check(
    names.has('react') &&
      (project.preset === 'expo'
        ? names.has('expo') && names.has('react-native')
        : !names.has('expo') && !names.has('react-native')),
    'The repository does not match this React or Expo preset'
  )

  if (project.preset === 'expo') {
    check(
      /^57\.0\.\d+$/.test(deps.find((dep) => dep.name === 'expo')?.current ?? ''),
      'Expected Expo SDK 57'
    )
  }

  return { files, deps }
}

/** The online resolver does not need scripts, application configuration or source code. */
export const resolutionFiles = (files: Record<string, string>) => {
  return Object.fromEntries(
    Object.entries(files).map(([path, text]) => {
      const {
        name,
        version,
        private: local,
        packageManager,
        workspaces,
        dependencies,
        devDependencies,
      } = json(text)
      check(
        version === undefined || (typeof version === 'string' && release.test(version)),
        'Invalid package version'
      )

      return [
        path,
        JSON.stringify({
          name,
          version,
          private: local === true,
          packageManager: path === 'package.json' ? packageManager : undefined,
          workspaces,
          dependencies,
          devDependencies,
        }),
      ]
    })
  )
}

export const protectedPackage = (name: string) => {
  return /^(?:typescript7?|@typescript\/.*|@types\/node|drizzle-.*|better-sqlite3|@types\/better-sqlite3|better-auth|@better-auth\/.*|pg|@types\/pg|sharp|@vercel\/.*|expo(?:-.*)?|@expo\/.*|@react-navigation\/.*|@react-native(?:-[\w-]+)?\/.*|react-native(?:-.*)?)$/i.test(
    name
  )
}

const family = ({ preset }: Project, dep: Dependency, major: boolean) => {
  const { name } = dep

  if (dep.spec.startsWith('npm:') || dep.spec.startsWith('patch:') || protectedPackage(name)) {
    return 'pinned'
  }

  if (
    preset === 'expo' &&
    !['prettier', 'eslint-config-prettier', 'eslint-plugin-prettier', 'zod'].includes(name)
  ) {
    return 'pinned'
  }

  if (/^(prettier|eslint-config-prettier|eslint-plugin-prettier)$/.test(name)) {
    return 'formatting'
  }

  if (major && name === 'eslint') {
    return 'pinned'
  }

  if (name.includes('eslint') || name === 'globals') {
    return 'lint'
  }

  if (['vite', 'vitest', '@vitejs/plugin-react'].includes(name)) {
    return 'build and test'
  }

  if (/^(@types\/)?react(-dom)?$/.test(name)) {
    return 'React'
  }

  if (/^@(mui|emotion|dnd-kit)\//.test(name)) {
    return name.startsWith('@dnd-kit') ? 'drag and drop' : 'UI'
  }

  return major && name.startsWith('@types/') ? 'pinned' : name.replace(/^@types\//, '')
}

export const discover = (project: Project, deps: Dependency[], latest: Map<string, string>) => {
  const updates: Update[] = []

  for (const dep of deps) {
    const next = latest.get(dep.lookup)
    check(next, 'Missing release metadata')
    const current = stableVersion(dep.current)
    const latestVersion = stableVersion(next)

    if (semver.gt(latestVersion, current)) {
      const change = semver.diff(current, latestVersion)
      const major = change === 'major' || (current.major === 0 && change === 'minor')
      updates.push({ ...dep, latest: next, major, group: family(project, dep, major) })
    }
  }

  return updates
}

export const findings = ({ stdout, status }: ReturnType<Run>) => {
  const rows = stdout.trim() === '' ? [] : stdout.trim().split('\n').map(json)
  check(status === (rows.length ? 1 : 0), 'Incomplete audit')

  return rows.map((row) => {
    const { ID: id, Severity: severity, 'Tree Versions': versions } = object(row.children)
    const name = row.value
    check(typeof name === 'string' && packageName.test(name), 'Invalid advisory package')
    check(
      (typeof id === 'number' && Number.isSafeInteger(id)) || id === `${name} (deprecation)`,
      'Invalid advisory ID'
    )
    check(
      typeof severity === 'string' && /^(info|low|moderate|high|critical)$/.test(severity),
      'Invalid severity'
    )
    check(
      Array.isArray(versions) &&
        versions.length > 0 &&
        versions.every((v) => typeof v === 'string' && /^[\w.+-]+$/.test(v)),
      'Invalid advisory version'
    )

    return { name, id, severity, versions: [...new Set<string>(versions)] }
  })
}

export const security = (audit: ReturnType<typeof findings>) => {
  return audit.filter((row) => typeof row.id === 'number' && row.severity !== 'info')
}

export const select = (
  updates: Update[],
  audit: ReturnType<typeof findings>,
  deps: Dependency[],
  recent: ReadonlySet<string> = new Set()
) => {
  const waiting = new Set(
    updates.filter((item) => recent.has(item.lookup)).map((item) => item.group)
  )
  const affected = security(audit)
  const priority = new Set(
    updates
      .filter((item) =>
        affected.some((row) => row.name === item.name && row.versions.includes(item.current))
      )
      .map((item) => item.group)
  )
  const changes: Update[] = []
  const deferred = []

  for (const item of updates) {
    if (item.group === 'pinned') {
      deferred.push({ ...item, reason: 'Protected pin or platform dependency' })
    } else if (waiting.has(item.group)) {
      deferred.push({ ...item, reason: 'A release in this group is under 24 hours old' })
    } else {
      changes.push(item)
    }
  }

  changes.sort((a, b) => Number(priority.has(b.group)) - Number(priority.has(a.group)))
  const refresh = [...new Set(affected.map((row) => row.name))].filter(
    (name) =>
      !protectedPackage(name) && !deps.some((dep) => dep.lookup === name || dep.name === name)
  )

  return { changes, deferred, refresh }
}

export const verifyRanges = (before: Map<string, string>, after: Map<string, string>) => {
  for (const [descriptor, version] of before) {
    const next = after.get(descriptor)

    if (next !== undefined && next !== version) {
      check(
        semver.gt(stableVersion(next), stableVersion(version)),
        'A lock range downgraded or switched to an unverified version'
      )
    }
  }
}

export const candidate = (files: Record<string, string>, changes: Update[]) => {
  const result = { ...files }

  for (const change of changes) {
    const manifest = json(result[change.path])
    const deps = object(manifest[change.section])
    check(
      change.group !== 'pinned' && deps[change.name] === change.spec && release.test(change.latest),
      'Unsafe manifest change'
    )
    const prefix = change.spec.match(/^[~^]/)?.[0] ?? ''
    deps[change.name] = prefix + change.latest
    result[change.path] = JSON.stringify(manifest, null, 2) + '\n'
  }

  return result
}

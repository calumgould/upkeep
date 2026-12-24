import {
  lstatSync,
  mkdirSync,
  readFileSync,
  readdirSync,
  realpathSync,
  unlinkSync,
  writeFileSync,
} from 'node:fs'
import { dirname, join } from 'node:path'
import { DatabaseSync } from 'node:sqlite'

import { binaryPreflight, hostNode } from '../integrations/tools.ts'
import { directory, file } from '../storage/records.ts'
import type { JobReceipt, State } from '../storage/types/records.ts'
import type { Run } from '../types/run.ts'
import { check, digest, home, run } from '../utils/core.ts'
import { requireSafe } from '../utils/errors.ts'

const manifest = ['codex.mjs', 'index.mjs']
const label = 'local.upkeep.maintenance.v1'

export const scriptDigest = (dir: string) => {
  const scripts = readdirSync(dir).sort()
  check(JSON.stringify(scripts) === JSON.stringify(manifest), 'Unexpected bundled scripts')
  const lines = scripts.map((name) => {
    const path = join(dir, name)
    const stat = lstatSync(path)
    check(
      stat.isFile() &&
        stat.nlink === 1 &&
        (stat.mode & 0o022) === 0 &&
        (stat.uid === 0 || stat.uid === process.getuid?.()),
      'Unsafe bundled script'
    )

    return `${digest(readFileSync(path))}  ./${name}`
  })

  return digest(lines.join('\n'))
}

export const installation = (): JobReceipt => {
  const dir = import.meta.dirname
  const app = dirname(dirname(dirname(dir)))
  requireSafe(
    app.endsWith('.app') &&
      !/[\x00-\x1f\x7f]/.test(app) &&
      Buffer.byteLength(app) < 1024 &&
      dir === join(app, 'Contents/Resources/Maintenance') &&
      realpathSync(dir) === dir,
    'Open the installed Upkeep app.'
  )
  run('Verify installation', '/usr/bin/codesign', ['--verify', '--strict', app])
  const binary = hostNode()

  return { app, scripts: scriptDigest(dir), node: binary.path, nodeHash: binary.hash }
}

// Keep paths and hashes in positional arguments. No bundled code runs before these checks.
const argumentsFor = (receipt: JobReceipt, legacy = false) => {
  const files = legacy ? './*.mts' : './codex.mjs ./index.mjs'
  const entry = legacy ? 'service.mts' : 'index.mjs'
  const preflight = [
    'export LC_ALL=C',
    '/usr/bin/codesign --verify --strict "$2"',
    'toolPath="$1"',
    'expected="$3"',
    binaryPreflight,
    'cd "$2/Contents/Resources/Maintenance"',
    '[ "$(pwd -P)" = "$2/Contents/Resources/Maintenance" ]',
    ...(legacy
      ? []
      : [
          'extra=$(/usr/bin/find . ! -name . ! -name codex.mjs ! -name index.mjs -print)',
          '[ -z "$extra" ]',
        ]),
    `for file in ${files}; do [ -f "$file" ] && [ ! -L "$file" ] || exit 1; done`,
    `files=$(/usr/bin/shasum -a 256 ${files})`,
    'scripts=$(printf %s "$files" | /usr/bin/shasum -a 256)',
    '[ "${scripts%% *}" = "$4" ]',
    `exec "$1" "$2/Contents/Resources/Maintenance/${entry}" --tick`,
  ].join(' && ')

  return [
    '/usr/bin/env',
    '-i',
    '/bin/sh',
    '-c',
    preflight,
    'upkeep',
    receipt.node,
    receipt.app,
    receipt.nodeHash,
    receipt.scripts,
  ]
}

export const jobPlist = (receipt: JobReceipt, legacy = false) => {
  const values = argumentsFor(receipt, legacy)
    .map(
      (arg) =>
        `<string>${arg.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;')}</string>`
    )
    .join('')

  return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>${label}</string>
<key>ProgramArguments</key><array>${values}</array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>300</integer>
</dict></plist>\n`
}

export const launchJob = (
  install: boolean,
  state: State,
  current: JobReceipt,
  save: () => void,
  library = join(home, 'Library'),
  command: Run = run
) => {
  const agents = join(library, 'LaunchAgents')
  const path = join(agents, `${label}.plist`)
  const domain = `gui/${process.getuid?.()}`
  const target = `${domain}/${label}`
  const xml = jobPlist(current)
  const previous = state.job
  const error =
    'The Upkeep job changed. Disable maintenance for all projects and check the installation.'
  directory(library, false)

  if (install && !lstatSync(agents, { throwIfNoEntry: false })) {
    mkdirSync(agents, { mode: 0o700 })
  }

  directory(agents, false)
  const loaded = (receipt: JobReceipt, legacy = false) => {
    const result = command('Check Upkeep job', '/bin/launchctl', ['print', target], {
      codes: [0, 3, 113],
    })

    if (result.status !== 0) {
      return false
    }

    const args = argumentsFor(receipt, legacy)
    const lines = result.stdout.split('\n').map((line) => line.trim())
    const index = lines.indexOf('arguments = {')
    requireSafe(
      lines.includes(`path = ${path}`) &&
        lines.includes(`program = ${args[0]}`) &&
        index >= 0 &&
        [...args, '}'].every((value, offset) => lines[index + 1 + offset] === value),
      'Check the loaded Upkeep job. Its arguments changed.'
    )

    return true
  }

  const exists = lstatSync(path, { throwIfNoEntry: false }) !== undefined
  const replace = previous && jobPlist(previous) !== xml
  const canReplace = install && state.grants.length === 0
  requireSafe((previous || !state.grants.length) && (!replace || canReplace), error)

  let legacy = false

  if (exists) {
    requireSafe(previous, error)
    const stored = file(path, 16_384)

    // Only an explicit activation can replace an idle job from the TypeScript source bundle.
    if (stored !== jobPlist(previous)) {
      requireSafe(canReplace && replace && stored === jobPlist(previous, true), error)
      legacy = true
    }
  }

  let active = loaded(previous ?? current, legacy)
  requireSafe(!active || exists, error)

  if (install && (!exists || replace)) {
    command('Check job', '/usr/bin/plutil', ['-lint', '-'], { input: xml })

    if (active) {
      command('Unload idle Upkeep job', '/bin/launchctl', ['bootout', target])
      active = loaded(previous ?? current, legacy)
      requireSafe(!active, error)
    }

    if (exists) {
      requireSafe(previous && file(path, 16_384) === jobPlist(previous, legacy), error)
      unlinkSync(path)
    }

    state.job = current
    save()
    writeFileSync(path, xml, { flag: 'wx', mode: 0o600, flush: true })
  }

  if (!active) {
    requireSafe(install, 'The Upkeep job is not loaded. Disable maintenance and run a new trial.')
    requireSafe(file(path, 16_384) === xml, error)
    command('Load Upkeep job', '/bin/launchctl', ['bootstrap', domain, path])
    requireSafe(loaded(current), 'macOS could not load the Upkeep job.')
  }
}

/** The OS releases the lock on exit. A separate permanent claim survives uncertain network writes. */
export const lock = (dir: string) => {
  const db = new DatabaseSync(join(dir, 'batch.lock'))

  try {
    db.exec('BEGIN EXCLUSIVE')

    return db
  } catch (error) {
    db.close()
    throw error
  }
}

export const busy = (error: unknown) => {
  return error instanceof Error && 'errcode' in error && error.errcode === 5
}

export const running = (root: string) => {
  const path = join(root, 'batch.lock')

  if (!lstatSync(path, { throwIfNoEntry: false })) {
    return false
  }

  file(path, 64 * 1024)
  const db = new DatabaseSync(path, { readOnly: true })

  try {
    db.exec('SELECT count(*) FROM sqlite_schema')

    return false
  } catch (error) {
    if (busy(error)) {
      return true
    }

    throw error
  } finally {
    db.close()
  }
}

export const notify = () => {
  try {
    run('Upkeep notification', '/usr/bin/osascript', ['-'], {
      input:
        'display notification "A project needs attention. Open Upkeep to see the report." with title "Upkeep"',
      seconds: 10,
    })
  } catch {
    // Reports and grant problems remain available when notifications are off.
  }
}

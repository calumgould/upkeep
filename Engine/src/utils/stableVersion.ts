import semver from 'semver'

import { check } from './core.ts'

const stableVersion = (version: string) => {
  const parsed = semver.parse(version)
  check(
    parsed && parsed.version === version && !parsed.prerelease.length,
    'Expected a stable version number'
  )

  return parsed
}

export default stableVersion

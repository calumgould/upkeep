import { accessSync, constants, readFileSync, readdirSync, realpathSync } from 'node:fs'
import { userInfo } from 'node:os'
import { join } from 'node:path'

import { z } from 'zod'

import { PreviewError } from './errors.ts'

export const home = userInfo().homedir
const prefixes = ['/opt/homebrew', '/usr/local']

export const piPackage = z.object({
  name: z.literal('@earendil-works/pi-coding-agent'),
  version: z
    .string()
    .regex(/^1\.[1-9]\d*\.(?:0|[1-9]\d*)$/)
    .refine((value) => Number(value.split('.')[1]) >= 11),
  bin: z.object({ pi: z.string().regex(/^(?:\.\/)?dist\/(?:bundle\/)?cli\.js$/) }),
})

const nvmPrefixes = () => {
  const root = join(home, '.nvm/versions/node')

  try {
    return readdirSync(root)
      .filter((name) => /^v\d+\.\d+\.\d+$/.test(name))
      .sort((a, b) => b.localeCompare(a, 'en', { numeric: true }))
      .map((name) => join(root, name))
  } catch {
    return []
  }
}

// Only the installed package’s declared CLI may read the Pi sign-in.
const piEntry = (prefix: string) => {
  const folder = join(prefix, 'lib/node_modules/@earendil-works/pi-coding-agent')
  const manifest = readFileSync(join(folder, 'package.json'), 'utf8')

  const { bin, version } = piPackage.parse(JSON.parse(manifest))

  return { path: realpathSync(join(folder, bin.pi)), version }
}

export const findTool = (name: 'gh' | 'pi'): { path: string; version?: string } => {
  const roots = name === 'pi' ? [...prefixes, ...nvmPrefixes()] : prefixes

  for (const root of roots) {
    try {
      const tool = name === 'pi' ? piEntry(root) : { path: join(root, 'bin/gh') }

      accessSync(tool.path, constants.X_OK)

      return tool
    } catch {
      continue
    }
  }

  throw new PreviewError(`Couldn’t find ${name}. Check the installation and file permissions.`)
}

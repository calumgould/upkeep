import { execFileSync } from 'node:child_process'
import {
  lstatSync,
  mkdirSync,
  mkdtempDisposableSync,
  readFileSync,
  unlinkSync,
  writeFileSync,
} from 'node:fs'
import { dirname, join } from 'node:path'

import { z } from 'zod'

import { modelID, providerID, thinking, type Preview } from '#src/types/preview'
import { PreviewError } from '#src/utils/errors'
import { findTool, home } from '#src/utils/tools'

export const authPath = join(home, '.pi/agent/auth.json')

const credential = z.discriminatedUnion('type', [
  z.object({
    type: z.literal('api_key'),
    key: z
      .string()
      .regex(/^[^\s$\p{Cc}]+$/u)
      .refine((value) => !value.startsWith('!')),
    env: z.undefined().optional(),
  }),
  z.object({
    type: z.literal('oauth'),
    access: z.string().min(1),
    expires: z.number(),
    refresh: z.string().transform(() => ''),
    accountId: z.string().min(1).optional(),
    availableModelIds: z.array(z.string()).optional(),
    enterpriseUrl: z.undefined().optional(),
  }),
])

const identity = z.object({
  exp: z.int(),
  'https://api.openai.com/auth': z.object({ chatgpt_account_id: z.string().min(1) }),
})

const endpoint = z.object({ baseUrl: z.string().min(1).optional() })

const modelEntry = endpoint.extend({
  id: z.string().min(1),
  type: z.enum(['chat', 'image', 'classifier']).default('chat'),
})

const providerConfig = endpoint.extend({
  models: z.array(modelEntry).default([]),
  modelOverrides: z.record(z.string(), endpoint).default({}),
})

const modelConfig = z.object({ providers: z.record(z.string(), providerConfig) })

const providersWithCustomEndpoints = (directory: string) => {
  const path = join(directory, 'models.json')
  const excluded = new Set<string>()

  try {
    const stat = lstatSync(path, { throwIfNoEntry: false })

    if (!stat) {
      return excluded
    }

    if (!stat.isFile()) {
      throw new Error('Expected a regular file.')
    }

    const { providers } = modelConfig.parse(JSON.parse(readFileSync(path, 'utf8')))

    for (const [provider, config] of Object.entries(providers)) {
      if (
        config.baseUrl ||
        config.models.some((model) => model.type === 'chat' && model.baseUrl) ||
        Object.values(config.modelOverrides).some((override) => override.baseUrl)
      ) {
        excluded.add(provider)
      }
    }

    return excluded
  } catch {
    throw new PreviewError('Upkeep couldn’t check Pi endpoints. Check ~/.pi/agent/models.json.')
  }
}

const readCredentials = (path: string, excluded?: ReadonlySet<string>) => {
  const stat = lstatSync(path, { throwIfNoEntry: false })
  const logins = new Map<string, z.infer<typeof credential>>()

  if (!stat) {
    return logins
  }

  if (!stat.isFile() || stat.uid !== process.getuid?.() || stat.mode & 0o077) {
    throw new PreviewError('Check the permissions on your Pi sign-in file.')
  }

  const saved = z.record(z.string(), z.unknown()).parse(JSON.parse(readFileSync(path, 'utf8')))

  for (const [provider, value] of Object.entries(saved)) {
    if (excluded?.has(provider) || !providerID.safeParse(provider).success) {
      continue
    }

    const login = credential.safeParse(value)

    if (!login.success) {
      continue
    }

    if (provider === 'openai-codex') {
      if (login.data.type !== 'oauth') {
        continue
      }

      try {
        const payload = login.data.access.split('.')[1] ?? ''

        const claims = identity.parse(
          JSON.parse(Buffer.from(payload, 'base64url').toString('utf8'))
        )

        if (claims['https://api.openai.com/auth'].chatgpt_account_id !== login.data.accountId) {
          continue
        }

        login.data.expires = Math.min(login.data.expires, claims.exp * 1000)
      } catch {
        continue
      }
    }

    logins.set(provider, login.data)
  }

  return logins
}

export const signIns = (path = authPath) =>
  readCredentials(path, providersWithCustomEndpoints(dirname(path)))

export const piContext = (scratch: string, cli = findTool('pi').path) => {
  const dir = join(scratch, 'agent')
  const cwd = join(scratch, 'home')

  mkdirSync(dir, { mode: 0o700 })
  mkdirSync(cwd, { mode: 0o700 })

  return {
    cli,
    cwd,
    temporary: join(dir, 'auth.json'),
    env: { HOME: cwd, PATH: '/usr/bin:/bin', PI_CODING_AGENT_DIR: dir, PI_OFFLINE: '1' },
  }
}

export const isolated = [
  '--offline',
  '--no-session',
  '--no-approve',
  '--no-context-files',
  '--no-skills',
  '--no-prompt-templates',
  '--no-themes',
  '--no-mcp',
  '--no-extensions',
]

const rpcEvent = z.object({ type: z.string() })

const modelResponse = z.object({
  type: z.literal('response'),
  command: z.literal('get_available_models'),
  success: z.literal(true),
  data: z.object({ models: z.array(z.unknown()) }),
})

const chatModel = z.object({
  type: z.literal('chat'),
  provider: providerID,
  id: modelID,
  reasoning: z.boolean(),
  thinkingLevelMap: z.record(z.string(), z.string().nullable()).optional(),
})

export const parseModels = (output: string, providers: ReadonlySet<string>) => {
  const responses = output
    .trim()
    .split('\n')
    .map((line): unknown => JSON.parse(line))
    .filter((event) => rpcEvent.parse(event).type === 'response')

  const [response] = z.tuple([modelResponse]).parse(responses)

  const models = []
  const seen = new Set<string>()

  for (const entry of response.data.models) {
    const parsed = chatModel.safeParse(entry)

    if (!parsed.success || !providers.has(parsed.data.provider)) {
      continue
    }

    const { provider, id: model, reasoning, thinkingLevelMap } = parsed.data

    const thinkingLevels = thinking.options.filter((level) => {
      if (!reasoning) {
        return level === 'off'
      }

      const mapped = thinkingLevelMap?.[level]

      return level === 'xhigh' || level === 'max' ? typeof mapped === 'string' : mapped !== null
    })

    if (!thinkingLevels.length) {
      continue
    }

    const id = `${provider}/${model}`.toLowerCase()

    if (seen.has(id)) {
      throw new PreviewError('Pi returned duplicate model IDs. Check your Pi CLI version.')
    }

    seen.add(id)
    models.push({ provider, model, thinkingLevels })
  }

  return models
}

const listModels = (
  { cli, cwd, env, temporary }: ReturnType<typeof piContext>,
  logins: ReturnType<typeof signIns>
) => {
  // Offline discovery needs the credential type and account model IDs, not the secrets.
  const entries = Array.from(logins, ([provider, login]) => [
    provider,
    login.type === 'oauth'
      ? {
          type: login.type,
          access: 'offline',
          refresh: '',
          expires: Number.MAX_SAFE_INTEGER,
          availableModelIds: login.availableModelIds,
        }
      : { type: login.type, key: 'offline' },
  ])

  writeFileSync(temporary, JSON.stringify(Object.fromEntries(entries)), { flag: 'wx', mode: 0o600 })

  try {
    const output = execFileSync(
      process.execPath,
      [cli, ...isolated, '--mode', 'rpc', '--no-tools'],
      {
        cwd,
        env,
        input: '{"type":"get_available_models"}\n',
        stdio: ['pipe', 'pipe', 'pipe'],
        encoding: 'utf8',
        timeout: 15_000,
        killSignal: 'SIGKILL',
        maxBuffer: 32 * 1024 * 1024,
      }
    )

    return parseModels(output, new Set(logins.keys()))
  } finally {
    unlinkSync(temporary)
  }
}

export const confirmedLogin = (
  context: ReturnType<typeof piContext>,
  { provider, model, thinking }: Preview,
  original: z.infer<typeof credential>
) => {
  const login = readCredentials(authPath).get(provider)

  if (
    !login ||
    (original.type === 'api_key'
      ? login.type !== 'api_key' || login.key !== original.key
      : login.type !== 'oauth' ||
        login.accountId !== original.accountId ||
        login.expires <= Date.now())
  ) {
    throw new PreviewError('Check your Pi sign-in and try again.')
  }

  const available = listModels(context, new Map([[provider, login]]))

  // Recheck endpoints after discovery, immediately before exposing the credential to the run.
  if (
    providersWithCustomEndpoints(dirname(authPath)).has(provider) ||
    !available.some((item) => item.model === model && item.thinkingLevels.includes(thinking))
  ) {
    throw new PreviewError(
      'The confirmed Pi settings are unavailable. Check the model in Settings.'
    )
  }

  return login
}

const defaults = () => {
  try {
    const path = join(home, '.pi/agent/settings.json')

    if (lstatSync(path).isFile()) {
      return z
        .object({
          defaultProvider: z.string().optional(),
          defaultModel: z.string().optional(),
          defaultThinkingLevel: thinking.optional(),
        })
        .parse(JSON.parse(readFileSync(path, 'utf8')))
    }
  } catch {
    // An unreadable default must not prevent an explicit choice.
  }

  return {}
}

export const piModels = (cli?: string) => {
  using scratch = mkdtempDisposableSync('/private/tmp/upkeep-')

  const context = piContext(scratch.path, cli)

  try {
    const models = listModels(context, signIns())

    const settings = defaults()

    const match = models.find(
      ({ provider, model }) =>
        provider === settings.defaultProvider && model === settings.defaultModel
    )

    const defaultModel = match && { provider: match.provider, model: match.model }

    return { models, defaultModel, defaultThinkingLevel: settings.defaultThinkingLevel ?? 'medium' }
  } catch (error) {
    if (error instanceof PreviewError) {
      throw error
    }

    throw new PreviewError('Upkeep couldn’t list models. Check your Pi CLI and sign-in.')
  }
}

import { parseDocument } from 'yaml'

import { Blocked, check } from '../../utils/core.ts'

const parseLock = (text: string) => {
  try {
    const document = parseDocument(text, { logLevel: 'error', prettyErrors: false })
    check(document.contents !== null && !document.errors.length, 'Invalid lock document')

    return JSON.stringify(document) + '\n'
  } catch {
    throw new Blocked('Invalid Yarn lockfile')
  }
}

export default parseLock

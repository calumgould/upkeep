export class ServiceError extends Error {}

export const safeMessage = (error: unknown) => {
  return error instanceof ServiceError
    ? error.message
    : 'Check the Upkeep installation, private files and folder permissions.'
}

export const requireSafe: (value: unknown, message: string) => asserts value = (value, message) => {
  if (!value) {
    throw new ServiceError(message)
  }
}

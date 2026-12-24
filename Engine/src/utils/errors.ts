export class PreviewError extends Error {}

export const messageFor = (error: unknown) =>
  error instanceof PreviewError ? error.message : 'Upkeep could not complete the preview.'

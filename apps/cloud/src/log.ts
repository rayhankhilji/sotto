/**
 * Structured, metadata-only logging. Values are primitives by type, so a prompt, transcript or
 * request body can't be passed in whole; callers log routes, statuses and timings, never content or keys.
 */
export type Log = (fields: Record<string, string | number | boolean | null>) => void;

export const consoleLog: Log = (fields) => console.log(JSON.stringify(fields));

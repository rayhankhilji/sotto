/**
 * The slice of Cloudflare's D1 API this service uses. Declared here instead of pulling in
 * @cloudflare/workers-types (whose globals clash with Bun's); the test fake implements the same shape.
 */
export interface D1Database {
  prepare(sql: string): D1PreparedStatement;
  /** Runs the statements in one transaction: all apply or none do. */
  batch(statements: D1PreparedStatement[]): Promise<D1Result[]>;
}

export interface D1PreparedStatement {
  bind(...values: D1Value[]): D1PreparedStatement;
  first<T = Record<string, unknown>>(): Promise<T | null>;
  all<T = Record<string, unknown>>(): Promise<D1Result<T>>;
  run(): Promise<D1Result>;
}

export interface D1Result<T = Record<string, unknown>> {
  results: T[];
  meta: { changes: number };
}

export type D1Value = string | number | null;
